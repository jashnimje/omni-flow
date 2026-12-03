import 'dart:async';
import 'dart:io';

import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:omniflow_engine/src/api/hub_phone_session.dart'
    show phoneCommandRefusal;
import 'package:omniflow_engine/src/api/security_mode.dart';
import 'package:omniflow_engine/src/api/things_runtime.dart'
    show personDriverId, virtualHost;
import 'package:test/test.dart';

import '../devices/fake_mdns.dart';
import '../support/fake_wiz_bulb.dart';

/// A clock whose time moves only when a test says so, so delays of a
/// minute pass at once.
class FakeSecurityClock extends SecurityClock {
  var at = DateTime.utc(2026, 12, 2, 20);
  final _timers = <_FakeTimer>[];

  @override
  DateTime now() => at;

  @override
  Timer after(Duration delay, void Function() callback) {
    final t = _FakeTimer(at.add(delay), callback);
    _timers.add(t);
    return t;
  }

  /// Moves time on by [d], running each timer that comes due.
  void advance(Duration d) {
    at = at.add(d);
    for (final t in [..._timers]) {
      if (t.isActive && !t.due.isAfter(at)) {
        t.cancel();
        t.callback();
      }
    }
    _timers.removeWhere((t) => !t.isActive);
  }
}

class _FakeTimer implements Timer {
  _FakeTimer(this.due, this.callback);

  final DateTime due;
  final void Function() callback;
  var _active = true;

  @override
  void cancel() => _active = false;

  @override
  bool get isActive => _active;

  @override
  int get tick => 0;
}

const _things = [
  Device(
    id: 'hall',
    name: 'Hall sensor',
    driverId: 'zigbee2mqtt_device',
    host: '127.0.0.1',
    port: 1,
    settings: {'friendlyName': 'hall'},
    state: {'occupancy': false, 'contact': true},
  ),
  Device(
    id: 'back',
    name: 'Back door',
    driverId: 'zigbee2mqtt_device',
    host: '127.0.0.1',
    port: 1,
    settings: {'friendlyName': 'back'},
    state: {'contact': true},
  ),
  Device(
    id: 'jade',
    name: 'Jade',
    driverId: personDriverId,
    host: virtualHost,
    state: {'home': true, 'place': null},
  ),
];

