@TestOn('mac-os || linux')
@Timeout(Duration(seconds: 60))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:omniflow_engine/src/api/board_commands.dart';
import 'package:omniflow_engine/src/api/board_runtime.dart';
import 'package:omniflow_engine/src/api/engine_core.dart';
import 'package:test/test.dart';

import '../devices/fake_mdns.dart';

import '../support/virtual_board.dart';

/// The engine against the real firmware protocol core, built natively with
/// simulated pins, over loopback UDP (a board on Wi-Fi) and a
/// pseudo-terminal (a board on USB).
Future<void> main() async {
  // Decided before any test is declared: a skip in setUpAll would only skip
  // the setUpAll itself, and every test would then fail on the missing build.
  final noCompiler = await VirtualBoard.build() == null;
  group(
    'virtual board',
    () => boardTests(),
    skip: noCompiler ? 'no C++ compiler for the virtual board' : null,
  );
  group(
    'board.describe on a virtual board',
    () => describeTests(),
    skip: noCompiler ? 'no C++ compiler for the virtual board' : null,
  );
}

/// The board commands on an engine core of their own, for commands the
/// engine's command table does not list yet.
void describeTests() {
  late OmniDatabase db;
  late UdpTransport udp;
  late SerialChannel serial;
  late EngineCore core;
  late BoardCommands commands;
  final boards = <VirtualBoard>[];

  setUp(() async {
    db = OmniDatabase.memory();
    udp = await UdpTransport.bind();
    serial = SerialChannel();
    final secrets = InMemorySecretStore();
    final registry = DriverRegistry.withBuiltIns();
    final udpJson = UdpJsonChannel(udp);
    final boardChannel = BoardChannel(udp: udpJson, serial: serial);
    core = EngineCore(
      db: db,
      registry: registry,
      devices: DeviceService(
        registry: registry,
        store: DriftDeviceStore(db),
        channels: {
          TransportType.udp: udpJson,
          TransportType.omniflow: boardChannel,
        },
      ),
      secrets: secrets,
      discovery: DeviceDiscovery(udp: UdpDiscovery(udp)),
      tap: null,
      serial: serial,
      mqtt: MqttChannel(secrets),
      boardChannel: boardChannel,
      http: HttpChannel(secrets: secrets),
      tv: TvWebSocketChannel(secrets),
      adb: AdbChannel(secrets),
    );
    commands = BoardCommands(core, BoardRuntime(core));
  });

  tearDown(() async {
    for (final b in boards) {
      await b.stop();
    }
    boards.clear();
    await core.settle();
    await serial.close();
    await core.devices.close();
    udp.close();
    await db.close();
  });

  Future<VirtualBoard> addBoard(Map<String, Object?> pins) async {
    final b = await VirtualBoard.start(node: 'desk_board', udp: true);
    boards.add(b);
    await DriftDeviceStore(db).put(
      Device(
        id: 'desk',
        name: 'Desk',
        driverId: 'omniflow_board',
        host: '127.0.0.1',
        port: b.udpPort,
        settings: {'pins': pins},
      ),
    );
    return b;
  }

  test('a live describe lists what the board offers, and is kept', () async {
    await addBoard({
      'relay': {'pin': 2, 'mode': 'out'},
    });
    await commands.provision({'id': 'desk'});
    final result = await commands.describe({'id': 'desk'});
    expect(result['live'], isTrue);
    expect(result.containsKey('seenAt'), isFalse);
    // No boot pin warning; the virtual board has no key, so only that one.
    expect(result['warnings'], boardKeyWarnings(const {'key': false}));
    expect(result['secure'], isFalse);
    expect(result['bootPins'], isEmpty, reason: 'the host board has none');
    final describe = result['describe'] as Map<String, Object?>;
    expect(describe['board'], 'host');
    expect(describe['node'], 'desk_board');
    expect(describe.keys, containsAll(['pins', 'set', 'watches', 'ir', 'rf']));
    expect(describe.containsKey('id'), isFalse);
    expect(describe.containsKey('event'), isFalse);
    expect(pinsSetOnBoard(describe), [2]);
    final pin2 = (describe['pins'] as List).cast<Map>().firstWhere(
      (p) => p['pin'] == 2,
    );
    expect(pin2['caps'], contains('out'));
    expect((await DriftBoardDescribeStore(db).get('desk'))!.describe, describe);
    final device = await core.device('desk');
    expect(device.state.keys, isNot(contains('_board')));
  });

  test('an offline board gives the last describe the engine saw', () async {
    final b = await addBoard(const {});
    final live = await commands.describe({'id': 'desk'});
    await b.stop();
    boards.remove(b);
    final offline = await commands.describe({'id': 'desk'});
    expect(offline['live'], isFalse);
    expect(DateTime.parse(offline['seenAt'] as String).isUtc, isTrue);
    expect(offline['describe'], live['describe']);

    final pins = await commands.pins({
      'id': 'desk',
      'pins': {
        'relay': {'pin': 2, 'mode': 'out', 'invert': true},
      },
    });
    expect(pins['provisionError'], isNotNull);
    expect(pins['warnings'], boardKeyWarnings(const {'key': false}));
  });

  test('a board never seen and offline is a timeout', () async {
    final port = await VirtualBoard.freePort();
    await DriftDeviceStore(db).put(
      Device(
        id: 'ghost',
        name: 'Ghost',
        driverId: 'omniflow_board',
        host: '127.0.0.1',
        port: port,
      ),
    );
    await expectLater(
      commands.describe({'id': 'ghost'}),
      throwsA(isA<TransportTimeoutException>()),
    );
  });

  test('only a board can be described', () async {
    await DriftDeviceStore(db).put(
      const Device(
        id: 'lamp',
        name: 'Lamp',
        driverId: 'philips_wiz_udp',
        host: '127.0.0.1',
      ),
    );
    await expectLater(
      commands.describe({'id': 'lamp'}),
      throwsA(isA<ApiError>().having((e) => e.type, 'type', 'invalid')),
    );
  });
}

