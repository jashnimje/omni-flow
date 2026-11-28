import 'package:flutter/material.dart';

import '../design/design.dart';
import 'board_maps.dart';
import 'pin_parts.dart';

/// The board's headers drawn from its [BoardMap], with the pins [part]
/// uses lit: power in red, ground in the body text colour, the signal in
/// the accent, each named beside its pin. Screen readers hear the wiring
/// lines instead.
class WiringPicture extends StatelessWidget {
  const WiringPicture({
    super.key,
    required this.map,
    required this.part,
    required this.gpio,
  });

  final BoardMap map;
  final PinPart part;
  final int gpio;

  /// The red of a power pin, the same in both themes.
  static const powerColor = Color(0xFFE5484D);

  @override
  Widget build(BuildContext context) {
    final palette = OmniPalette.of(context);
    final rows = map.left.length > map.right.length
        ? map.left.length
        : map.right.length;
    final lit = wiringPins(map, part, gpio);
    return Semantics(
      image: true,
      label: '${map.name} wiring. ${wiringLines(map, part, gpio).join('. ')}.',
      child: ExcludeSemantics(
        child: CustomPaint(
          key: const ValueKey('wiring-picture'),
          size: Size.fromHeight(_Painter.top * 2 + rows * _Painter.step),
          painter: _Painter(
            map: map,
            power: lit.power,
            ground: lit.ground,
            signal: lit.signal,
            board: palette.raised,
            line: palette.line,
            text: palette.text,
            muted: palette.muted,
            accent: palette.accent,
            textStyle: OmniText.labelMedium,
          ),
        ),
      ),
    );
  }
}

class _Painter extends CustomPainter {
  _Painter({
    required this.map,
    required this.power,
    required this.ground,
    required this.signal,
    required this.board,
    required this.line,
    required this.text,
    required this.muted,
    required this.accent,
    required this.textStyle,
  });

  /// The space above the first pin (the USB socket) and between pins.
  static const top = 28.0;
  static const step = 14.0;
  static const boardWidth = 120.0;

  final BoardMap map;
  final HeaderPin? power;
  final HeaderPin ground;
  final HeaderPin? signal;
  final Color board;
  final Color line;
  final Color text;
  final Color muted;
  final Color accent;
  final TextStyle textStyle;

  Color? _colourOf(HeaderPin p) => identical(p, power)
      ? WiringPicture.powerColor
      : identical(p, ground)
      ? text
      : identical(p, signal)
      ? accent
      : null;

  @override
  void paint(Canvas canvas, Size size) {
    final left = (size.width - boardWidth) / 2;
    final rect = Rect.fromLTWH(left, 4, boardWidth, size.height - 8);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(OmniShape.md)),
      Paint()..color = board,
    );
    // The USB socket, where it sits on the real board.
    final usb = Rect.fromCenter(
      center: Offset(
        size.width / 2,
        map.usbAtTop ? rect.top + 8 : rect.bottom - 8,
      ),
      width: 30,
      height: 14,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(usb, const Radius.circular(3)),
      Paint()..color = muted,
    );
    _paint(canvas, map.left, rect.left + 14, labelRight: false, size: size);
    _paint(canvas, map.right, rect.right - 14, labelRight: true, size: size);
  }

  void _paint(
    Canvas canvas,
    List<HeaderPin> pins,
    double x, {
    required bool labelRight,
    required Size size,
  }) {
    for (final (i, p) in pins.indexed) {
      if (p.isGap) continue;
      final centre = Offset(x, top + i * step + step / 2);
      final colour = _colourOf(p);
      canvas.drawCircle(
        centre,
        colour == null ? 4 : 6,
        Paint()..color = colour ?? line,
      );
      if (colour == null) continue;
      final painter = TextPainter(
        text: TextSpan(
          // The pin number as the wiring lines give it, then its name.
          text: map.naming == PinNaming.printed
              ? p.label
              : '${p.number}  ${p.label}',
          style: textStyle.copyWith(color: colour, fontWeight: FontWeight.w700),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      // Each lit pin is named outside the board, on its own side.
      final dx = labelRight ? x + 22 : x - 22 - painter.width;
      painter.paint(canvas, Offset(dx, centre.dy - painter.height / 2));
      canvas.drawLine(
        centre,
        Offset(labelRight ? x + 18 : x - 18, centre.dy),
        Paint()
          ..color = colour
          ..strokeWidth = 2,
      );
    }
  }

  @override
  bool shouldRepaint(_Painter old) =>
      old.map != map ||
      old.power != power ||
      old.ground != ground ||
      old.signal != signal ||
      old.accent != accent ||
      old.text != text;
}
