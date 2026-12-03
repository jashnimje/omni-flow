@TestOn('mac-os || linux')
@Timeout(Duration(seconds: 90))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:omniflow_engine/src/devices/board_signing.dart';
import 'package:pointycastle/export.dart' show SHA256Digest;
import 'package:test/test.dart';

import '../devices/fake_mdns.dart';
import '../support/virtual_board.dart';

/// Sensors, LED strips, receivers, wireless updates and deep sleep, against
/// the real firmware core built natively as the virtual board. The board is
/// on USB (a pseudo-terminal) for the commands it takes over USB only, and
/// on Wi-Fi (loopback UDP) for the rest.
Future<void> main() async {
  final noCompiler = await VirtualBoard.build() == null;
  group(
    'board parts on a virtual board',
    partTests,
    skip: noCompiler ? 'no C++ compiler for the virtual board' : null,
  );
}

/// NEC timings for an address and command, as a receiver reports them.
String necRaw(int address, int command) {
  final bytes = [address, ~address & 0xFF, command, ~command & 0xFF];
  final out = [9000, 4500];
  for (final b in bytes) {
    for (var i = 0; i < 8; i++) {
      out
        ..add(562)
        ..add((b >> i) & 1 == 1 ? 1687 : 562);
    }
  }
  out.add(562);
  return out.join(',');
}

/// An RCSwitch protocol 1 frame: the code most significant bit first, then
/// the sync, in highs and lows.
String rfRaw(int code, int bits) {
  final out = <int>[];
  for (var i = bits - 1; i >= 0; i--) {
    final one = (code >> i) & 1 == 1;
    out
      ..add(one ? 1050 : 350)
      ..add(one ? 350 : 1050);
  }
  out
    ..add(350)
    ..add(10850);
  return out.join(',');
}