void boardTests() {
  late Directory home;
  late OmniEngine engine;
  final boards = <VirtualBoard>[];

  setUp(() async {
    home = await Directory.systemTemp.createTemp('omni_board');
    engine = await OmniEngine.open(
      home: home,
      secrets: InMemorySecretStore(),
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

  Future<VirtualBoard> board({
    String node = 'virtual_board',
    bool pty = false,
    int? udpPort,
    int? helloTo,
  }) async {
    final b = await VirtualBoard.start(
      node: node,
      pty: pty,
      udp: !pty,
      udpPort: udpPort,
      helloTo: helloTo,
    );
    boards.add(b);
    return b;
  }

  Future<Map<String, Object?>> ok(
    String command,
    Map<String, Object?> args,
  ) async {
    final result = await engine.handle(command, args);
    expect(result['ok'], isTrue, reason: '$command -> $result');
    return result;
  }

  /// Waits for the device's state to satisfy [test].
  Future<Map<String, Object?>> stateOf(
    String id,
    bool Function(Map<String, Object?> state) test,
  ) async {
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (DateTime.now().isBefore(deadline)) {
      final device =
          (await engine.handle('device.get', {'id': id}))['device'] as Map;
      final state = Map<String, Object?>.from(device['state'] as Map);
      if (test(state)) return state;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    fail('state of $id never matched');
  }

  Future<void> sim(String id, int pin, int value) => engine.devices.sendCommand(
    id,
    {'cmd': 'sim.set', 'pin': pin, 'value': value},
  );

  const pins = {
    'relay': {'pin': 2, 'mode': 'out'},
    'fan': {'pin': 4, 'mode': 'pwm'},
    'button': {
      'pin': 3,
      'mode': 'in_pullup',
      'watch': {'ms': 10},
    },
    'knob': {
      'pin': 16,
      'mode': 'adc',
      'watch': {'ms': 20, 'delta': 2},
    },
  };

  test('a Wi-Fi board: add, drive outputs, and see inputs as state', () async {
    final b = await board(node: 'desk_board');
    final added = await ok('device.add', {
      'id': 'desk',
      'driver': 'omniflow_board',
      'host': '127.0.0.1',
      'port': b.udpPort,
      'settings': {'pins': pins},
    });
    final provisioned = added['provisioned'] as Map;
    expect(provisioned['board'], 'host');
    expect(provisioned['pins'], ['relay', 'fan', 'button', 'knob']);
    expect((added['device'] as Map)['stableId'], 'desk_board');
    // The simulated button pin reads 0 at start, which is pressed for in_pullup.
    expect((added['device'] as Map)['state'], containsPair('button', true));

    final caps =
        ((await ok('device.list', {'withCapabilities': true}))['devices']
                    as List)
                .single['capabilities']
            as List;
    expect({
      for (final c in caps) (c as Map)['id']: c['type'],
    }, containsPair('relay', 'toggle'));

    await ok('device.invoke', {
      'id': 'desk',
      'capability': 'relay',
      'params': {'value': true},
    });
    await ok('device.invoke', {
      'id': 'desk',
      'capability': 'fan',
      'params': {'value': 40},
    });
    final read = await engine.devices.sendCommand('desk', {
      'cmd': 'pin.read',
      'pin': 2,
    });
    expect(read.json?['value'], 1);

    await sim('desk', 3, 1);
    await stateOf('desk', (s) => s['button'] == false);
    await sim('desk', 16, 70);
    final state = await stateOf('desk', (s) => s['knob'] == 70);
    expect(state, containsPair('relay', true));
    expect(state, containsPair('fan', 40));
  });

  test('a pin the board does not have is refused with the reason', () async {
    final b = await board();
    final added = await ok('device.add', {
      'id': 'desk',
      'driver': 'omniflow_board',
      'host': '127.0.0.1',
      'port': b.udpPort,
      'settings': {
        'pins': {
          'relay': {'pin': 25, 'mode': 'out'},
        },
      },
    });
    expect(
      added['provisionError'],
      contains('pin 25 is not available on host'),
    );
    final changed = await engine.handle('board.pins', {
      'id': 'desk',
      'pins': {
        'level': {'pin': 3, 'mode': 'adc'},
      },
    });
    expect(changed['ok'], isFalse);
    expect('${changed['error']}', contains('cannot do adc'));
    final kept = await ok('device.get', {'id': 'desk'});
    expect(((kept['device'] as Map)['settings'] as Map)['pins'], {
      'relay': {'pin': 25, 'mode': 'out'},
    });
  });

  test('pins saved while a setup runs reach the board', () async {
    final b = await board(node: 'desk_board');
    await ok('device.add', {
      'id': 'desk',
      'driver': 'omniflow_board',
      'host': '127.0.0.1',
      'port': b.udpPort,
      'provision': false,
      'settings': {
        'pins': {
          'relay': {'pin': 2, 'mode': 'out'},
        },
      },
    });
    final running = engine.provisionBoard('desk');
    final changed = await ok('board.pins', {
      'id': 'desk',
      'pins': {
        'relay': {'pin': 2, 'mode': 'out'},
        'fan': {'pin': 4, 'mode': 'pwm'},
      },
    });
    await running;
    expect((changed['board'] as Map)['pins'], ['relay', 'fan']);
  });

  test('a board renamed over USB keeps its events', () async {
    final b = await VirtualBoard.start(
      node: 'desk_board',
      pty: true,
      udp: true,
    );
    boards.add(b);
    await ok('device.add', {
      'id': 'desk',
      'driver': 'omniflow_board',
      'host': '127.0.0.1',
      'port': b.udpPort,
      'settings': {'pins': pins},
    });
    await ok('board.setup', {'port': b.tty, 'name': 'study_board'});
    final renamed = await ok('device.get', {'id': 'desk'});
    expect((renamed['device'] as Map)['stableId'], 'study_board');
    await sim('desk', 3, 1);
    await stateOf('desk', (s) => s['button'] == false);
  });

  test('a hello for a known board does not move it while it answers', () async {
    final helloPort = await VirtualBoard.freePort();
    await engine.startHub(wizListenPort: 0, boardHelloPort: helloPort);
    final b = await board(node: 'hall_board');
    await ok('device.add', {
      'id': 'hall',
      'driver': 'omniflow_board',
      'host': '127.0.0.1',
      'port': b.udpPort,
    });
    final spoof = await UdpTransport.bind();
    addTearDown(spoof.close);
    final probed = <String>[];
    spoof.incoming.listen((d) => probed.add(d.text));
    spoof.send(
      InternetAddress.loopbackIPv4,
      helloPort,
      utf8.encode(
        jsonEncode({
          'node': 'hall_board',
          'event': 'hello',
          'port': spoof.localPort,
          'set': 1,
        }),
      ),
    );
    await Future<void>.delayed(const Duration(seconds: 1));
    final device = (await ok('device.get', {'id': 'hall'}))['device'] as Map;
    expect(device['port'], b.udpPort);
    expect(probed, isEmpty);
  });

  test('a USB board over a serial port works the same way', () async {
    final b = await board(node: 'usb_board', pty: true);
    final added = await ok('device.add', {
      'id': 'bench',
      'driver': 'omniflow_board',
      'host': b.tty,
      'settings': {'pins': pins},
    });
    expect((added['provisioned'] as Map)['board'], 'host');
    await ok('device.invoke', {
      'id': 'bench',
      'capability': 'relay',
      'params': {'value': true},
    });
    await sim('bench', 3, 1);
    await stateOf('bench', (s) => s['button'] == false && s['relay'] == true);
  });

  test('the hub finds new boards, follows a moved one and restores it after a reboot', () async {
    final helloPort = await VirtualBoard.freePort();
    await engine.startHub(wizListenPort: 0, boardHelloPort: helloPort);
    final found = engine.events.firstWhere((e) => e['event'] == 'board.found');
    final first = await board(node: 'hall_board', helloTo: helloPort);
    final hello = await found.timeout(const Duration(seconds: 5));
    expect(hello, containsPair('node', 'hall_board'));
    expect(hello, containsPair('port', first.udpPort));

    // Added with a stale port: the next hello corrects it.
    await ok('device.add', {
      'id': 'hall',
      'driver': 'omniflow_board',
      'host': '127.0.0.1',
      'port': 9,
      'stableId': 'hall_board',
      'provision': false,
      'settings': {'pins': pins},
    });
    await stateOf('hall', (s) => s.containsKey('button'));
    await ok('device.invoke', {
      'id': 'hall',
      'capability': 'relay',
      'params': {'value': true},
    });

    // Reboot: the same board comes back with every pin unset.
    final port = first.udpPort;
    await first.stop();
    boards.remove(first);
    await board(node: 'hall_board', udpPort: port, helloTo: helloPort);
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    Object? relay;
    while (DateTime.now().isBefore(deadline)) {
      try {
        relay = (await engine.devices.sendCommand('hall', {
          'cmd': 'pin.read',
          'pin': 2,
        })).json?['value'];
      } on CommandFailedException {
        relay = null; // not set up again yet
      }
      if (relay == 1) break;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(relay, 1, reason: 'the relay is switched back on after the reboot');
  });

  test('discovery finds a board on Wi-Fi by its describe reply', () async {
    final b = await board(node: 'shed_board');
    final result = await ok('device.discover', {
      'driver': 'omniflow_board',
      'port': b.udpPort,
      'serial': false,
      'windowMs': 400,
    });
    final found = (result['found'] as List).cast<Map>();
    expect(found.map((f) => f['stableId']), contains('shed_board'));
  });

  test('the Wi-Fi password never reaches the packet inspector', () async {
    final b = await board(node: 'fresh', pty: true);
    final tap = PacketTap();
    final captured = <String>[];
    tap.stream.listen((p) => captured.add(p.text));
    final tapped = await OmniEngine.open(
      home: await Directory.systemTemp.createTemp('omni_tap'),
      secrets: InMemorySecretStore(),
      tap: tap,
    );
    addTearDown(tapped.close);
    final result = await tapped.handle('board.setup', {
      'port': b.tty,
      'ssid': 'HomeNet',
      'password': 'hunter2-secret',
    });
    expect(result['ok'], isTrue, reason: '$result');
    expect(captured.join(), contains('wifi.set'));
    expect(captured.join(), isNot(contains('hunter2-secret')));
  });

  test(
    'links connect a button, a knob and a threshold across two boards',
    () async {
      final desk = await board(node: 'desk_board');
      final lamp = await board(node: 'lamp_board');
      await ok('device.add', {
        'id': 'desk',
        'driver': 'omniflow_board',
        'host': '127.0.0.1',
        'port': desk.udpPort,
        'settings': {
          'pins': {
            'button': {
              'pin': 3,
              'mode': 'in_pullup',
              'watch': {'ms': 10},
            },
            'knob': {
              'pin': 16,
              'mode': 'adc',
              'watch': {'ms': 10, 'delta': 0},
            },
          },
        },
      });
      await sim('desk', 3, 1); // released
      await stateOf('desk', (s) => s['button'] == false);
      await ok('device.add', {
        'id': 'lamp',
        'driver': 'omniflow_board',
        'host': '127.0.0.1',
        'port': lamp.udpPort,
        'settings': {
          'pins': {
            'relay': {'pin': 2, 'mode': 'out'},
            'arm': {'pin': 5, 'mode': 'servo'},
          },
        },
      });
      Future<Object?> pinOnLamp(int pin) async =>
          (await engine.devices.sendCommand('lamp', {
            'cmd': 'pin.read',
            'pin': pin,
          })).json?['value'];

      final toggle = await ok('link.create', {
        'from': 'desk.button',
        'to': 'lamp.relay',
        'mode': 'toggle',
      });
      expect(toggle['name'], 'desk.button toggles lamp.relay');
      await ok('link.create', {
        'from': 'desk.knob',
        'to': 'lamp.arm',
        'mode': 'follow',
      });
      await ok('link.create', {
        'from': 'desk.knob',
        'to': 'lamp.relay',
        'mode': 'threshold',
        'below': 20,
        'set': false,
      });
      expect((await ok('link.list', {}))['links'] as List, hasLength(3));

      // Press and release twice: on, then off.
      await sim('desk', 3, 0);
      await stateOf('lamp', (s) => s['relay'] == true);
      expect(await pinOnLamp(2), 1);
      await sim('desk', 3, 1);
      await stateOf('desk', (s) => s['button'] == false);
      await sim('desk', 3, 0);
      await stateOf('lamp', (s) => s['relay'] == false);
      expect(await pinOnLamp(2), 0);
      await sim('desk', 3, 1);

      // The knob at 50% puts the servo at 90 degrees.
      await sim('desk', 16, 50);
      await stateOf('lamp', (s) => s['arm'] == 90);
      expect(await pinOnLamp(5), 90);

      // Relay on, then the knob drops below 20: the threshold turns it off.
      await ok('device.invoke', {
        'id': 'lamp',
        'capability': 'relay',
        'params': {'value': true},
      });
      await sim('desk', 16, 10);
      await stateOf('lamp', (s) => s['relay'] == false);
      expect(await pinOnLamp(2), 0);

      final bad = await engine.handle('link.create', {
        'from': 'desk.button',
        'to': 'lamp.arm',
        'mode': 'toggle',
      });
      expect(
        '${bad['error']}',
        contains('only an on/off toggle can be toggled'),
      );
      final fromNumber = await engine.handle('link.create', {
        'from': 'desk.knob',
        'to': 'lamp.relay',
        'mode': 'toggle',
      });
      expect(
        '${fromNumber['error']}',
        contains('is a number, so it is never on'),
      );
      final options = await ok('link.options', {'from': 'desk.knob'});
      expect(options['modes'], ['follow', 'threshold']);
      final targets = {
        for (final t in (options['targets'] as List).cast<Map>())
          t['to']: t['modes'],
      };
      expect(targets['lamp.arm'], ['follow', 'threshold']);
      expect(targets['lamp.relay'], ['threshold']);
      final mismatch = await engine.handle('link.create', {
        'from': 'desk.button',
        'to': 'lamp.arm',
        'mode': 'follow',
      });
      expect(
        '${mismatch['error']}',
        contains('one is on/off and the other a number'),
      );
      final unknown = await engine.handle('link.create', {
        'from': 'desk.door',
        'to': 'lamp.relay',
        'mode': 'toggle',
      });
      expect(
        '${unknown['error']}',
        contains('desk has no state door (it has button, knob)'),
      );
    },
  );

  test('a board refuses setup commands over Wi-Fi', () async {
    final b = await board(node: 'shed_board');
    final udp = await UdpTransport.bind();
    addTearDown(udp.close);
    final reply = await udp.request(
      InternetAddress.loopbackIPv4,
      b.udpPort!,
      utf8.encode('{"cmd":"wifi.set","ssid":"evil","password":"x","id":7}'),
      timeout: const Duration(seconds: 2),
    );
    expect(reply.text, contains('setup commands are only taken over USB'));
  });

  test('device messages count only from local networks', () {
    for (final local in [
      '127.0.0.1',
      '10.1.2.3',
      '172.20.0.5',
      '192.168.1.40',
      '169.254.3.4',
      'fd00::1',
    ]) {
      expect(
        isLocalNetworkAddress(InternetAddress(local)),
        isTrue,
        reason: local,
      );
    }
    for (final remote in [
      '8.8.8.8',
      '172.32.0.1',
      '100.64.0.1',
      '2001:db8::1',
    ]) {
      expect(
        isLocalNetworkAddress(InternetAddress(remote)),
        isFalse,
        reason: remote,
      );
    }
  });

  test('an active-low relay starts off and is driven inverted', () async {
    final b = await board(node: 'relay_board');
    final added = await ok('device.add', {
      'id': 'relay',
      'driver': 'omniflow_board',
      'host': '127.0.0.1',
      'port': b.udpPort,
      'settings': {
        'pins': {
          'pump': {'pin': 2, 'mode': 'out', 'invert': true},
        },
      },
    });
    expect(
      (added['provisioned'] as Map)['warnings'],
      boardKeyWarnings(const {'key': false}),
    );
    expect((added['device'] as Map)['state'], containsPair('pump', false));
    Future<Object?> level() async => (await engine.devices.sendCommand(
      'relay',
      {'cmd': 'pin.read', 'pin': 2},
    )).json?['value'];
    expect(await level(), 1, reason: 'off is HIGH on an active-low relay');

    await ok('device.invoke', {
      'id': 'relay',
      'capability': 'pump',
      'params': {'value': true},
    });
    expect(await level(), 0);
    await stateOf('relay', (s) => s['pump'] == true);

    final again = await ok('board.provision', {'id': 'relay'});
    expect(again['warnings'], boardKeyWarnings(const {'key': false}));
    expect(await level(), 0, reason: 'a new setup keeps it on as remembered');
    await ok('device.invoke', {
      'id': 'relay',
      'capability': 'pump',
      'params': {'value': false},
    });
    expect(await level(), 1);
  });

  test('rf_send reaches the board with its defaults', () async {
    final b = await board(node: 'rf_board');
    await ok('device.add', {
      'id': 'rf',
      'driver': 'omniflow_board',
      'host': '127.0.0.1',
      'port': b.udpPort,
    });
    final sent = engine.events.firstWhere(
      (e) => e['event'] == 'board.event' && e['type'] == 'sim.rf',
    );
    await ok('device.invoke', {
      'id': 'rf',
      'capability': 'rf_send',
      'params': {'code': 5393},
    });
    final payload =
        (await sent.timeout(const Duration(seconds: 5)))['payload'] as Map;
    expect(
      (payload['code'], payload['bits'], payload['protocol']),
      (5393, 24, 1),
    );
    final refused = await engine.handle('device.invoke', {
      'id': 'rf',
      'capability': 'rf_send',
      'params': {'code': 5393, 'bits': 40},
    });
    expect((refused['error'] as Map)['type'], 'invalid');
  });

  test('a pin removed from the setting is released on the board', () async {
    final b = await board(node: 'bench_board');
    await ok('device.add', {
      'id': 'bench',
      'driver': 'omniflow_board',
      'host': '127.0.0.1',
      'port': b.udpPort,
      'settings': {'pins': pins},
    });
    await ok('board.pins', {
      'id': 'bench',
      'pins': {'relay': pins['relay']},
    });
    final describe = (await engine.devices.sendCommand('bench', {
      'cmd': 'describe',
    })).json!;
    expect(pinsSetOnBoard(describe), [2]);
  });
}
