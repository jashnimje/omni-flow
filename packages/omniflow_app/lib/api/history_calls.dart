import 'engine_calls.dart' show Json;

/// Every call the logbook, the history charts and the energy cost view
/// make, with their argument shapes and the fields read back. When the
/// engine's shape changes, the change is made here and nowhere else.
abstract final class HistoryCalls {
  static const logbookList = 'logbook.list';
  static const historySeries = 'device.history.series';
  static const energyCost = 'energy.cost';

  /// What a logbook entry can be about, as the engine names them.
  static const kinds = ['device', 'automation', 'person', 'mode', 'security'];

  static Json logbookArgs({
    List<String>? kinds,
    String? device,
    String? person,
    LogbookCursor? next,
    int limit = 50,
  }) => {
    if (kinds != null && kinds.isNotEmpty) 'kinds': kinds,
    'device': ?device,
    'person': ?person,
    if (next != null) ...{'before': next.before, 'skip': next.skip},
    'limit': limit,
  };

  static Json seriesArgs(
    String id,
    String key, {
    required DateTime from,
    required DateTime to,
    String bucket = 'auto',
  }) => {
    'id': id,
    'key': key,
    'from': from.toUtc().toIso8601String(),
    'to': to.toUtc().toIso8601String(),
    'bucket': bucket,
  };

  static Json energyCostArgs(String period, {int? count}) => {
    'period': period,
    'count': ?count,
  };
}

double? _double(Object? v) => v is num ? v.toDouble() : null;

/// Where the next logbook page starts.
class LogbookCursor {
  const LogbookCursor(this.before, this.skip);

  final String before;
  final int skip;

  static LogbookCursor? of(Object? json) =>
      json is Map && json['before'] is String
      ? LogbookCursor(
          json['before'] as String,
          (json['skip'] as num?)?.toInt() ?? 0,
        )
      : null;
}

/// One logbook line: what it is about, and what happened in plain words.
class LogbookEntry {
  const LogbookEntry({
    required this.at,
    required this.kind,
    required this.title,
    required this.text,
    this.device,
    this.person,
    this.automation,
    this.outcome,
  });

  factory LogbookEntry.fromJson(Json j) => LogbookEntry(
    at: DateTime.tryParse('${j['at']}')?.toLocal() ?? DateTime(1970),
    kind: '${j['kind']}',
    title: '${j['title'] ?? ''}',
    text: '${j['text'] ?? ''}',
    device: j['device'] as String?,
    person: j['person'] as String?,
    automation: j['automation'] as String?,
    outcome: j['outcome'] as String?,
  );

  final DateTime at;
  final String kind;
  final String title;
  final String text;
  final String? device;
  final String? person;
  final String? automation;
  final String? outcome;

  bool get failed => outcome == 'failed';
}

/// A `logbook.list` reply.
class LogbookRead {
  const LogbookRead(this.entries, this.next);

  factory LogbookRead.of(Json r) => LogbookRead([
    for (final e in (r['entries'] as List? ?? const []))
      if (e is Map) LogbookEntry.fromJson(Map<String, Object?>.from(e)),
  ], LogbookCursor.of(r['next']));

  final List<LogbookEntry> entries;
  final LogbookCursor? next;
}

/// One point of a history chart: a bucket's start, and its lowest, highest,
/// mean and newest value, or one raw change.
class SeriesPoint {
  const SeriesPoint({
    required this.at,
    this.min,
    this.max,
    this.mean,
    this.last,
    this.samples = 1,
  });

  factory SeriesPoint.fromJson(Json j) {
    final raw = j.containsKey('value');
    final value = raw ? j['value'] : j['last'];
    return SeriesPoint(
      at:
          DateTime.tryParse('${j['start'] ?? j['at']}')?.toLocal() ??
          DateTime(1970),
      min: raw ? _number(value) : _double(j['min']),
      max: raw ? _number(value) : _double(j['max']),
      mean: raw ? _number(value) : _double(j['mean']),
      last: value,
      samples: (j['samples'] as num?)?.toInt() ?? 1,
    );
  }

  /// A number as charted: true as 1 and false as 0, as the engine counts.
  static double? _number(Object? v) => switch (v) {
    final num n => n.toDouble(),
    true => 1,
    false => 0,
    _ => null,
  };

  final DateTime at;
  final double? min;
  final double? max;
  final double? mean;
  final Object? last;
  final int samples;

  /// What the line goes through: the mean, else the newest value.
  double? get value => mean ?? _number(last);
}

/// A `device.history.series` reply.
class SeriesView {
  const SeriesView({
    required this.key,
    required this.bucket,
    required this.points,
    this.label,
    this.unit,
    this.numeric = false,
    this.latest,
    this.latestAt,
  });

  factory SeriesView.of(Json r) {
    final latest = r['latest'] is Map ? r['latest'] as Map : null;
    return SeriesView(
      key: '${r['key']}',
      bucket: '${r['bucket']}',
      label: r['label'] as String?,
      unit: r['unit'] as String?,
      numeric: r['numeric'] == true,
      points: [
        for (final p in (r['points'] as List? ?? const []))
          if (p is Map) SeriesPoint.fromJson(Map<String, Object?>.from(p)),
      ],
      latest: latest?['value'],
      latestAt: DateTime.tryParse('${latest?['at']}')?.toLocal(),
    );
  }

  final String key;
  final String bucket;
  final String? label;
  final String? unit;
  final bool numeric;
  final List<SeriesPoint> points;
  final Object? latest;
  final DateTime? latestAt;

  /// Whether any point has a value to draw.
  bool get drawable => points.any((p) => p.value != null);
}

/// One period of the energy cost view.
class EnergyPeriod {
  const EnergyPeriod({required this.start, required this.kwh, this.cost});

  factory EnergyPeriod.fromJson(Json j) => EnergyPeriod(
    start: DateTime.tryParse('${j['start']}') ?? DateTime(1970),
    kwh: _double(j['kwh']) ?? 0,
    cost: _double(j['cost']),
  );

  final DateTime start;
  final double kwh;
  final double? cost;
}

/// An `energy.cost` reply.
class EnergyCostView {
  const EnergyCostView({
    required this.period,
    required this.points,
    required this.totalKwh,
    this.totalCost,
    this.currency = '',
    this.perKwh,
  });

  factory EnergyCostView.of(Json r) {
    final total = r['total'] is Map ? r['total'] as Map : const {};
    final price = r['price'] is Map ? r['price'] as Map : const {};
    return EnergyCostView(
      period: '${r['period']}',
      points: [
        for (final p in (r['points'] as List? ?? const []))
          if (p is Map) EnergyPeriod.fromJson(Map<String, Object?>.from(p)),
      ],
      totalKwh: _double(total['kwh']) ?? 0,
      totalCost: _double(total['cost']),
      currency: '${price['currency'] ?? ''}',
      perKwh: _double(price['perKwh']),
    );
  }

  final String period;
  final List<EnergyPeriod> points;
  final double totalKwh;
  final double? totalCost;
  final String currency;
  final double? perKwh;

  bool get hasUse => points.any((p) => p.kwh > 0);
}
