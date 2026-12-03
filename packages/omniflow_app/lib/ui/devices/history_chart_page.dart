import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../api/engine_calls.dart' show DeviceView, Json;
import '../../api/history_calls.dart';
import '../../state/clock.dart' show hour12Provider;
import '../../state/providers.dart';
import '../design/design.dart';
import 'device_text.dart' show formatValue, kelvinOf, rangeOf, when;

/// How far back a history chart reaches, and how its points are bucketed.
enum ChartRange {
  day('Day', Duration(days: 1), 'hour'),
  week('Week', Duration(days: 7), 'hour'),
  month('Month', Duration(days: 30), 'day'),
  year('Year', Duration(days: 365), 'week');

  const ChartRange(this.label, this.span, this.bucket);

  final String label;
  final Duration span;
  final String bucket;
}

/// The capabilities of [d] worth a chart: ones that report a state, by a
/// switch, a level, a white warmth or a reading. People, places and tags
/// keep theirs in the logbook.
List<Json> chartableCapabilities(DeviceView d) {
  if (const {'person', 'place', 'nfc_tag'}.contains(d.driver)) return const [];
  return [
    for (final c in d.capabilities)
      if (c['stateKey'] is String &&
          const {'toggle', 'level', 'color_temp', 'sensor'}.contains(c['type']))
        c,
  ];
}

/// [value] of [cap] in plain words: "On", "60%", "2700 K", "21.5".
String chartValueWords(Object? value, Json? cap) {
  final unit = cap == null ? '' : rangeOf(cap).unit;
  return switch ((cap?['type'], value)) {
    (_, null) => 'Nothing yet',
    ('toggle', true) => 'On',
    ('toggle', false) => 'Off',
    ('color_temp', final num n) => formatValue(
      (kelvinOf(n, unit) ?? n).round(),
      'K',
    ),
    (_, final num n) => formatValue(n, unit),
    (_, final bool b) => b ? 'On' : 'Off',
    (_, final String s) => s.trim().isEmpty ? 'Nothing yet' : s.trim(),
    _ => '$value',
  };
}

/// The one row inside a device's Activity that opens its charts: straight
/// to the chart for a device with one reading, else to the list of them.
class HistoryChartRows extends StatelessWidget {
  const HistoryChartRows({super.key, required this.device});

  final DeviceView device;

  @override
  Widget build(BuildContext context) {
    final caps = chartableCapabilities(device);
    if (caps.isEmpty) return const SizedBox.shrink();
    return OmniListRow(
      key: ValueKey('chart-row-${device.id}'),
      icon: OmniIcons.history,
      title: 'Over time',
      subtitle: [for (final c in caps) _labelOf(c)].join(', '),
      chevron: true,
      divider: false,
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => caps.length == 1
              ? HistoryChartPage(
                  deviceId: device.id,
                  stateKey: '${caps.single['stateKey']}',
                )
              : HistoryChartsPage(device: device),
        ),
      ),
    );
  }
}

/// A device's readings, each opening its chart.
class HistoryChartsPage extends StatelessWidget {
  const HistoryChartsPage({super.key, required this.device});

  final DeviceView device;

  @override
  Widget build(BuildContext context) {
    final caps = chartableCapabilities(device);
    return ListPage(
      key: const ValueKey('history-charts-page'),
      title: 'Over time',
      children: (context) => [
        for (final (i, c) in caps.indexed)
          OmniListRow(
            key: ValueKey('chart-key-${c['stateKey']}'),
            icon: OmniIcons.history,
            title: _labelOf(c),
            subtitle: 'The day, week, month or year',
            chevron: true,
            divider: i < caps.length - 1,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => HistoryChartPage(
                  deviceId: device.id,
                  stateKey: '${c['stateKey']}',
                ),
              ),
            ),
          ),
      ],
    );
  }
}

String _labelOf(Json? cap) => switch (cap?['label']) {
  final String l when l.trim().isNotEmpty => l.trim(),
  _ => switch (cap?['type']) {
    'toggle' => 'On and off',
    _ => 'Reading',
  },
};

/// One device key's history as a chart, with a Day, Week, Month and Year
/// switch, the newest value in words, and the lowest and highest.
class HistoryChartPage extends ConsumerStatefulWidget {
  const HistoryChartPage({
    super.key,
    required this.deviceId,
    required this.stateKey,
  });

