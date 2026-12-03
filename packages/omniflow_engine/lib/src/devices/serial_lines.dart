import 'dart:convert';

/// The lines of a serial port, made from bytes as they arrive. A line ends
/// at a line feed, and anything after the last one waits for more.
class SerialLines {
  final _pending = <int>[];

  /// The lines [bytes] finished, as text.
  List<String> add(List<int> bytes) {
    final done = <String>[];
    for (final b in bytes) {
      _pending.add(b);
      if (b == 0x0A) {
        done.add(serialLineText(_pending));
        _pending.clear();
      }
    }
    return done;
  }

  /// What came after the last line feed, or null when nothing did.
  String? flush() {
    if (_pending.isEmpty) return null;
    final rest = serialLineText(_pending);
    _pending.clear();
    return rest;
  }
}

/// A line as text, with its line ending taken off and control bytes other
/// than tab shown as a dot, as the app's terminal shows it.
String serialLineText(List<int> bytes) => utf8
    .decode(bytes, allowMalformed: true)
    .replaceAll(RegExp(r'[\r\n]+$'), '')
    .replaceAll(RegExp(r'[\x00-\x08\x0B-\x1F\x7F]'), '·');

/// One number read from a line, with the name the board gave it or its
/// place on the line ("1", "2").
typedef SerialPlotValue = ({String name, double value});

final _named = RegExp(
  r'([A-Za-z_][\w .%/-]*?)\s*[:=]\s*(-?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?)',
);
final _number = RegExp(r'^-?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?$');

/// The numbers in a line from a board, for a plotter, by the app's
/// plotter's rules. A line of `name: value` or `name=value` pairs gives
/// named values (`temp: 21.5 humidity: 40`). A line of plain numbers split
/// by commas, spaces or tabs gives them by place (`21.5,40`). Any other
/// line gives none, so log text is not plotted.
List<SerialPlotValue> serialPlotValues(String line) {
  final text = line.trim();
  if (text.isEmpty) return const [];
  final named = [
    for (final m in _named.allMatches(text))
      (name: m.group(1)!.trim(), value: double.parse(m.group(2)!)),
  ];
  if (named.isNotEmpty) return named;
  final parts = text.split(RegExp(r'[,\s;]+')).where((p) => p.isNotEmpty);
  if (parts.isEmpty || !parts.every(_number.hasMatch)) return const [];
  return [
    for (final (i, p) in parts.indexed)
      (name: '${i + 1}', value: double.parse(p)),
  ];
}
