import 'dart:convert';
import 'dart:io';

import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:omniflow_engine/src/ir/ac_protocols.dart';
import 'package:omniflow_engine/src/ir/ir_commands.dart';
import 'package:omniflow_engine/src/ir/ir_protocols.dart';
import 'package:omniflow_engine/src/ir/ir_remote.dart';
import 'package:omniflow_engine/src/ir/ir_runtime.dart';
import 'package:test/test.dart';

import 'ir_decode.dart';

/// The board's side: records each command as the board channel would
/// get it.
class FakeBoard implements DriverChannel {
  final requests = <ChannelRequest>[];

  @override
  Future<ChannelReply> send(ChannelRequest request) async {
    requests.add(request);
    return const ChannelReply({'event': 'ack'});
  }
}

const phoneThing = Device(
  id: 'phone',
  name: 'Pixel',
  driverId: 'phone',
  host: 'virtual',
);

Device board({List<String> periph = const ['ir'], Object? buttons}) => Device(
  id: 'den_board',
  name: 'Den board',
  driverId: 'omniflow_board',
  host: '10.0.0.9',
  settings: {'periph': periph, 'buttons': ?buttons},
);

Device remote(String id, String codeset, {String sender = 'phone'}) => Device(
  id: id,
  name: id,
  driverId: irRemoteDriverId,
  host: irRemoteHost,
  settings: {irCodesetSetting: codeset, irSenderSetting: sender},
);