  final String deviceId;
  final String stateKey;

  @override
  ConsumerState<HistoryChartPage> createState() => _HistoryChartPageState();
}

class _HistoryChartPageState extends ConsumerState<HistoryChartPage> {
  var _range = ChartRange.day;
  SeriesView? _series;
  var _loading = true;
  var _failed = false;
  var _asked = 0;

  @override
  void initState() {
    super.initState();
    _read();
  }

  Future<void> _read() async {
    final ask = ++_asked;
    setState(() {
      _loading = true;
      _failed = false;
    });
    final to = DateTime.now();
    final r = await callEngine(
      ref,
      HistoryCalls.historySeries,
      HistoryCalls.seriesArgs(
        widget.deviceId,
        widget.stateKey,
        from: to.subtract(_range.span),
        to: to,
        bucket: _range.bucket,
      ),
    );
    if (!mounted || ask != _asked) return;
    setState(() {
      _loading = false;
      _failed = r['ok'] != true;
      _series = _failed ? null : SeriesView.of(r);
    });
  }

  @override
  Widget build(BuildContext context) {
    final devices = ref.watch(devicesProvider).value;
    final row = devices?.where((d) => d['id'] == widget.deviceId).firstOrNull;
    final device = row == null ? null : DeviceView(row);
    final cap = device?.capabilities
        .where((c) => c['stateKey'] == widget.stateKey)
        .firstOrNull;
    final series = _series;
    final label = _labelOf(cap);
    final hour12 = ref.watch(hour12Provider);
    final latest = series?.latest ?? device?.state[widget.stateKey];
    return DetailPage(
      key: const ValueKey('history-chart-page'),
      title: label,
      state: _failed && series == null
          ? OmniLoad.error('The history did not load.', _read)
          : const OmniLoad.data(),
      hero: OmniHeroCard(
        key: const ValueKey('chart-latest'),
        title: chartValueWords(latest, cap),
        subtitle: [
          ?device?.name,
          if (series?.latestAt case final at?) when(at, hour12: hour12),
        ].join(' · '),
      ),
      tabs: OmniSegmented<ChartRange>(
        key: const ValueKey('chart-range'),
        segments: [
          for (final r in ChartRange.values)
            OmniSegment(r, r.label, key: ValueKey('chart-range-${r.name}')),
        ],
        selected: _range,
        onChanged: (r) {
          if (r == _range) return;
          _range = r;
          _read();
        },
      ),
      children: (context) => [
        if (_loading && series == null)
          const OmniListSkeleton(rows: 3, label: 'Loading the history')
        else if (series == null || !series.drawable)
          OmniEmptyState(
            key: const ValueKey('chart-empty'),
            icon: OmniIcons.history,
            title: 'No history for this ${_range.label.toLowerCase()} yet',
            message:
                'Changes show here as they happen, and are kept for '
                'five years.',
            compact: true,
          )
        else ...[
          HistoryChart(
            key: const ValueKey('chart'),
            series: series,
            range: _range,
            words: (v) =>
                chartValueWords(cap?['type'] == 'toggle' ? v >= 0.5 : v, cap),
          ),
          const SizedBox(height: OmniSpace.md),
          ..._summary(context, series, cap),
        ],
      ],
    );
  }

  List<Widget> _summary(BuildContext context, SeriesView s, Json? cap) {
    final mins = [for (final p in s.points) ?p.min];
    final maxes = [for (final p in s.points) ?p.max];
    final changes = s.points.fold<int>(0, (n, p) => n + p.samples);
    final toggle = cap?['type'] == 'toggle';
    final on = toggle
        ? s.points
                  .where((p) => p.value != null)
                  .fold<double>(0, (sum, p) => sum + p.value! * p.samples) /
              math.max(1, changes)
        : null;
    return [
      if (!toggle && mins.isNotEmpty)
        OmniListRow(
          key: const ValueKey('chart-lowest'),
          title: 'Lowest',
          value: chartValueWords(mins.reduce(math.min), cap),
        ),
      if (!toggle && maxes.isNotEmpty)
        OmniListRow(
          key: const ValueKey('chart-highest'),
          title: 'Highest',
          value: chartValueWords(maxes.reduce(math.max), cap),
        ),
      if (on != null)
        OmniListRow(
          key: const ValueKey('chart-on-share'),
          title: 'Turned on',
          value: '${(on * 100).round()}% of changes',
        ),
      OmniListRow(
        key: const ValueKey('chart-changes'),
        title: 'Changes',
        value: '$changes',
        divider: false,
      ),
    ];
  }
}

