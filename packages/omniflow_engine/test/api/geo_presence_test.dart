@Timeout(Duration(seconds: 60))
library;

import 'dart:async';
import 'dart:io';

import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:test/test.dart';

import '../devices/fake_mdns.dart';
import 'things_test.dart' show until;

const homeLat = 52.3731;
const homeLon = 4.8926;
double north(double metres) => homeLat + metres / 111195;

/// A place's area on the map: the phone's geofence and location fixes put
/// each phone's person in it, fused with the place's Wi-Fi.
void main() {
  late Directory home;
  late OmniEngine engine;
  late List<Map<String, Object?>> events;
  late StreamSubscription<Map<String, Object?>> sub;

  Future<void> open() async {
    engine = await OmniEngine.open(
      home: home,
      secrets: InMemorySecretStore(),
      mdns: MdnsDiscovery(client: () => FakeMdns(const [])),
    );
    events = [];
    sub = engine.events.listen(events.add);
  }

  Future<void> close() async {
    await sub.cancel();
    await engine.close();
  }

  setUp(() async {
    home = await Directory.systemTemp.createTemp('omni_geo_presence');
    await open();
  });

  tearDown(() async {
    await close();
    await home.delete(recursive: true);
  });

  Future<Map<String, Object?>> ok(
    String command, [
    Map<String, Object?> args = const {},
  ]) async {
    final r = await engine.handle(command, args);
    expect(r['ok'], isTrue, reason: '$command: $r');
    return r;
  }

  Future<Map<String, Object?>> fails(
    String command,
    Map<String, Object?> args,
  ) async {
    final r = await engine.handle(command, args);
    expect(r['ok'], isFalse, reason: '$command: $r');
    return Map<String, Object?>.from(r['error'] as Map);
  }

  Future<Map<String, Object?>> stateOf(String id) async => Map.from(
    ((await ok('device.get', {'id': id}))['device'] as Map)['state'] as Map,
  );

  Future<void> homePlace({bool wifi = false}) => ok('zone.save', {
    'zone': {
      'id': 'home',
      'name': 'Home',
      'geo': {'latitude': homeLat, 'longitude': homeLon, 'radiusM': 150},
      if (wifi)
        'wifi': {
          'ssids': ['HomeNet'],
          'awayAfterMs': 0,
        },
    },
  });

  test(
    'the geofence moves the person home and away, said to be by gps',
    () async {
      await homePlace();
      await ok('device.add', {'id': 'jade', 'driver': 'person'});
      final zones = await ok('zone.list');
      expect((zones['zones'] as List).single['geo'], {
        'latitude': homeLat,
        'longitude': homeLon,
        'radiusM': 150.0,
      });
      expect(zones['needGeo'], ['home']);

      await ok('phone.geofence', {'zone': 'home', 'event': 'entered'});
      await until(() async => (await stateOf('jade'))['home'] == true);
      final jade = await stateOf('jade');
      expect(jade['homeSource'], 'gps');
      expect(jade['place'], 'home');
      expect(await stateOf('home'), {
        'inside': true,
        'people': ['jade'],
      });
      expect(
        [
          for (final e in events)
            if (e['event'] == 'zone.changed') e['transition'],
        ],
        ['entered'],
      );

      await ok('phone.geofence', {'zone': 'home', 'event': 'exited'});
      await until(() async => (await stateOf('jade'))['home'] == false);
    },
  );

  test('a location fix is checked against the circle and never kept', () async {
    await homePlace();
    await ok('device.add', {'id': 'jade', 'driver': 'person'});
    await ok('phone.location', {
      'latitude': homeLat,
      'longitude': homeLon,
      'accuracyM': 900,
    });
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(
      (await stateOf('jade'))['home'],
      isFalse,
      reason: 'a fix wider than the circle says nothing',
    );
    await ok('phone.location', {
      'latitude': north(60),
      'longitude': homeLon,
      'accuracyM': 20,
    });
    await until(() async => (await stateOf('jade'))['home'] == true);
    final phone = await stateOf('phone');
    expect(
      phone.keys.where((k) => k.contains('lat') || k.contains('lon')),
      isEmpty,
      reason: 'the position is not stored on the phone',
    );
    await ok('phone.location', {'latitude': north(2000), 'longitude': homeLon});
    await until(() async => (await stateOf('jade'))['home'] == false);
  });

  test('the circle and the Wi-Fi are fused', () async {
    await homePlace(wifi: true);
    await ok('device.add', {'id': 'jade', 'driver': 'person'});
    await ok('phone.geofence', {'zone': 'home', 'event': 'entered'});
    await until(() async => (await stateOf('jade'))['home'] == true);
    await ok('phone.wifi', {'ssid': 'HomeNet'});
    await ok('phone.geofence', {'zone': 'home', 'event': 'exited'});
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(
      (await stateOf('jade'))['home'],
      isTrue,
      reason: 'still on the home Wi-Fi',
    );
    await ok('phone.wifi', {'ssid': 'Cafe'});
    await until(() async => (await stateOf('jade'))['home'] == false);
  });

  test('two phones move two people', () async {
    await homePlace();
    await ok('device.add', {'id': 'jade', 'name': 'Jade', 'driver': 'person'});
    await ok('device.add', {'id': 'asha', 'name': 'Asha', 'driver': 'person'});
    await ok('device.add', {
      'id': 'phone',
      'driver': 'phone',
      'settings': {'person': 'jade'},
    });
    await ok('device.add', {
      'id': 'asha_phone',
      'driver': 'phone',
      'settings': {'person': 'asha'},
    });
    await ok('phone.geofence', {
      'zone': 'home',
      'event': 'entered',
      'phone': 'asha_phone',
    });
    await until(() async => (await stateOf('asha'))['home'] == true);
    expect((await stateOf('jade'))['home'], isFalse);
    expect((await stateOf('home'))['people'], ['asha']);

    await ok('phone.location', {
      'latitude': north(20),
      'longitude': homeLon,
      'phone': 'phone',
    });
    await until(() async => (await stateOf('jade'))['home'] == true);
    expect((await stateOf('home'))['people'], ['jade', 'asha']);

    await ok('phone.geofence', {
      'zone': 'home',
      'event': 'exited',
      'phone': 'asha_phone',
    });
    await until(() async => (await stateOf('asha'))['home'] == false);
    expect(await stateOf('home'), {
      'inside': true,
      'people': ['jade'],
    });
  });

  test(
    'a restart while inside is not an arrival, and leaving still is',
    () async {
      await homePlace();
      await ok('device.add', {'id': 'jade', 'driver': 'person'});
      await ok('phone.geofence', {'zone': 'home', 'event': 'entered'});
      await until(() async => (await stateOf('jade'))['home'] == true);

      await close();
      await open();
      expect((await stateOf('jade'))['home'], isTrue);
      await ok('phone.location', {'latitude': north(10), 'longitude': homeLon});
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(
        [
          for (final e in events)
            if (e['event'] == 'zone.changed') e,
        ],
        isEmpty,
        reason: 'the restart is not an arrival',
      );
      await ok('phone.geofence', {'zone': 'home', 'event': 'exited'});
      await until(() async => (await stateOf('jade'))['home'] == false);
    },
  );

  test('readings are checked', () async {
    await homePlace();
    await ok('zone.save', {
      'zone': {
        'id': 'office',
        'wifi': {
          'ssids': ['Work'],
        },
      },
    });
    expect(
      (await fails('phone.geofence', {
        'zone': 'nowhere',
        'event': 'entered',
      }))['type'],
      'not_found',
    );
    expect(
      (await fails('phone.geofence', {
        'zone': 'office',
        'event': 'entered',
      }))['type'],
      'invalid',
    );
    expect(
      (await fails('phone.geofence', {
        'zone': 'home',
        'event': 'arrived',
      }))['type'],
      'invalid',
    );
    expect(
      (await fails('phone.location', {'latitude': 95, 'longitude': 0}))['type'],
      'invalid',
    );
    expect(
      (await fails('phone.location', {
        'latitude': 1,
        'longitude': 1,
        'accuracyM': -3,
      }))['type'],
      'invalid',
    );
  });

  group('agents', () {
    Future<Map<String, Object?>> agent(
      String command, [
      Map<String, Object?> args = const {},
    ]) => engine.handle('agent.call', {'command': command, 'args': args});

    test(
      'cannot send the readings, and see a place\'s centre only at setup',
      () async {
        await homePlace();
        for (final c in ['phone.geofence', 'phone.location']) {
          final r = await agent(c, {'zone': 'home', 'event': 'entered'});
          expect((r['error'] as Map)['type'], 'needs_user', reason: c);
          expect(agentUserOnly, contains(c));
        }
        final zones = await agent('zone.list');
        final geo = (zones['zones'] as List).single['geo'] as Map;
        expect(geo, {'radiusM': 150.0});
        final things = await agent('device.list');
        final place = (things['devices'] as List).cast<Map>().firstWhere(
          (d) => d['id'] == 'home',
        );
        expect((place['settings'] as Map)['geo'], {'radiusM': 150});
        final described = await agent('agent.describe');
        expect('$described', isNot(contains('$homeLat')));

        await ok('agent.access.set', {'access': 'setup'});
        final full = await agent('zone.list');
        expect(
          ((full['zones'] as List).single['geo'] as Map)['latitude'],
          homeLat,
        );
      },
    );
  });
}
