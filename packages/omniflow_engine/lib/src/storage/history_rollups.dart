import 'dart:convert';

import 'package:drift/drift.dart';

import 'database.dart';

/// How long each size of history bucket is kept. The raw changes stay
/// capped by count ([DriftHistoryStore.cap]); the buckets by age.
abstract final class HistoryRetention {
  /// Hourly buckets: five weeks, enough for a week's chart by the hour and
  /// the day before it.
  static const hours = Duration(days: 35);

  /// Daily buckets: five years.
  static const days = Duration(days: 1830);
}

/// The two bucket sizes kept.
enum RollupSpan {
  hour,
  day;

  static RollupSpan? parse(Object? name) =>
      values.where((s) => s.name == name).firstOrNull;
}

/// The start of the [span] bucket [at] falls in: the hour in UTC, or the
/// local midnight of its local day.
DateTime rollupStart(DateTime at, RollupSpan span) {
  switch (span) {
    case RollupSpan.hour:
      final u = at.toUtc();
      return DateTime.utc(u.year, u.month, u.day, u.hour);
    case RollupSpan.day:
      final l = at.toLocal();
      return DateTime(l.year, l.month, l.day);
  }
}

/// A value as a number for a bucket's lowest, highest and mean: a finite
/// number as it is, true as 1 and false as 0, anything else none.
double? rollupNumber(Object? value) => switch (value) {
  final num n when n.isFinite => n.toDouble(),
  true => 1,
  false => 0,
  _ => null,
};

/// One bucket of a device key's history.
class Rollup {
  const Rollup({
    required this.start,
    required this.samples,
    required this.numbers,
    required this.min,
    required this.max,
    required this.sum,
    required this.last,
    required this.lastAt,
  });

  final DateTime start;
  final int samples;
  final int numbers;
  final double? min;
  final double? max;
  final double? sum;
  final Object? last;
  final DateTime lastAt;

  double? get mean => numbers == 0 || sum == null ? null : sum! / numbers;

  /// This bucket as one starting at [at].
  Rollup startingAt(DateTime at) => Rollup(
    start: at,
    samples: samples,
    numbers: numbers,
    min: min,
    max: max,
    sum: sum,
    last: last,
    lastAt: lastAt,
  );

  /// [a] and [b] as one bucket starting at [start], for a week or a month
  /// made of days.
  static Rollup merge(Rollup a, Rollup b, DateTime start) {
    final newer = b.lastAt.isBefore(a.lastAt) ? a : b;
    double? pick(double? x, double? y, double Function(double, double) f) =>
        x == null ? y : (y == null ? x : f(x, y));
    return Rollup(
      start: start,
      samples: a.samples + b.samples,
      numbers: a.numbers + b.numbers,
      min: pick(a.min, b.min, (x, y) => x < y ? x : y),
      max: pick(a.max, b.max, (x, y) => x > y ? x : y),
      sum: pick(a.sum, b.sum, (x, y) => x + y),
      last: newer.last,
      lastAt: newer.lastAt,
    );
  }

  Map<String, Object?> toJson() => {
    'start': start.toUtc().toIso8601String(),
    'samples': samples,
    'min': ?min,
    'max': ?max,
    'mean': ?_round(mean),
    'last': last,
    'lastAt': lastAt.toUtc().toIso8601String(),
  };

  static double? _round(double? v) =>
      v == null ? null : double.parse(v.toStringAsFixed(4));
}

/// The bucketed history beside the raw changes.
class DriftRollupStore {
  DriftRollupStore(this._db);

  final OmniDatabase _db;