void main() {
  late InMemoryDeviceStore store;
  late DeviceService devices;
  late DriverRegistry registry;
  late FakeBoard boardChannel;
  late IrRuntime ir;
  late IrCommands commands;
  late List<ChannelRequest> phoneActs;
  late List<Map<String, Object?>> added;

  setUp(() async {
    registry = DriverRegistry.withBuiltIns();
    if (registry[irRemoteDriverId] == null) {
      registry.register(
        jsonDecode(
          File('../../drivers/ir_remote.omni_driver.json').readAsStringSync(),
        ),
      );
    }
    store = InMemoryDeviceStore();
    boardChannel = FakeBoard();
    ir = IrRuntime(digitGap: Duration.zero);
    devices = DeviceService(
      registry: registry,
      store: store,
      channels: {
        TransportType.ir: IrChannel(ir),
        TransportType.omniflow: boardChannel,
      },
    );
    phoneActs = [];
    added = [];
    Future<Device> phone([String? id]) async =>
        (await store.get(id ?? 'phone'))!;
    ir.attach(
      devices: devices,
      registry: registry,
      phone: phone,
      // PhoneActions.act emits phone.action with the request's params and
      // waits for phone.actionDone; the fake answers at once.
      act: (request, action) async {
        expect(action, irTransmitAction);
        phoneActs.add(request);
        return const ChannelReply({'done': true});
      },
    );
    commands = IrCommands(
      ir,
      devices: devices,
      registry: registry,
      allDevices: store.all,
      phone: phone,
      addDevice: (args) async {
        added.add(args);
        return {'device': args};
      },
    );
    await store.put(phoneThing);
  });

  Future<Map<String, Object?>> call(String name, Map<String, Object?> args) =>
      commands.commands[name]!(args);

  List<int> patternOf(ChannelRequest r) =>
      (r.context.params['pattern'] as List).cast<int>();

  group('the phone sends', () {
    test('a TV key through the phone action path', () async {
      await store.put(remote('tv', 'tv.lg'));
      await devices.invoke('tv', 'power', const {});
      final act = phoneActs.single;
      expect(act.device.id, 'phone');
      expect(act.command, {'phoneAction': irTransmitAction});
      expect(act.manifest.capability(irTransmitAction)?.label, 'Send infrared');
      expect(act.context.params['frequency'], 38000);
      expect(patternOf(act), necSignal(0x04, 0x08).pattern);
    });

    test('a channel number one digit at a time', () async {
      await store.put(remote('tv', 'tv.samsung'));
      await devices.invoke('tv', 'channel_number', const {'value': '105'});
      expect(phoneActs, hasLength(3));
      expect(patternOf(phoneActs[0]), samsung32Signal(7, 0x04).pattern);
      expect(patternOf(phoneActs[1]), samsung32Signal(7, 0x11).pattern);
      expect(patternOf(phoneActs[2]), samsung32Signal(7, 0x09).pattern);
    });

    test('RC5 flips the toggle bit on each press', () async {
      await store.put(remote('tv', 'tv.philips_rc5'));
      await devices.invoke('tv', 'power', const {});
      await devices.invoke('tv', 'power', const {});
      final words = [for (final a in phoneActs) rc5WordOf(patternOf(a))];
      expect(words[0] & 0x3F, 12);
      expect(words[0] & 0x800, isNot(words[1] & 0x800));
    });

    test('a phone without an IR blaster is refused, nothing is sent', () async {
      await store.put(phoneThing.copyWith(state: {irEmitterState: false}));
      await store.put(remote('tv', 'tv.lg'));
      await expectLater(
        devices.invoke('tv', 'power', const {}),
        throwsA(
          isA<ApiError>()
              .having((e) => e.type, 'type', 'unavailable')
              .having((e) => e.message, 'message', contains('no IR blaster')),
        ),
      );
      expect(phoneActs, isEmpty);
    });

    test('a carrier the blaster lacks is refused', () async {
      await store.put(
        phoneThing.copyWith(
          state: {
            irEmitterState: true,
            irFrequenciesState: [
              [30000, 38000],
            ],
          },
        ),
      );
      await store.put(remote('tv', 'tv.sony'));
      await expectLater(
        devices.invoke('tv', 'power', const {}),
        throwsA(
          isA<ApiError>().having((e) => e.message, 'm', contains('40 kHz')),
        ),
      );
      await store.put(remote('lg', 'tv.lg'));
      await devices.invoke('lg', 'mute', const {});
      expect(phoneActs, hasLength(1));
    });

    test('a key the codeset lacks is not one of its capabilities', () async {
      await store.put(remote('tv', 'tv.sony'));
      // The manifest narrows to the codeset's keys, so the device service
      // refuses the key before the channel is reached.
      await expectLater(
        devices.invoke('tv', 'power_on', const {}),
        throwsA(isA<DeviceNotFoundException>()),
      );
      expect(phoneActs, isEmpty);
    });
  });

  group('a board sends', () {
    test('NEC through its ir_nec capability', () async {
      await store.put(board());
      await store.put(remote('tv', 'tv.lg', sender: 'den_board'));
      await devices.invoke('tv', 'volume_up', const {});
      final r = boardChannel.requests.single;
      expect(r.device.id, 'den_board');
      expect(r.context.params, {'address': 4, 'command': 2});
      expect((r.command as Map)['cmd'], 'ir.send');
      expect(phoneActs, isEmpty);
    });

    test('SIRC as its own SONY frame, others as raw times', () async {
      await store.put(board());
      await store.put(remote('sony', 'tv.sony', sender: 'den_board'));
      await store.put(remote('sam', 'tv.samsung', sender: 'den_board'));
      await devices.invoke('sony', 'power', const {});
      await devices.invoke('sam', 'power', const {});
      expect(boardChannel.requests[0].command, {
        'cmd': 'ir.send',
        'protocol': 'SONY',
        'code': 0x95,
        'bits': 12,
      });
      final raw = boardChannel.requests[1].command as Map;
      expect(raw['protocol'], 'raw');
      expect(raw['khz'], 38);
      expect(
        (raw['raw'] as String).split(',').map(int.parse).toList(),
        samsung32Signal(7, 0x02).pattern,
      );
    });

    test('a board with no IR LED is refused in words', () async {
      await store.put(board(periph: const ['ir_rx']));
      await store.put(remote('tv', 'tv.lg', sender: 'den_board'));
      await expectLater(
        devices.invoke('tv', 'power', const {}),
        throwsA(
          isA<ApiError>().having((e) => e.message, 'm', contains('IR LED')),
        ),
      );
      expect(boardChannel.requests, isEmpty);
    });

    test('a frame too long for a board says to use the phone', () async {
      await store.put(board());
      await store.put(remote('ac', 'ac.samsung', sender: 'den_board'));
      await expectLater(
        devices.invoke('ac', 'ac_state', const {'power': true}),
        throwsA(
          isA<ApiError>().having((e) => e.message, 'm', contains('phone')),
        ),
      );
    });
  });

  group('air conditioners', () {
    test(
      'ac_state builds the frame from the kept state and keeps it',
      () async {
        await store.put(remote('ac', 'ac.lg'));
        final r = await call('ir.ac', {
          'id': 'ac',
          'mode': 'cool',
          'temperature': 25,
          'fan': 'high',
        });
        // Setting a mode on an AC that was off turns it on, as its remote does.
        expect(r['ac'], {
          'power': true,
          'mode': 'cool',
          'temperature': 25,
          'fan': 'high',
          'swing': false,
        });
        final bits = pulseDistanceBits(
          patternOf(phoneActs.single),
          from: 2,
          count: 28,
          threshold: 1000,
        );
        expect(msbValue(bits), 0x8800A4E);
        final kept = (await store.get('ac'))!.state;
        expect(kept[acStateKeys.temperature], 25);
        expect(kept[acStateKeys.power], true);
      },
    );

    test(
      'one field at a time keeps the rest, and off is the off frame',
      () async {
        await store.put(remote('ac', 'ac.lg'));
        await call('ir.ac', {'id': 'ac', 'power': true, 'temperature': 22});
        await devices.invoke('ac', 'ac_temperature', const {'value': 25});
        await ir.written('ac');
        expect((await store.get('ac'))!.state[acStateKeys.temperature], 25);
        await devices.invoke('ac', 'ac_power', const {'value': false});
        await ir.written('ac');
        final bits = pulseDistanceBits(
          patternOf(phoneActs.last),
          from: 2,
          count: 28,
          threshold: 1000,
        );
        expect(msbValue(bits), LgAc.offFrame);
        expect((await store.get('ac'))!.state[acStateKeys.power], false);
        expect((await store.get('ac'))!.state[acStateKeys.temperature], 25);
      },
    );

    test('a mode the unit lacks is refused before anything is sent', () async {
      await store.put(remote('ac', 'ac.voltas'));
      await expectLater(
        call('ir.ac', {'id': 'ac', 'mode': 'auto'}),
        // The narrowed manifest lists only the modes the unit has.
        throwsA(
          anyOf(
            isA<ApiError>().having((e) => e.message, 'm', contains('no auto')),
            isA<ValidationException>().having(
              (e) => e.issues.map((i) => i.message).join(),
              'issues',
              contains('cool, dry, fan, heat'),
            ),
          ),
        ),
      );
      expect(phoneActs, isEmpty);
    });
  });

  group('learned codes', () {
    final buttons = {
      'tv_power': {'kind': 'ir', 'protocol': 'NEC', 'address': 4, 'command': 8},
      'amp_on': {'kind': 'ir', 'protocol': 'SONY', 'code': 0x95, 'bits': 12},
      'fan': {
        'kind': 'ir',
        'protocol': 'raw',
        'raw': '9000,4500,560',
        'khz': 38,
      },
      'gate': {'kind': 'rf', 'code': 5393, 'bits': 24, 'protocol': 1},
    };

    test('a code a board learned is sent by the phone', () async {
      await store.put(board(buttons: buttons));
      await call('ir.send', {'sender': 'phone', 'code': buttons['tv_power']});
      await call('ir.send', {'sender': 'phone', 'code': buttons['amp_on']});
      await call('ir.send', {'sender': 'phone', 'code': buttons['fan']});
      expect(patternOf(phoneActs[0]), necSignal(4, 8).pattern);
      expect(patternOf(phoneActs[1]), sircSignal(12, 1, 0x15).pattern);
      expect(patternOf(phoneActs[2]), [9000, 4500, 560]);
      expect(phoneActs[2].context.params['frequency'], 38000);
    });

    test('a learned codeset sends the board\'s buttons by name', () async {
      await store.put(board(buttons: buttons));
      await store.put(remote('den_tv', 'learned.den_board'));
      final page = await call('ir.remote', {'id': 'den_tv'});
      expect(
        [for (final k in page['keys'] as List) (k as Map)['key']],
        ['tv_power', 'amp_on', 'fan'],
      );
      await call('ir.send', {'id': 'den_tv', 'key': 'tv_power'});
      expect(patternOf(phoneActs.single), necSignal(4, 8).pattern);
    });
  });

  group('commands', () {
    test('ir.status hides IR until the phone or a board can send', () async {
      var s = await call('ir.status', {});
      expect(s['hasEmitter'], isNull);
      expect(s['available'], false);
      await call('phone.ir', {'hasEmitter': false});
      s = await call('ir.status', {});
      expect(s['hasEmitter'], false);
      expect(s['available'], false);
      await store.put(board());
      s = await call('ir.status', {});
      expect(s['available'], true);
      expect(s['senders'], [
        {'id': 'den_board', 'name': 'Den board', 'kind': 'board'},
      ]);
      await call('phone.ir', {
        'hasEmitter': true,
        'frequencies': [
          [30000, 60000],
        ],
      });
      s = await call('ir.status', {});
      expect(s['frequencies'], [
        [30000, 60000],
      ]);
      expect((s['senders'] as List).first, {
        'id': 'phone',
        'name': 'Pixel',
        'kind': 'phone',
      });
    });

    test('phone.ir checks what it is told', () async {
      await expectLater(call('phone.ir', {}), throwsA(isA<ApiError>()));
      await expectLater(
        call('phone.ir', {
          'hasEmitter': true,
          'frequencies': [
            [60000, 30000],
          ],
        }),
        throwsA(isA<ApiError>()),
      );
    });

    test('ir.codesets lists brands with the codesets to try', () async {
      final r = await call('ir.codesets', {'kind': 'tv'});
      final brands = {
        for (final b in r['brands'] as List) (b as Map)['brand']: b,
      };
      expect((brands['Philips'] as Map)['codesets'], [
        'tv.philips',
        'tv.philips_rc5',
      ]);
      expect((brands['TCL'] as Map)['learn'], true);
      expect(
        (r['codesets'] as List).every((c) => (c as Map)['kind'] == 'tv'),
        isTrue,
      );
      await expectLater(
        call('ir.codesets', {'kind': 'fridge'}),
        throwsA(isA<ApiError>()),
      );
    });

    test('ir.send tests a codeset key before the remote is added', () async {
      final r = await call('ir.send', {
        'sender': 'phone',
        'codeset': 'tv.panasonic',
        'key': 'power',
      });
      expect(r['via'], 'phone');
      expect(
        patternOf(phoneActs.single),
        kaseikyoSignal(panasonicVendor, 8, 0x3D).pattern,
      );
    });

    test('ir.send tests an AC codeset by turning it on', () async {
      await call('ir.send', {
        'sender': 'phone',
        'codeset': 'ac.lg',
        'key': 'power_on',
      });
      final bits = pulseDistanceBits(
        patternOf(phoneActs.single),
        from: 2,
        count: 28,
        threshold: 1000,
      );
      expect(
        msbValue(bits),
        LgAc.frameOf(const AcState(power: true, temperature: 24)),
      );
      await expectLater(
        call('ir.send', {'sender': 'phone', 'codeset': 'ac.lg', 'key': 'mute'}),
        throwsA(isA<ApiError>()),
      );
    });

    test('ir.send.raw checks the pattern and sends it as is', () async {
      await call('ir.send.raw', {
        'sender': 'phone',
        'frequency': 38000,
        'pattern': [9000, 4500, 562],
      });
      expect(patternOf(phoneActs.single), [9000, 4500, 562]);
      await expectLater(
        call('ir.send.raw', {
          'sender': 'phone',
          'frequency': 38000,
          'pattern': ['x'],
        }),
        throwsA(isA<ApiError>()),
      );
    });

    test('ir.encode gives the signal without sending', () async {
      final r = await call('ir.encode', {'codeset': 'tv.lg', 'key': 'power'});
      expect(r['pattern'], necSignal(4, 8).pattern);
      expect(phoneActs, isEmpty);
    });

    test('ir.add adds through device.add with a free id', () async {
      await store.put(remote('tv_samsung', 'tv.samsung'));
      await call('ir.add', {
        'codeset': 'tv.samsung',
        'sender': 'phone',
        'room': 'Living',
      });
      expect(added.single, {
        'id': 'tv_samsung_2',
        'driver': irRemoteDriverId,
        'host': irRemoteHost,
        'name': 'Samsung TV',
        'room': 'Living',
        'settings': {irCodesetSetting: 'tv.samsung', irSenderSetting: 'phone'},
      });
      await expectLater(
        call('ir.add', {'codeset': 'tv.nope', 'sender': 'phone'}),
        throwsA(isA<ApiError>().having((e) => e.type, 't', 'not_found')),
      );
      await expectLater(
        call('ir.add', {'codeset': 'tv.lg', 'sender': 'tv_samsung'}),
        throwsA(isA<ApiError>().having((e) => e.type, 't', 'invalid')),
      );
    });

    test('ir.remote gives an AC what its protocol takes', () async {
      await store.put(remote('ac', 'ac.voltas'));
      final r = await call('ir.remote', {'id': 'ac'});
      final ac = r['ac'] as Map;
      expect(ac['modes'], ['cool', 'dry', 'fan', 'heat']);
      expect(ac['known'], false);
      expect(r['keys'], isEmpty);
    });
  });

  group('the driver', () {
    test('parses, and narrows to the codeset', () {
      final base = registry[irRemoteDriverId]!;
      expect(base.transport.type, TransportType.ir);
      final sony = irManifestFor(base, remote('tv', 'tv.sony'));
      final ids = {for (final c in sony.capabilities) c.id};
      expect(ids, containsAll(['power', 'back', 'channel_number']));
      expect(ids, isNot(contains('power_on')));
      expect(ids.any((i) => i.startsWith('ac_')), isFalse);
      final voltas = irManifestFor(base, remote('ac', 'ac.voltas'));
      expect({for (final c in voltas.capabilities) c.id}, irAcCapabilities);
      expect(voltas.capability('ac_mode')!.params['value']!.values, [
        'cool',
        'dry',
        'fan',
        'heat',
      ]);
      expect(voltas.capability('ac_state')!.params['mode']!.values, [
        'cool',
        'dry',
        'fan',
        'heat',
      ]);
      // A learned codeset keeps every key: the board's buttons are read
      // when it sends.
      expect(irManifestFor(base, remote('x', 'learned.den_board')), same(base));
    });
  });
}