void main() {
  late Directory home;
  late OmniEngine engine;
  late FakeSecurityClock clock;
  late FakeWizBulb siren;
  late List<Map<String, Object?>> events;
  StreamSubscription<Map<String, Object?>>? sub;

  Future<void> openEngine() async {
    engine = await OmniEngine.open(
      home: home,
      secrets: InMemorySecretStore(),
      mdns: MdnsDiscovery(client: () => FakeMdns(const [])),
    );
    sub = engine.events.listen(events.add);
  }

  Future<Map<String, Object?>> ok(
    String command, [
    Map<String, Object?> args = const {},
  ]) async {
    final r = await engine.handle(command, args);
    expect(r['ok'], isTrue, reason: '$command: $r');
    return r;
  }

  Future<String> state() async => (await ok('security.get'))['state'] as String;

  Future<void> push(String id, Map<String, Object?> state) async {
    await engine.devices.applyPush(id, state);
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 100));

  setUp(() async {
    home = await Directory.systemTemp.createTemp('omni_security');
    final db = OmniDatabase.file(File('${home.path}/omniflow.sqlite'));
    for (final d in _things) {
      await DriftDeviceStore(db).put(d);
    }
    await db.close();
    clock = FakeSecurityClock();
    HouseSecurity.clock = clock;
    events = [];
    siren = await FakeWizBulb.start(module: 'ESP06_SHDW9_01', range: null);
    await openEngine();
    await ok('device.add', {
      'id': 'siren',
      'name': 'Hall light',
      'driver': 'philips_wiz_udp',
      'host': siren.host,
      'port': siren.port,
    });
  });

  tearDown(() async {
    await sub?.cancel();
    await engine.close();
    siren.close();
    HouseSecurity.clock = SecurityClock.system;
    await home.delete(recursive: true);
  });

  Future<void> setUpSecurity({int entry = 30, int exit = 60}) =>
      ok('security.set', {
        'sensors': [
          {'ref': 'hall.occupancy', 'away': true, 'home': false},
          {'ref': 'hall.contact', 'trips': false, 'away': true, 'home': true},
          {
            'ref': 'back.contact',
            'trips': false,
            'away': true,
            'home': true,
            'instant': true,
          },
        ],
        'entryDelaySeconds': entry,
        'exitDelaySeconds': exit,
        'sirens': ['siren.power'],
        'notify': true,
      });

  List<bool> sirenStates() => [
    for (final r in siren.requests)
      if (r['method'] == 'setState') (r['params'] as Map)['state'] as bool,
  ];

  test('offers motion, door and binary sensors and the switches as sirens, '
      'and refuses what is not one', () async {
    final got = await ok('security.get');
    expect(got['state'], 'disarmed');
    expect(got['words'], 'Off');
    final choices = {
      for (final c in got['sensorChoices'] as List)
        (c as Map)['ref']: (c['kind'], c['trips']),
    };
    expect(choices['hall.occupancy'], ('motion', true));
    expect(choices['hall.contact'], ('door', false));
    expect(choices.containsKey('hall.temperature'), isFalse);
    expect([
      for (final c in got['sirenChoices'] as List) (c as Map)['ref'],
    ], contains('siren.power'));
    final bad = await engine.handle('security.set', {
      'sensors': ['nobody.motion'],
    });
    expect((bad['error'] as Map)['type'], 'invalid');
    final badSiren = await engine.handle('security.set', {
      'sirens': ['hall.occupancy'],
    });
    expect((badSiren['error'] as Map)['type'], 'invalid');
    final noSensors = await engine.handle('security.arm', {'mode': 'away'});
    expect((noSensors['error'] as Map)['message'], contains('sensors'));
  });

  test('arming away waits the exit delay, then motion starts the entry '
      'delay, and disarming inside it cancels the alarm', () async {
    await setUpSecurity();
    final armed = await ok('security.arm', {'mode': 'away'});
    expect(armed['state'], 'exit_delay');
    expect(armed['secondsLeft'], 60);
    // Walking out during the exit delay does not count.
    await push('hall', {'occupancy': true});
    await push('hall', {'occupancy': false});
    expect(await state(), 'exit_delay');
    clock.advance(const Duration(seconds: 60));
    await settle();
    expect(await state(), 'armed_away');
    await push('hall', {'occupancy': true});
    final pending = await ok('security.get');
    expect(pending['state'], 'entry_delay');
    expect(pending['trippedBy'], 'hall.occupancy');
    expect(pending['secondsLeft'], 30);
    expect(
      events.where((e) => e['event'] == 'flow.announce').map((e) => e['title']),
      contains('Hall sensor opened while armed'),
    );
    clock.advance(const Duration(seconds: 20));
    await ok('security.disarm');
    clock.advance(const Duration(seconds: 20));
    await settle();
    expect(await state(), 'disarmed');
    expect(sirenStates(), isEmpty);
    expect(
      events
          .where((e) => e['event'] == 'flow.announce' && e['title'] is String)
          .map((e) => e['title']),
      isNot(contains(startsWith('Alarm'))),
    );
  });

  test(
    'the entry delay running out sets the alarm off: sirens on, the '
    'notification and the triggered event, and disarm turns them off',
    () async {
      await setUpSecurity(exit: 0);
      expect(
        (await ok('security.arm', {'mode': 'away'}))['state'],
        'armed_away',
      );
      await push('hall', {'contact': false});
      expect(await state(), 'entry_delay');
      clock.advance(const Duration(seconds: 30));
      await settle();
      final alarm = await ok('security.get');
      expect(alarm['state'], 'triggered');
      expect(alarm['words'], 'The alarm is going off');
      expect(sirenStates(), [true]);
      final announce = events.lastWhere(
        (e) => e['event'] == 'flow.announce' && e['alert'] == 'security',
      );
      expect(announce['title'], 'Alarm: Hall sensor');
      expect(
        events.any(
          (e) =>
              e['event'] == 'thing.event' &&
              e['thing'] == 'security' &&
              e['key'] == 'triggered' &&
              (e['payload'] as Map)['sensor'] == 'hall.contact',
        ),
        isTrue,
      );
      final rearm = await engine.handle('security.arm', {'mode': 'home'});
      expect((rearm['error'] as Map)['message'], contains('Disarm it first'));
      await ok('security.disarm');
      expect(sirenStates(), [true, false]);
    },
  );

  test('an instant sensor sets the alarm off at once, even inside the entry '
      'delay', () async {
    await setUpSecurity(exit: 0);
    await ok('security.arm', {'mode': 'away'});
    await push('back', {'contact': false});
    expect(await state(), 'triggered');
    await ok('security.disarm');
    await push('back', {'contact': true});
    await ok('security.arm', {'mode': 'away'});
    await push('hall', {'occupancy': true});
    expect(await state(), 'entry_delay');
    await push('back', {'contact': false});
    expect(await state(), 'triggered');
  });

  test('armed at home, a sensor that counts only away is not watched, and '
      'there is no exit delay', () async {
    await setUpSecurity();
    expect((await ok('security.arm', {'mode': 'home'}))['state'], 'armed_home');
    await push('hall', {'occupancy': true});
    expect(await state(), 'armed_home');
    await push('hall', {'contact': false});
    expect(await state(), 'entry_delay');
  });

  test('a sensor already tripped when arming counts only once it trips '
      'again', () async {
    await setUpSecurity(exit: 0);
    await push('hall', {'occupancy': true});
    await ok('security.arm', {'mode': 'away'});
    await push('hall', {'occupancy': true, 'temperature': 20});
    expect(await state(), 'armed_away');
    await push('hall', {'occupancy': false});
    await push('hall', {'occupancy': true});
    expect(await state(), 'entry_delay');
  });

  test('a restart keeps the state, and a delay that ran out while closed '
      'ends as it would have', () async {
    await setUpSecurity();
    await ok('security.arm', {'mode': 'away'});
    await sub?.cancel();
    await engine.close();
    clock.advance(const Duration(minutes: 5));
    await openEngine();
    await settle();
    expect(await state(), 'armed_away');
    await push('hall', {'contact': false});
    expect(await state(), 'entry_delay');
    await sub?.cancel();
    await engine.close();
    await openEngine();
    expect(await state(), 'entry_delay');
    clock.advance(const Duration(seconds: 30));
    await settle();
    expect(await state(), 'triggered');
    final settings = (await ok('security.get'))['settings'] as Map;
    expect(settings['sirens'], ['siren.power']);
    expect(settings['sensors'] as List, hasLength(3));
  });

  test('rules read security.state, start on its events and arm it', () async {
    await setUpSecurity(exit: 0);
    await ok('automation.save', {
      'form': 'rule',
      'trusted': true,
      'spec': {
        'name': 'Tell me when it goes off',
        'when': [
          {'on': 'security.triggered', 'event': true},
        ],
        'onlyIf': [
          {'state': 'security.state', 'op': '==', 'value': 'triggered'},
        ],
        'then': [
          {
            'notify': {'title': 'Rule saw the alarm'},
          },
        ],
      },
    });
    await ok('automation.save', {
      'form': 'rule',
      'trusted': true,
      'spec': {
        'name': 'Armed',
        'when': [
          {
            'on': 'security.changed',
            'event': true,
            'match': {'state': 'armed_away'},
          },
        ],
        'then': [
          {
            'notify': {'title': 'Rule saw arming'},
          },
        ],
      },
    });
    final words = await ok('rule.words', {
      'rule': {
        'name': 'x',
        'when': [
          {'on': 'security.triggered', 'event': true},
        ],
        'onlyIf': [
          {'state': 'security.state', 'op': '==', 'value': 'armed_away'},
        ],
        'then': [
          {'do': 'security.arm_home'},
        ],
      },
    });
    expect('$words', contains('the alarm goes off'));
    expect('$words', contains('security is armed away'));
    expect('$words', contains('arm security, at home'));
    await ok('security.arm', {'mode': 'away'});
    await push('back', {'contact': false});
    await settle();
    final titles = [
      for (final e in events)
        if (e['event'] == 'flow.announce') e['title'],
    ];
    expect(titles, containsAll(['Rule saw arming', 'Rule saw the alarm']));
  });

  test('the offered automation arms when the last person leaves', () async {
    await setUpSecurity();
    final filled = await ok('automation.templates', {
      'id': 'security_arm_when_away',
      'values': <String, Object?>{},
    });
    final spec = ((filled['templates'] as List).single as Map)['spec'];
    await ok('automation.save', {
      'form': 'rule',
      'trusted': true,
      'spec': spec,
    });
    await ok('presence.set', {'home': true, 'person': 'jade'});
    await settle();
    expect(await state(), 'disarmed');
    await ok('presence.set', {'home': false, 'person': 'jade'});
    await settle();
    expect(await state(), 'exit_delay');
  });

  test('agents may read and arm at setup, never disarm or change the '
      'settings, and a phone may', () async {
    expect(agentSetupCommands, containsAll(['security.get', 'security.arm']));
    expect(
      agentUserOnly.keys,
      containsAll(['security.disarm', 'security.set']),
    );
    final refused = await engine.handle('agent.call', {
      'command': 'security.disarm',
    });
    expect((refused['error'] as Map)['type'], 'needs_user');
    final atRead = await engine.handle('agent.call', {
      'command': 'security.get',
    });
    expect((atRead['error'] as Map)['type'], 'needs_user');
    expect(phoneCommandRefusal('security.disarm'), isNull);
    expect(phoneCommandRefusal('security.set'), isNull);
    expect(phoneCommandRefusal('security.arm'), isNull);
    expect(engine.commandNames, containsAll(['security.get', 'security.set']));
  });

  test('a backup keeps the settings and never the state', () async {
    await setUpSecurity(exit: 0);
    await ok('security.arm', {'mode': 'away'});
    final backup = await ok('config.export');
    expect('$backup', contains('siren.power'));
    expect('$backup', isNot(contains('armed_away')));
  });
}