  static int _seconds(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

  /// Counts [entries] of [deviceId] into their hour and day buckets.
  Future<void> addAll(String deviceId, List<HistoryEntry> entries) async {
    if (entries.isEmpty) return;
    await _db.transaction(() => _addEach(deviceId, entries));
  }

  Future<void> _addEach(String deviceId, List<HistoryEntry> entries) async {
    for (final e in entries) {
      for (final span in RollupSpan.values) {
        await _add(deviceId, e, span);
      }
    }
  }

  Future<void> _add(String deviceId, HistoryEntry e, RollupSpan span) {
    final n = rollupNumber(e.value);
    return _db.customStatement(
      'INSERT INTO history_rollups (device_id, key, span, start, samples, '
      'numbers, min_value, max_value, sum_value, last_json, last_at) '
      'VALUES (?, ?, ?, ?, 1, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT (device_id, key, span, start) DO UPDATE SET '
      'samples = samples + 1, '
      'numbers = numbers + excluded.numbers, '
      'min_value = CASE WHEN excluded.min_value IS NULL THEN min_value '
      'WHEN min_value IS NULL THEN excluded.min_value '
      'ELSE MIN(min_value, excluded.min_value) END, '
      'max_value = CASE WHEN excluded.max_value IS NULL THEN max_value '
      'WHEN max_value IS NULL THEN excluded.max_value '
      'ELSE MAX(max_value, excluded.max_value) END, '
      'sum_value = CASE WHEN excluded.sum_value IS NULL THEN sum_value '
      'ELSE COALESCE(sum_value, 0) + excluded.sum_value END, '
      'last_json = CASE WHEN excluded.last_at >= last_at '
      'THEN excluded.last_json ELSE last_json END, '
      'last_at = MAX(last_at, excluded.last_at)',
      [
        deviceId,
        e.key,
        span.name,
        _seconds(rollupStart(e.at, span)),
        n == null ? 0 : 1,
        n,
        n,
        n,
        jsonEncode(e.value),
        _seconds(e.at),
      ],
    );
  }

  /// Fills the buckets from every raw change kept, for a database from
  /// before buckets. Safe only on an empty bucket table.
  Future<void> backfill() async {
    const page = 2000;
    var after = 0;
    while (true) {
      final rows = await _db
          .customSelect(
            'SELECT id, device_id, key, value_json, at, changed_by '
            'FROM device_history WHERE id > ? ORDER BY id LIMIT ?',
            variables: [Variable.withInt(after), Variable.withInt(page)],
          )
          .get();
      if (rows.isEmpty) return;
      final byDevice = <String, List<HistoryEntry>>{};
      for (final r in rows) {
        after = r.read<int>('id');
        Object? value;
        try {
          value = jsonDecode(r.read<String>('value_json'));
        } on FormatException {
          continue;
        }
        (byDevice[r.read<String>('device_id')] ??= []).add(
          HistoryEntry(
            DateTime.fromMillisecondsSinceEpoch(
              r.read<int>('at') * 1000,
              isUtc: true,
            ),
            r.read<String>('key'),
            value,
          ),
        );
      }
      // The migration already runs in a transaction.
      for (final e in byDevice.entries) {
        await _addEach(e.key, e.value);
      }
      if (rows.length < page) return;
    }
  }

  /// Drops the buckets older than [HistoryRetention], counted from [now].
  Future<void> prune(DateTime now) => _db.customStatement(
    'DELETE FROM history_rollups WHERE (span = ? AND start < ?) '
    'OR (span = ? AND start < ?)',
    [
      RollupSpan.hour.name,
      _seconds(now.subtract(HistoryRetention.hours)),
      RollupSpan.day.name,
      _seconds(now.subtract(HistoryRetention.days)),
    ],
  );

  /// The [span] buckets of [deviceId]'s [key] that start in
  /// `[from, to)`, oldest first.
  Future<List<Rollup>> read(
    String deviceId,
    String key,
    RollupSpan span, {
    required DateTime from,
    required DateTime to,
  }) async {
    final q = _db.select(_db.historyRollups)
      ..where(
        (r) =>
            r.deviceId.equals(deviceId) &
            r.key.equals(key) &
            r.span.equals(span.name) &
            r.start.isBiggerOrEqualValue(rollupStart(from, span)) &
            r.start.isSmallerThanValue(to),
      )
      ..orderBy([(r) => OrderingTerm(expression: r.start)]);
    return [
      for (final r in await q.get())
        Rollup(
          start: r.start,
          samples: r.samples,
          numbers: r.numbers,
          min: r.minValue,
          max: r.maxValue,
          sum: r.sumValue,
          last: _decode(r.lastJson),
          lastAt: r.lastAt,
        ),
    ];
  }

  /// The keys [deviceId] has buckets for.
  Future<List<String>> keys(String deviceId) async => [
    for (final r
        in await _db
            .customSelect(
              'SELECT DISTINCT key FROM history_rollups WHERE device_id = ? '
              'ORDER BY key',
              variables: [Variable.withString(deviceId)],
            )
            .get())
      r.read<String>('key'),
  ];

  /// The newest bucket of [deviceId]'s [key] of any size, for the latest
  /// value once the raw changes are gone.
  Future<Rollup?> newest(String deviceId, String key) async {
    final q = _db.select(_db.historyRollups)
      ..where((r) => r.deviceId.equals(deviceId) & r.key.equals(key))
      ..orderBy([
        (r) => OrderingTerm(expression: r.lastAt, mode: OrderingMode.desc),
      ])
      ..limit(1);
    final r = await q.getSingleOrNull();
    return r == null
        ? null
        : Rollup(
            start: r.start,
            samples: r.samples,
            numbers: r.numbers,
            min: r.minValue,
            max: r.maxValue,
            sum: r.sumValue,
            last: _decode(r.lastJson),
            lastAt: r.lastAt,
          );
  }

  Future<void> removeDevice(String deviceId) => (_db.delete(
    _db.historyRollups,
  )..where((r) => r.deviceId.equals(deviceId))).go();

  static Object? _decode(String json) {
    try {
      return jsonDecode(json);
    } on FormatException {
      return null;
    }
  }
}
