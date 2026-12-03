import 'dart:math';

import 'package:flutter/material.dart';

import '../../tools/terminal/terminal_text.dart';
import '../design/design.dart';

/// The colours of the plotter's lines, in series order: lighter tones on
/// the dark card, deeper ones on the light card, each 4:1 or more there.
List<Color> plotColoursOf(BuildContext context) =>
    OmniPalette.of(context).isDark ? _darkLines : _lightLines;

const _darkLines = [
  Color(0xFF64B5F6),
  Color(0xFFFFB74D),
  Color(0xFF81C784),
  Color(0xFFF48FB1),
  Color(0xFFB39DDB),
  Color(0xFF4DD0E1),
];

const _lightLines = [
  Color(0xFF1565C0),
  Color(0xFFC43E00),
  Color(0xFF2E7D32),
  Color(0xFFAD1457),
  Color(0xFF5E35B1),
  Color(0xFF00737D),
];

/// A live chart of the numbers a board prints, one line per series, with
/// its latest value in the legend.
class Plotter extends StatelessWidget {
  const Plotter({super.key, required this.data, this.height = 220});

  final PlotData data;
  final double height;

  @override
  Widget build(BuildContext context) {
    final palette = OmniPalette.of(context);
    final colours = plotColoursOf(context);
    if (data.isEmpty) {
      return const OmniEmptyState(
        key: ValueKey('plot-empty'),
        icon: OmniIcons.gauge,
        title: 'Nothing to plot yet',
        message:
            'The plotter draws lines like "temp: 21.5 humidity: 40" or '
            '"21.5, 40", one or several numbers a line.',
        compact: true,
      );
    }
    final names = data.series.keys.toList();
    final (lo, hi) = data.range;
    return Column(
      key: const ValueKey('plotter'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          label:
              'Chart of ${names.join(', ')}, from ${_num(lo)} to ${_num(hi)}',
          child: Container(
            height: height,
            decoration: OmniDepth.surface(
              color: palette.card,
              radius: BorderRadius.circular(OmniRadii.card),
            ),
            padding: const EdgeInsets.all(OmniSpace.md),
            child: CustomPaint(
              painter: _PlotPainter(
                data,
                colours: colours,
                line: palette.line,
                text: palette.muted,
                style: OmniText.labelMedium,
              ),
              size: Size.infinite,
            ),
          ),
        ),
        const SizedBox(height: OmniSpace.sm),
        Wrap(
          spacing: OmniSpace.md,
          runSpacing: OmniSpace.xs,
          children: [
            for (final (i, name) in names.indexed)
              Row(
                key: ValueKey('plot-legend-$name'),
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(
                      color: colours[i % colours.length],
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: OmniSpace.xs),
                  Text(
                    '$name ${_num(data.series[name]!.last)}',
                    style: OmniText.label,
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }
}

String _num(double v) => v == v.roundToDouble() && v.abs() < 1e9
    ? v.toStringAsFixed(0)
    : v.toStringAsFixed(v.abs() < 10 ? 2 : 1);

class _PlotPainter extends CustomPainter {
  _PlotPainter(
    this.data, {
    required this.colours,
    required this.line,
    required this.text,
    required this.style,
  }) : count = data.count;

  final PlotData data;
  final List<Color> colours;
  final Color line;
  final Color text;
  final TextStyle style;

  /// So a repaint happens when a point is added to the same data object.
  final int count;

  @override
  void paint(Canvas canvas, Size size) {
    final (lo, hi) = data.range;
    final labels = [hi, (lo + hi) / 2, lo];
    var labelWidth = 0.0;
    final painters = [
      for (final v in labels)
        TextPainter(
          text: TextSpan(
            text: _num(v),
            style: style.copyWith(color: text),
          ),
          textDirection: TextDirection.ltr,
        )..layout(),
    ];
    for (final p in painters) {
      labelWidth = max(labelWidth, p.width);
    }
    final chart = Rect.fromLTRB(labelWidth + 8, 6, size.width, size.height - 6);
    final grid = Paint()
      ..color = line
      ..strokeWidth = 1;
    for (var i = 0; i < 3; i++) {
      final y = chart.top + chart.height * i / 2;
      canvas.drawLine(Offset(chart.left, y), Offset(chart.right, y), grid);
      painters[i].paint(canvas, Offset(0, y - painters[i].height / 2));
    }
    double yOf(double v) => chart.bottom - (v - lo) / (hi - lo) * chart.height;
    for (final (i, points) in data.series.values.indexed) {
      if (points.isEmpty) continue;
      final paint = Paint()
        ..color = colours[i % colours.length]
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round;
      final step = chart.width / max(1, data.maxPoints - 1);
      final start = chart.right - (points.length - 1) * step;
      final path = Path()..moveTo(start, yOf(points.first));
      for (var j = 1; j < points.length; j++) {
        path.lineTo(start + j * step, yOf(points[j]));
      }
      canvas.drawPath(path, paint);
      if (points.length == 1) {
        canvas.drawCircle(Offset(start, yOf(points.first)), 3, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_PlotPainter old) => true;
}