/// A line through each bucket's value over the range, with the band from
/// its lowest to its highest behind it, and the lowest and highest values
/// on the left.
class HistoryChart extends StatelessWidget {
  const HistoryChart({
    super.key,
    required this.series,
    required this.range,
    required this.words,
    this.now,
  });

  final SeriesView series;
  final ChartRange range;
  final String Function(double value) words;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final palette = OmniPalette.of(context);
    final to = now ?? DateTime.now();
    final from = to.subtract(range.span);
    final values = [
      for (final p in series.points) ...[?p.min, ?p.max, ?p.value],
    ];
    final low = values.reduce(math.min);
    final high = values.reduce(math.max);
    final first = series.points.first.value;
    final last = series.points.lastWhere((p) => p.value != null).value!;
    final text = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: palette.muted);
    return Semantics(
      label:
          'Chart of the last ${range.label.toLowerCase()}. From ${words(low)} '
          'to ${words(high)}, now ${words(last)}'
          '${first == null ? '' : ', it started at ${words(first)}'}.',
      excludeSemantics: true,
      child: OmniCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(words(high), style: text),
            SizedBox(
              height: 180,
              child: CustomPaint(
                painter: HistoryChartPainter(
                  points: series.points,
                  from: from,
                  to: to,
                  low: low,
                  high: high,
                  line: palette.accent,
                  band: palette.accentSoft,
                  grid: palette.line,
                ),
                size: Size.infinite,
              ),
            ),
            Text(words(low), style: text),
          ],
        ),
      ),
    );
  }
}

/// Draws [points] across [from] to [to], scaled from [low] to [high].
class HistoryChartPainter extends CustomPainter {
  HistoryChartPainter({
    required this.points,
    required this.from,
    required this.to,
    required this.low,
    required this.high,
    required this.line,
    required this.band,
    required this.grid,
  });

  final List<SeriesPoint> points;
  final DateTime from;
  final DateTime to;
  final double low;
  final double high;
  final Color line;
  final Color band;
  final Color grid;

  @override
  void paint(Canvas canvas, Size size) {
    final span = to.difference(from).inMilliseconds.toDouble();
    final spread = high - low == 0 ? 1.0 : high - low;
    double x(DateTime at) =>
        (at.difference(from).inMilliseconds / span).clamp(0.0, 1.0) *
        size.width;
    double y(double v) => size.height - (v - low) / spread * size.height;

    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (final f in [0.0, 0.5, 1.0]) {
      canvas.drawLine(
        Offset(0, size.height * f),
        Offset(size.width, size.height * f),
        gridPaint,
      );
    }
    final bandPaint = Paint()..color = band.withValues(alpha: 0.6);
    final step = points.length < 2
        ? 4.0
        : math.max(2.0, size.width / points.length * 0.6);
    for (final p in points) {
      if (p.min == null || p.max == null || p.max == p.min) continue;
      final cx = x(p.at);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(cx - step / 2, y(p.max!), cx + step / 2, y(p.min!)),
          const Radius.circular(2),
        ),
        bandPaint,
      );
    }
    final path = Path();
    var started = false;
    for (final p in points) {
      final v = p.value;
      if (v == null) continue;
      final o = Offset(x(p.at), y(v));
      if (started) {
        path.lineTo(o.dx, o.dy);
      } else {
        path.moveTo(o.dx, o.dy);
        started = true;
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = line
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeJoin = StrokeJoin.round,
    );
    final dot = Paint()..color = line;
    for (final p in points) {
      if (p.value case final v?) {
        canvas.drawCircle(Offset(x(p.at), y(v)), 3, dot);
      }
    }
  }

  @override
  bool shouldRepaint(HistoryChartPainter old) =>
      old.points != points ||
      old.from != from ||
      old.to != to ||
      old.line != line;
}
