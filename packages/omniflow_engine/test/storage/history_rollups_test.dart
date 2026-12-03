import 'dart:io';

import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;
  late File file;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('omni_rollups');
    file = File('${dir.path}/omniflow.sqlite');
  });

  tearDown(() => dir.delete(recursive: true));

  int seconds(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

  test('a version 7 database gains the buckets, filled from the raw '
      'changes it kept', () async {
    // A version 7 file: today's schema without the bucket table, at
    // user_version 7, as a phone on the last release has it.
    final created = OmniDatabase.file(file);
    await created.customSelect('SELECT 1').get();
    await created.close();
    final v7 = sqlite3.open(file.path);
    v7.execute('DROP INDEX history_rollups_span_start');
    v7.execute('DROP TABLE history_rollups');
    v7.execute('PRAGMA user_version = 7');
    final at = DateTime.utc(2026, 11, 20, 9, 5);
    for (final (minutes, value) in [(0, 20.5), (20, 22.5), (70, 21.0)]) {
      v7.execute(
        'INSERT INTO device_history (device_id, key, value_json, at) '
        'VALUES (?, ?, ?, ?)',
        [
          'hall',
          'temperature',
          '$value',
          seconds(at.add(Duration(minutes: minutes))),
        ],
      );
    }
    v7.execute(
      'INSERT INTO device_history (device_id, key, value_json, at) '
      'VALUES (?, ?, ?, ?)',
      ['lamp', 'power', 'true', seconds(at)],
    );
    v7.close();

    final db = OmniDatabase.file(file);
    addTearDown(db.close);
    final version = await db.customSelect('PRAGMA user_version').getSingle();
    expect(version.read<int>('user_version'), 8);
    final store = DriftRollupStore(db);
    final hours = await store.read(
      'hall',
      'temperature',
      RollupSpan.hour,
      from: at.subtract(const Duration(hours: 1)),
      to: at.add(const Duration(hours: 3)),
    );
    expect([for (final h in hours) h.samples], [2, 1]);
    expect(hours.first.min, 20.5);
    expect(hours.first.max, 22.5);
    expect(hours.first.mean, 21.5);
    expect(hours.first.last, 22.5);
    expect(hours.last.last, 21.0);
    final days = await store.read(
      'hall',
      'temperature',
      RollupSpan.day,
      from: at.subtract(const Duration(days: 1)),
      to: at.add(const Duration(days: 1)),
    );
    expect(days.single.samples, 3);
    final lamp = await store.read(
      'lamp',
      'power',
      RollupSpan.hour,
      from: at.subtract(const Duration(hours: 1)),
      to: at.add(const Duration(hours: 1)),
    );
    expect((lamp.single.mean, lamp.single.last), (1.0, true));
  });

  test('the buckets keep what the raw cap drops', () async {
    final db = OmniDatabase.file(file);
    addTearDown(db.close);
    final raw = DriftHistoryStore(db, cap: 3);
    final at = DateTime.utc(2026, 11, 20, 10);
    for (var i = 0; i < 10; i++) {
      await raw.add('plug', [
        HistoryEntry(at.add(Duration(minutes: i * 3)), 'watts', i * 10),
        HistoryEntry(at.add(Duration(minutes: i * 3)), 'mode', 'eco$i'),
      ]);
    }
    expect(await raw.recent('plug', key: 'watts'), hasLength(lessThan(10)));
    final hour = (await DriftRollupStore(db).read(
      'plug',
      'watts',
      RollupSpan.hour,
      from: at,
      to: at.add(const Duration(hours: 1)),
    )).single;
    expect(hour.samples, 10);
    expect((hour.min, hour.max, hour.mean, hour.last), (0.0, 90.0, 45.0, 90));
    final mode = (await DriftRollupStore(db).read(
      'plug',
      'mode',
      RollupSpan.hour,
      from: at,
      to: at.add(const Duration(hours: 1)),
    )).single;
    expect(
      (mode.samples, mode.min, mode.mean, mode.last),
      (10, null, null, 'eco9'),
    );
    expect(await DriftRollupStore(db).keys('plug'), ['mode', 'watts']);

    await raw.removeDevice('plug');
    expect(await DriftRollupStore(db).keys('plug'), isEmpty);
  });

  test('old buckets go by their retention: hours after five weeks, days '
      'after five years', () async {
    final db = OmniDatabase.file(file);
    addTearDown(db.close);
    final store = DriftRollupStore(db);
    final now = DateTime.utc(2026, 12, 1, 12);
    for (final ago in [
      const Duration(days: 1),
      const Duration(days: 40),
      const Duration(days: 2000),
    ]) {
      await store.addAll('hall', [
        HistoryEntry(now.subtract(ago), 'temperature', 20),
      ]);
    }
    await store.prune(now);
    Future<int> count(RollupSpan span) async => (await store.read(
      'hall',
      'temperature',
      span,
      from: now.subtract(const Duration(days: 3000)),
      to: now,
    )).length;
    expect(await count(RollupSpan.hour), 1);
    expect(await count(RollupSpan.day), 2);
  });

  test('a bucket starts on the hour in UTC and at local midnight', () {
    final at = DateTime.utc(2026, 3, 1, 13, 47, 12);
    expect(rollupStart(at, RollupSpan.hour), DateTime.utc(2026, 3, 1, 13));
    final local = at.toLocal();
    expect(
      rollupStart(at, RollupSpan.day),
      DateTime(local.year, local.month, local.day),
    );
    expect(rollupNumber(true), 1);
    expect(rollupNumber('on'), isNull);
    expect(rollupNumber(double.nan), isNull);
  });
}
