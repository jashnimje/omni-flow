@Timeout(Duration(seconds: 60))
library;

import 'dart:convert';
import 'dart:io';

import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:test/test.dart';

import '../devices/fake_mdns.dart';

/// A light on the virtual transport: commands are taken as sent.
const _light = {
  'schemaVersion': 1,
  'id': 'test_lamp',
  'name': 'Test lamp',
  'category': 'lighting',
  'transport': {'type': 'virtual'},
  'capabilities': [
    {
      'id': 'power',
      'type': 'toggle',
      'label': 'Power',
      'command': {'set': 'power', 'value': '{{value}}'},
      'stateJsonPath': r'$.power',
    },
    {
      'id': 'brightness',
      'type': 'level',
      'label': 'Brightness',
      'params': {
        'value': {
          'type': 'number',
          'integer': true,
          'min': 1,
          'max': 100,
          'unit': '%',
        },
      },
      'command': {'set': 'brightness', 'value': '{{value}}'},
      'stateJsonPath': r'$.brightness',
    },
  ],
};

void main() {
  late Directory home;
  late OmniEngine engine;

  Future<OmniEngine> open() => OmniEngine.open(
    home: home,
    secrets: InMemorySecretStore(),
    mdns: MdnsDiscovery(client: () => FakeMdns(const [])),
  );

  Future<Map<String, Object?>> ok(String c, [Map<String, Object?>? a]) async {
    final r = await engine.handle(c, a ?? const {});
    expect(r['ok'], isTrue, reason: '$c: $r');
    return r;
  }

  Future<Map<String, Object?>> error(String c, Map<String, Object?> a) async {
    final r = await engine.handle(c, a);
    expect(r['ok'], isFalse, reason: '$c: $r');
    return Map<String, Object?>.from(r['error'] as Map);
  }

  setUp(() async {
    home = await Directory.systemTemp.createTemp('omni_logbook');
    engine = await open();
    await ok('driver.register', {'manifest': _light});
    await ok('device.add', {
      'id': 'desk',
      'name': 'Desk',
      'driver': 'test_lamp',
    });
  });

  tearDown(() async {
    await engine.close();
    await home.delete(recursive: true);
  });

  /// Writes [entries] of [device] straight into the engine's database,
  /// as if recorded at their own times, with the engine closed.
  Future<void> seed(String device, List<HistoryEntry> entries) async {
    await engine.close();
    final db = OmniDatabase.file(File('${home.path}/omniflow.sqlite'));
    await DriftHistoryStore(db).add(device, entries);
    await db.close();
    engine = await open();
  }

  group('device.history.series', () {
    test('reads by the hour, day, week and month, and raw', () async {
      final now = DateTime.now().toUtc();
      final base = DateTime.utc(now.year, now.month, now.day - 20, 10);
      await seed('desk', [
        for (var day = 0; day < 20; day++)
          for (var i = 0; i < 3; i++)
            HistoryEntry(
              base.add(Duration(days: day, minutes: i * 10)),
              'brightness',
              10 + i * 10,
            ),
      ]);
      final hours = await ok('device.history.series', {
        'id': 'desk',
        'key': 'brightness',
        'from': base.toIso8601String(),
        'to': base.add(const Duration(days: 2)).toIso8601String(),
      });
      expect(hours['bucket'], 'hour');
      expect(hours['label'], 'Brightness');
      expect(hours['unit'], '%');
      expect(hours['numeric'], isTrue);
      final points = (hours['points'] as List).cast<Map>();
      expect(points, hasLength(2));
      expect(points.first, containsPair('samples', 3));
      expect(points.first, containsPair('min', 10.0));
      expect(points.first, containsPair('max', 30.0));
      expect(points.first, containsPair('mean', 20.0));
      expect(points.first, containsPair('last', 30));

      final days = await ok('device.history.series', {
        'id': 'desk',
        'key': 'brightness',
        'from': base.subtract(const Duration(days: 1)).toIso8601String(),
        'bucket': 'day',
      });
      expect(days['points'], hasLength(20));

      final weeks = await ok('device.history.series', {
        'id': 'desk',
        'key': 'brightness',
        'from': base.subtract(const Duration(days: 1)).toIso8601String(),
        'bucket': 'week',
      });
      final weekPoints = (weeks['points'] as List).cast<Map>();
      expect(weekPoints.fold<int>(0, (s, p) => s + (p['samples'] as int)), 60);
      for (final p in weekPoints) {
        expect(DateTime.parse(p['start'] as String).toLocal().weekday, 1);
      }

      final months = await ok('device.history.series', {
        'id': 'desk',
        'key': 'brightness',
        'from': base.subtract(const Duration(days: 40)).toIso8601String(),
      });
      expect(months['bucket'], 'day');

      final raw = await ok('device.history.series', {
        'id': 'desk',
        'key': 'brightness',
        'from': base.toIso8601String(),
        'to': base.add(const Duration(hours: 1)).toIso8601String(),
        'bucket': 'raw',
      });
      expect(
        [for (final p in raw['points'] as List) (p as Map)['value']],
        [10, 20, 30],
      );
      expect((raw['latest'] as Map)['value'], 30);
    });

    test('refuses a bad range and an unknown bucket', () async {
      final now = DateTime.now().toUtc();
      expect(
        (await error('device.history.series', {
          'id': 'desk',
          'key': 'brightness',
          'from': now.toIso8601String(),
          'to': now.subtract(const Duration(hours: 1)).toIso8601String(),
        }))['type'],
        'invalid',
      );
      expect(
        (await error('device.history.series', {
          'id': 'desk',
          'key': 'brightness',
          'bucket': 'minute',
        }))['type'],
        'invalid',
      );
      expect(
        (await error('device.history.series', {
          'id': 'ghost',
          'key': 'brightness',
        }))['type'],
        'not_found',
      );
    });

    test('a phone\'s network history needs setup for an agent', () {
      expect(
        agentRefusal('device.history.series', {
          'id': 'phone',
          'key': 'wifi_ssid',
        }, AgentAccess.read),
        contains('sets the home up'),
      );
      expect(
        agentRefusal('device.history.series', {
          'id': 'desk',
          'key': 'brightness',
        }, AgentAccess.read),
        isNull,
      );
      expect(agentRefusal('logbook.list', const {}, AgentAccess.read), isNull);
      expect(agentRefusal('energy.cost', const {}, AgentAccess.read), isNull);
    });
  });

  group('logbook.list', () {
    test('merges devices, automations, people and the house mode, newest '
        'first, in plain words, and filters them', () async {
      final at = DateTime.now().toUtc().subtract(const Duration(hours: 2));
      await seed('desk', [
        HistoryEntry(at, 'power', true, by: 'user'),
        HistoryEntry(at.add(const Duration(minutes: 1)), 'brightness', 60),
        HistoryEntry(at.add(const Duration(minutes: 2)), 'raw_thing', 1),
        HistoryEntry(at.add(const Duration(minutes: 3)), 'online', false),
      ]);
      await ok('device.add', {
        'id': 'asha',
        'name': 'Asha',
        'driver': 'person',
      });
      await ok('presence.set', {'home': true, 'person': 'asha'});
      await ok('home.mode.set', {'mode': 'night'});
      final saved = await ok('automation.save', {
        'form': 'rule',
        'trusted': true,
        'spec': {
          'name': 'Hello',
          'when': ['manual'],
          'then': [
            {
              'notify': {'title': 'Hi'},
            },
          ],
        },
      });
      await ok('automation.run', {'id': saved['id']});
      await pumpEventQueue();

      final all = await ok('logbook.list');
      final entries = (all['entries'] as List).cast<Map>();
      final lines = [
        for (final e in entries) '${e['kind']}: ${e['title']}, ${e['text']}',
      ];
      expect(
        lines,
        containsAll([
          'device: Desk, Turned on by you',
          'device: Desk, Brightness 60%',
          'device: Desk, Stopped answering',
          'person: Asha, Got home',
          'mode: House mode, Changed to Night by you',
          'automation: Hello, Ran',
        ]),
      );
      expect(lines.where((l) => l.contains('raw_thing')), isEmpty);
      final times = [
        for (final e in entries) DateTime.parse(e['at'] as String),
      ];
      for (var i = 1; i < times.length; i++) {
        expect(times[i].isAfter(times[i - 1]), isFalse);
      }
      expect(all['next'], isNull);

      final people = await ok('logbook.list', {
        'kinds': ['person'],
      });
      expect(
        [for (final e in people['entries'] as List) (e as Map)['text']],
        ['Got home'],
      );
      final desk = await ok('logbook.list', {'device': 'desk'});
      expect(
        (desk['entries'] as List).every((e) => (e as Map)['device'] == 'desk'),
        isTrue,
      );
      final runs = await ok('logbook.list', {'automation': saved['id']});
      expect(
        (runs['entries'] as List).single,
        containsPair('outcome', 'completed'),
      );
      final recent = await ok('logbook.list', {
        'kinds': ['device'],
        'since': at.add(const Duration(seconds: 30)).toIso8601String(),
      });
      expect(
        [for (final e in recent['entries'] as List) (e as Map)['text']],
        ['Stopped answering', 'Brightness 60%'],
      );
      expect(
        (await error('logbook.list', {
          'kinds': ['weather'],
        }))['type'],
        'invalid',
      );
      expect(
        (await error('logbook.list', {'person': 'desk'}))['type'],
        'not_found',
      );
    });

    test('pages on from next without a repeat or a gap, also inside one '
        'second', () async {
      final at = DateTime.utc(2026, 11, 20, 8);
      await seed('desk', [
        for (var i = 0; i < 7; i++)
          HistoryEntry(
            // Pairs in the same second.
            at.add(Duration(seconds: i ~/ 2)),
            'brightness',
            10 + i,
          ),
      ]);
      final seen = <Object?>[];
      Map<String, Object?> args = {'limit': 3, 'kinds': 'device'};
      for (var page = 0; page < 5; page++) {
        final r = await ok('logbook.list', args);
        seen.addAll([
          for (final e in r['entries'] as List) (e as Map)['value'],
        ]);
        final next = r['next'];
        if (next == null) break;
        args = {...args, ...Map<String, Object?>.from(next as Map)};
      }
      expect(seen, [16, 15, 14, 13, 12, 11, 10]);
    });
  });

  group('energy.cost', () {
    test('adds kWh and cost up by day, week and month', () async {
      await ok('device.add', {
        'id': 'heater',
        'name': 'Heater',
        'driver': 'shelly_plus_switch',
        'host': '127.0.0.1',
      });
      await ok('energy.price.set', {'perKwh': 10, 'currency': 'Rs'});
      await engine.close();
      final now = DateTime.now();
      String day(int ago) {
        final d = DateTime(now.year, now.month, now.day - ago);
        return '${d.year.toString().padLeft(4, '0')}-'
            '${d.month.toString().padLeft(2, '0')}-'
            '${d.day.toString().padLeft(2, '0')}';
      }

      final file = File('${home.path}/energy.json');
      final json = jsonDecode(await file.readAsString()) as Map;
      json['days'] = {
        'heater': {for (var ago = 0; ago < 100; ago++) day(ago): 1.5},
      };
      await file.writeAsString(jsonEncode(json));
      engine = await open();

      final days = await ok('energy.cost', {'period': 'day', 'count': 7});
      final dayPoints = (days['points'] as List).cast<Map>();
      expect(dayPoints, hasLength(7));
      expect(dayPoints.last['start'], day(0));
      expect(dayPoints.last['kwh'], 1.5);
      expect(dayPoints.last['cost'], 15.0);
      expect((days['total'] as Map)['kwh'], 10.5);
      expect((days['total'] as Map)['cost'], 105.0);
      expect(((days['devices'] as List).single as Map)['name'], 'Heater');
      expect(days['price'], {'perKwh': 10, 'currency': 'Rs'});

      final weeks = await ok('energy.cost', {'period': 'week', 'count': 4});
      final weekPoints = (weeks['points'] as List).cast<Map>();
      expect(weekPoints, hasLength(4));
      // Every full week before this one holds seven days.
      expect(weekPoints[1]['kwh'], 10.5);
      expect(DateTime.parse(weekPoints.last['start'] as String).weekday, 1);

      final months = await ok('energy.cost', {'period': 'month', 'count': 3});
      final monthPoints = (months['points'] as List).cast<Map>();
      expect(monthPoints, hasLength(3));
      expect(monthPoints.last['start'], endsWith('-01'));
      final daysThisMonth = now.day;
      expect(monthPoints.last['kwh'], closeTo(1.5 * daysThisMonth, 0.001));

      expect(
        (await error('energy.cost', {'period': 'year'}))['type'],
        'invalid',
      );
      expect(
        (await error('energy.cost', {'period': 'month', 'count': 40}))['type'],
        'invalid',
      );
    });

    test('leaves cost out while no price is set', () async {
      final r = await ok('energy.cost');
      expect(r['points'], hasLength(14));
      expect(
        (r['points'] as List).every((p) => !(p as Map).containsKey('cost')),
        isTrue,
      );
    });
  });
}