void partTests() {
  late Directory home;
  late OmniEngine engine;
  late InMemorySecretStore secrets;
  final boards = <VirtualBoard>[];

  setUp(() async {
    home = await Directory.systemTemp.createTemp('omni_parts');
    secrets = InMemorySecretStore();
    engine = await OmniEngine.open(
      home: home,
      secrets: secrets,
      discoveryTargets: () async => [InternetAddress.loopbackIPv4],
      mdns: MdnsDiscovery(client: () => FakeMdns(const [])),
    );
  });

  tearDown(() async {
    for (final b in boards) {
      await b.stop();
    }
    boards.clear();
    await engine.close();
    await home.delete(recursive: true);
  });

  Future<Map<String, Object?>> ok(
    String command,
    Map<String, Object?> args,
  ) async {
    final result = await engine.handle(command, args);
    expect(result['ok'], isTrue, reason: '$command -> $result');
    return result;
  }

  Future<Map<String, Object?>> refused(
    String command,
    Map<String, Object?> args,
  ) async {
    final result = await engine.handle(command, args);
    expect(result['ok'], isFalse, reason: '$command -> $result');
    return Map<String, Object?>.from(result['error'] as Map);
  }

  Future<Map<String, Object?>> stateOf(
    String id,
    bool Function(Map<String, Object?> state) test,
  ) async {
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    Map<String, Object?> state = const {};
    while (DateTime.now().isBefore(deadline)) {
      final device =
          (await engine.handle('device.get', {'id': id}))['device'] as Map;
      state = Map<String, Object?>.from(device['state'] as Map);
      if (test(state)) return state;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    fail('state of $id never matched: $state');
  }

  /// A board on USB and on Wi-Fi at once, added as [id] over Wi-Fi.
  Future<VirtualBoard> addBoard(
    String id, {
    String? node,
    int? helloTo,
    String? key,
    int? minuteMs,
  }) async {
    final b = await VirtualBoard.start(
      node: node ?? '${id}_board',
      pty: true,
      udp: true,
      helloTo: helloTo,
      // A hub sends describe on every hello, which keeps a board awake, so
      // these boards say hello only when they join.
      helloEveryMs: 60000,
      key: key,
      minuteMs: minuteMs,
    );
    boards.add(b);
    await ok('device.add', {
      'id': id,
      'driver': 'omniflow_board',
      'host': '127.0.0.1',
      'port': b.udpPort,
    });
    return b;
  }

  Future<Map<String, Object?>> sim(
    String id,
    Map<String, Object?> command,
  ) async => (await engine.devices.sendCommand(id, command)).json ?? const {};

  Future<Map<String, String>> capabilities(String id) async {
    final devices =
        (await ok('device.list', {'withCapabilities': true}))['devices']
            as List;
    final device = devices.firstWhere((d) => (d as Map)['id'] == id) as Map;
    return {
      for (final c in device['capabilities'] as List)
        '${(c as Map)['id']}': '${c['type']}',
    };
  }

  test('a sensor reports its readings as state, at the rate set', () async {
    final b = await addBoard('lab');
    final set = await ok('board.periph', {'port': b.tty, 'type': 'sht3x'});
    expect(set['devices'], ['lab']);
    expect(set['periph'], [
      {
        'type': 'sht3x',
        'pins': {'sda': 14, 'scl': 15},
        'address': 68,
      },
    ]);
    expect(
      await capabilities('lab'),
      allOf(
        containsPair('sht3x_temperature', 'sensor'),
        containsPair('sht3x_humidity', 'sensor'),
      ),
    );
    await sim('lab', {
      'cmd': 'sim.sensor',
      'type': 'sht3x',
      't': 2150,
      'h': 4000,
    });
    final rate = await ok('board.sensor', {
      'id': 'lab',
      'type': 'sht3x',
      'every': 1,
    });
    expect(rate['sent'], isTrue);
    await stateOf(
      'lab',
      (s) => s['sht3x_temperature'] == 21.5 && s['sht3x_humidity'] == 40,
    );
    await sim('lab', {
      'cmd': 'sim.sensor',
      'type': 'sht3x',
      't': -350,
      'h': 5512,
    });
    await stateOf(
      'lab',
      (s) => s['sht3x_temperature'] == -3.5 && s['sht3x_humidity'] == 55.12,
    );
    // The rate is kept, and a sensor the board does not have is refused.
    final device = (await ok('device.get', {'id': 'lab'}))['device'] as Map;
    expect((device['settings'] as Map)['sensorEvery'], {'sht3x': 1});
    final error = await refused('board.sensor', {
      'id': 'lab',
      'type': 'bme280',
      'every': 60,
    });
    expect(error['message'], contains('has no bme280'));
    // An I2C scan finds the sensor, and the BME280 the virtual bus also has.
    final scan = await ok('board.scan', {'id': 'lab'});
    final found = {
      for (final f in scan['found'] as List) (f as Map)['address']: f['part'],
    };
    expect(found, containsPair(68, 'sht3x'));
    expect(found, containsPair(118, 'bme280'));
  });

  test('a BME280 reads the datasheet example as temperature and hPa', () async {
    final b = await addBoard('shed');
    await ok('board.periph', {'port': b.tty, 'type': 'bme280'});
    final state = await stateOf(
      'shed',
      (s) => s.containsKey('bme280_pressure'),
    );
    expect(state['bme280_temperature'], 25.08);
    expect(state['bme280_pressure'], 1006.53);
    expect(state['bme280_humidity'], allOf(greaterThan(0), lessThan(100)));
  });

  test('an LED strip takes a colour, brightness, power and effects', () async {
    final b = await addBoard('shelf');
    await ok('board.periph', {
      'port': b.tty,
      'type': 'ws2812',
      'pins': {'data': 5},
      'count': 8,
    });
    expect(await capabilities('shelf'), containsPair('led_color', 'color_rgb'));
    await ok('device.invoke', {
      'id': 'shelf',
      'capability': 'led_color',
      'params': {'r': 255, 'g': 0, 'b': 16},
    });
    var leds = await sim('shelf', {'cmd': 'sim.leds'});
    expect(leds['level'], 255);
    expect('${leds['pixels']}', startsWith('ff0010,ff0010,'));
    await ok('device.invoke', {
      'id': 'shelf',
      'capability': 'led_brightness',
      'params': {'value': 50},
    });
    expect((await sim('shelf', {'cmd': 'sim.leds'}))['level'], 127);
    await ok('device.invoke', {
      'id': 'shelf',
      'capability': 'led',
      'params': {'value': false},
    });
    expect((await sim('shelf', {'cmd': 'sim.leds'}))['level'], 0);
    await stateOf(
      'shelf',
      (s) => s['led'] == false && s['led_brightness'] == 50,
    );
    await ok('device.invoke', {
      'id': 'shelf',
      'capability': 'led_effect',
      'params': {'name': 'rainbow', 'speed': 90},
    });
    leds = await sim('shelf', {'cmd': 'sim.leds'});
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(
      (await sim('shelf', {'cmd': 'sim.leds'}))['pixels'],
      isNot(leds['pixels']),
    );
    await ok('device.invoke', {
      'id': 'shelf',
      'capability': 'led_pixel',
      'params': {'index': 1, 'r': 0, 'g': 0, 'b': 255},
    });
    expect(
      '${(await sim('shelf', {'cmd': 'sim.leds'}))['pixels']}',
      contains(',0000ff,'),
    );
    final bad = await refused('device.invoke', {
      'id': 'shelf',
      'capability': 'led_effect',
      'params': {'name': 'sparkle'},
    });
    expect(bad['type'], 'invalid');
  });

  test(
    'a remote\'s IR and 433 MHz codes are learned as buttons and sent',
    () async {
      final b = await addBoard('tv');
      await ok('board.periph', {
        'port': b.tty,
        'type': 'ir_rx',
        'pins': {'rx': 3},
      });
      await ok('board.periph', {
        'port': b.tty,
        'type': 'rf_rx',
        'pins': {'rx': 2},
      });
      // No remote pressed: the learn gives up.
      final nothing = await refused('board.learn', {
        'id': 'tv',
        'kind': 'ir',
        'name': 'relay',
        'timeoutMs': 1000,
      });
      expect(nothing['type'], 'timeout');

      final learning = engine.handle('board.learn', {
        'id': 'tv',
        'kind': 'ir',
        'name': 'tv_power',
      });
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await sim('tv', {'cmd': 'sim.rx', 'which': 'ir', 'raw': necRaw(4, 8)});
      final learned = await learning;
      expect(learned['ok'], isTrue, reason: '$learned');
      expect(learned['code'], {
        'kind': 'ir',
        'protocol': 'NEC',
        'address': 4,
        'command': 8,
      });
      final caps = await capabilities('tv');
      expect(caps, containsPair('tv_power', 'action'));
      expect(caps, containsPair('tv_power.received', 'event'));
      expect(caps, containsPair('ir.received', 'event'));

      // The button sends the code; NEC 4, 8 is the frame 0xf708fb04.
      final sent = engine.events.firstWhere(
        (e) => e['event'] == 'board.event' && e['type'] == 'sim.ir',
      );
      await ok('device.invoke', {'id': 'tv', 'capability': 'tv_power'});
      final frame = await sent.timeout(const Duration(seconds: 5));
      expect((frame['payload'] as Map)['bits'], '0xf708fb04');

      // The remote sending it again fires the button's event.
      final pressed = engine.events.firstWhere(
        (e) => e['event'] == 'thing.event' && e['key'] == 'tv_power.received',
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await sim('tv', {'cmd': 'sim.rx', 'which': 'ir', 'raw': necRaw(4, 8)});
      await pressed.timeout(const Duration(seconds: 5));

      // A 433 MHz code, then a raw IR code no protocol knows.
      final rfLearning = engine.handle('board.learn', {
        'id': 'tv',
        'kind': 'rf',
        'name': 'fan_on',
      });
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await sim('tv', {'cmd': 'sim.rx', 'which': 'rf', 'raw': rfRaw(5393, 24)});
      expect((await rfLearning)['code'], {
        'kind': 'rf',
        'code': 5393,
        'bits': 24,
        'protocol': 1,
      });
      final rfSent = engine.events.firstWhere(
        (e) => e['event'] == 'board.event' && e['type'] == 'sim.rf',
      );
      await ok('device.invoke', {'id': 'tv', 'capability': 'fan_on'});
      expect(
        (await rfSent.timeout(const Duration(seconds: 5)))['payload'],
        containsPair('code', 5393),
      );
      const odd = '3000,1000,500,500,500,1500,500,500,500,1500,500,500,500';
      final rawLearning = engine.handle('board.learn', {
        'id': 'tv',
        'kind': 'ir',
        'name': 'aircon_off',
      });
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await sim('tv', {'cmd': 'sim.rx', 'which': 'ir', 'raw': odd});
      expect((await rawLearning)['code'], containsPair('raw', odd));
      final rawSent = engine.events.firstWhere(
        (e) => e['event'] == 'board.event' && e['type'] == 'sim.irraw',
      );
      await ok('device.invoke', {'id': 'tv', 'capability': 'aircon_off'});
      expect(
        (await rawSent.timeout(const Duration(seconds: 5)))['payload'],
        allOf(containsPair('raw', odd), containsPair('khz', 38)),
      );

      // Buttons can be saved from a code, listed and removed.
      await ok('board.button', {
        'id': 'tv',
        'name': 'tv_mute',
        'code': {'kind': 'ir', 'protocol': 'SONY', 'code': 20, 'bits': 12},
      });
      final taken = await refused('board.button', {
        'id': 'tv',
        'name': 'led',
        'code': {'kind': 'rf', 'code': 1, 'bits': 24},
      });
      expect(taken['message'], contains('already taken'));
      await ok('board.button', {'id': 'tv', 'name': 'tv_mute', 'remove': true});
      final listed = await ok('board.button', {'id': 'tv'});
      expect((listed['buttons'] as Map).keys, {
        'tv_power',
        'fan_on',
        'aircon_off',
      });
    },
  );

  test('a board on Wi-Fi updates to a signed image and is checked after it restarts', () async {
    final b = await VirtualBoard.start(node: 'ota_board', pty: true, udp: true);
    boards.add(b);
    final setup = await ok('board.setup', {'port': b.tty});
    expect(setup['updates'], isTrue);
    // A board with a key is added by its node name, which its hello gives,
    // so its commands are signed for it.
    await ok('device.add', {
      'id': 'ota',
      'driver': 'omniflow_board',
      'host': '127.0.0.1',
      'port': b.udpPort,
      'stableId': 'ota_board',
    });
    expect((await ok('board.describe', {'id': 'ota'}))['secure'], isTrue);
    final random = Random(7);
    final image = List<int>.generate(3000, (_) => random.nextInt(256));
    final file = File('${home.path}/esp32-ota.bin')..writeAsBytesSync(image);
    final digest = [
      for (final x in SHA256Digest().process(Uint8List.fromList(image)))
        x.toRadixString(16).padLeft(2, '0'),
    ].join();
    final wrong = await refused('board.update', {
      'id': 'ota',
      'file': file.path,
      'sha256': '00' * 32,
    });
    expect(wrong['message'], contains('does not match the SHA-256 given'));

    final progress = <double>[];
    final listening = engine.events
        .where((e) => e['event'] == 'board.updateProgress')
        .listen((e) => progress.add((e['done'] as num).toDouble()));
    final done = await ok('board.update', {
      'id': 'ota',
      'file': file.path,
      'sha256': digest,
    });
    await listening.cancel();
    expect(done['verified'], isTrue);
    expect(done['sha256'], digest);
    expect(done['bytes'], 3000);
    expect(progress, isNotEmpty);
    expect(progress.last, 1);
    final described = await ok('board.describe', {'id': 'ota'});
    expect((described['describe'] as Map)['image'], digest);
  });

  test(
    'a board set up by another engine takes no command from this one',
    () async {
      final b = await VirtualBoard.start(
        node: 'foreign_board',
        pty: true,
        udp: true,
        key: 'ab' * 32,
      );
      boards.add(b);
      final added = await ok('device.add', {
        'id': 'foreign',
        'driver': 'omniflow_board',
        'host': '127.0.0.1',
        'port': b.udpPort,
        'stableId': 'foreign_board',
      });
      expect(
        added['provisionError'],
        contains('only signed commands over Wi-Fi'),
      );
      final error = await refused('board.scan', {'id': 'foreign'});
      expect(error['message'], contains('only signed commands over Wi-Fi'));
      // Over USB it still answers: that is how it is set up again.
      final setup = await ok('board.setup', {'port': b.tty});
      expect(setup['updates'], isTrue);
    },
  );

  test(
    'a board with no key is sent plain commands and warns until it has one',
    () async {
      await addBoard('open');
      final described = await ok('board.describe', {'id': 'open'});
      expect(described['secure'], isFalse);
      expect(
        described['warnings'],
        contains(contains('set it up over USB again')),
      );
    },
  );

  test('signed commands go through, and a command seen on the network '
      'cannot be sent again', () async {
    final b = await VirtualBoard.start(
      node: 'safe_board',
      pty: true,
      udp: true,
      helloEveryMs: 60000,
    );
    boards.add(b);
    await ok('board.setup', {'port': b.tty});
    await ok('device.add', {
      'id': 'safe',
      'driver': 'omniflow_board',
      'host': '127.0.0.1',
      'port': b.udpPort,
      'stableId': 'safe_board',
      'settings': {
        'pins': {
          'relay': {'pin': 2, 'mode': 'out'},
        },
      },
    });
    await ok('device.invoke', {
      'id': 'safe',
      'capability': 'relay',
      'params': {'value': true},
    });
    expect(
      (await engine.devices.sendCommand('safe', {
        'cmd': 'pin.read',
        'pin': 2,
      })).json?['value'],
      1,
    );
    // What another host on the network can send: a plain command, a signed
    // one it altered, and one it saw go by.
    final socket = await RawDatagramSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    addTearDown(socket.close);
    final replies = socket.asBroadcastStream();
    Future<Map<String, Object?>> raw(String line) async {
      final reply = replies
          .where((e) => e == RawSocketEvent.read)
          .map((_) => socket.receive())
          .where((d) => d != null)
          .first;
      socket.send(utf8.encode(line), InternetAddress.loopbackIPv4, b.udpPort!);
      final d = await reply.timeout(const Duration(seconds: 3));
      return jsonDecode(utf8.decode(d!.data)) as Map<String, Object?>;
    }

    final plain = await raw('{"cmd":"pin.write","pin":2,"value":0,"id":1}');
    expect(
      plain['message'],
      'this board takes only signed commands over Wi-Fi',
    );
    final key = (await secrets.read('board/safe_board/key'))!;
    final seen = signBoardLine(
      key,
      '{"cmd":"pin.write","pin":2,"value":0,"id":2,"ctr":1}',
    );
    final replayed = await raw(seen);
    expect(replayed['message'], 'that command is old or was sent before');
    expect(replayed['counter'], greaterThan(1));
    final altered = await raw(seen.replaceFirst('"value":0', '"value":1'));
    expect(
      altered['message'],
      "the command is not signed with this board's key",
    );
    expect(
      (await engine.devices.sendCommand('safe', {
        'cmd': 'pin.read',
        'pin': 2,
      })).json?['value'],
      1,
    );
    // An engine that starts again counts from its clock and catches up with
    // the board, and a board that restarts keeps refusing what it took.
    final ahead = signBoardLine(
      key,
      '{"cmd":"describe","id":3,"ctr":${DateTime.now().millisecondsSinceEpoch + 100000000}}',
    );
    expect((await raw(ahead))['event'], 'describe');
    expect(
      (await raw(ahead))['message'],
      'that command is old or was sent before',
    );
    await ok('device.invoke', {
      'id': 'safe',
      'capability': 'relay',
      'params': {'value': false},
    });
  });

  test(
    'a sleeping board is asleep, not offline, and wakes with a hello',
    () async {
      final helloPort = await VirtualBoard.freePort();
      await engine.startHub(wizListenPort: 0, boardHelloPort: helloPort);
      final b = await addBoard('garden', helloTo: helloPort, minuteMs: 3000);
      await ok('board.periph', {
        'port': b.tty,
        'type': 'dht22',
        'pins': {'data': 4},
      });
      await sim('garden', {
        'cmd': 'sim.sensor',
        'type': 'dht22',
        't': 1820,
        'h': 6100,
      });
      final asleep = engine.events.firstWhere(
        (e) => e['event'] == 'board.asleep' && e['device'] == 'garden',
      );
      final slept = await ok('board.sleep', {
        'port': b.tty,
        'minutes': 1,
        'awake': 5,
      });
      expect(slept['sleep'], {'minutes': 1, 'pin': -1, 'level': 0, 'awake': 5});
      await asleep.timeout(const Duration(seconds: 20));
      // It sent its readings before it slept.
      final state = await stateOf('garden', (s) => s['asleep'] == true);
      expect(state['dht22_temperature'], 18.2);
      final device =
          (await ok('device.get', {'id': 'garden'}))['device'] as Map;
      expect(device['asleep'], isTrue);
      expect(device['online'], isTrue);
      expect((device['settings'] as Map)['sleepMinutes'], 1);
      final error = await refused('board.scan', {'id': 'garden'});
      expect(error['type'], 'asleep');
      // An offline describe still answers from what the board said last.
      expect((await ok('board.describe', {'id': 'garden'}))['live'], isFalse);
      final told = await ok('board.wake', {'id': 'garden', 'minutes': 1});
      expect(told['told'], 'when it wakes');
      // It wakes, says hello and is awake again, and the hold keeps it up.
      await stateOf('garden', (s) => s['asleep'] == false);
      await Future<void>.delayed(const Duration(seconds: 7));
      expect((await ok('board.scan', {'id': 'garden'}))['found'], isNotEmpty);
    },
  );
}
