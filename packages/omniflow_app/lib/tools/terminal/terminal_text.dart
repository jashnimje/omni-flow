import 'dart:convert';
import 'dart:typed_data';

/// What the terminal adds to the end of each line it sends.
enum LineEnding {
  none('None', ''),
  lf('New line (LF)', '\n'),
  cr('Carriage return (CR)', '\r'),
  crlf('Both (CR LF)', '\r\n');

  const LineEnding(this.label, this.text);

  final String label;
  final String text;
}

/// One line in the terminal: what came in or went out, and when.
class TerminalLine {
  TerminalLine(this.at, this.bytes, {this.sent = false});

  final DateTime at;
  final Uint8List bytes;

  /// Sent by the person rather than received from the board.
  final bool sent;

  /// The line as text, with any line ending taken off and control bytes
  /// other than tab shown as a dot.
  String get text {
    final decoded = utf8.decode(bytes, allowMalformed: true);
    return decoded
        .replaceAll(RegExp(r'[\r\n]+$'), '')
        .replaceAll(RegExp(r'[\x00-\x08\x0B-\x1F\x7F]'), '·');
  }

  String get hex => hexOf(bytes);
}

/// `48 65 6C 6C 6F`.
String hexOf(List<int> bytes) =>
    [for (final b in bytes) b.toRadixString(16).padLeft(2, '0').toUpperCase()]
        .join(' ');

/// Bytes typed as hex, `48 65 0a` or `48650A`. Null when it is not hex.
Uint8List? parseHex(String text) {
  final clean = text.replaceAll(RegExp(r'[\s,:]|0x'), '');
  if (clean.isEmpty || clean.length.isOdd) return null;
  if (!RegExp(r'^[0-9a-fA-F]+$').hasMatch(clean)) return null;
  return Uint8List.fromList([
    for (var i = 0; i < clean.length; i += 2)
      int.parse(clean.substring(i, i + 2), radix: 16),
  ]);
}

/// The lines of a terminal, made from bytes as they arrive. A line ends at
/// a line feed. A board that sends a carriage return alone, or stops part
/// way, leaves a [partial] line that is shown as it is.
class TerminalBuffer {
  TerminalBuffer({this.maxLines = 2000});

  /// The oldest lines go once there are more than this.
  final int maxLines;
  final lines = <TerminalLine>[];
  final _pending = BytesBuilder(copy: true);
  DateTime? _pendingAt;

  /// The bytes received since the last line feed, or null.
  TerminalLine? get partial {
    final at = _pendingAt;
    if (at == null || _pending.isEmpty) return null;
    return TerminalLine(at, _pending.toBytes());
  }

  /// Every line, with the partial one last.
  List<TerminalLine> get all => [...lines, ?partial];

  /// Bytes from the board. Returns the whole lines they finished.
  List<TerminalLine> receive(List<int> bytes, DateTime at) {
    final done = <TerminalLine>[];
    var start = 0;
    for (var i = 0; i < bytes.length; i++) {
      if (bytes[i] != 0x0A) continue;
      _pendingAt ??= at;
      _pending.add(bytes.sublist(start, i + 1));
      done.add(TerminalLine(_pendingAt!, _pending.takeBytes()));
      _pendingAt = null;
      start = i + 1;
    }
    if (start < bytes.length) {
      _pendingAt ??= at;
      _pending.add(bytes.sublist(start));
    }
    _keep(done);
    return done;
  }

  /// A line the person sent.
  void sent(List<int> bytes, DateTime at) =>
      _keep([TerminalLine(at, Uint8List.fromList(bytes), sent: true)]);

  void _keep(List<TerminalLine> added) {
    lines.addAll(added);
    if (lines.length > maxLines) lines.removeRange(0, lines.length - maxLines);
  }

  void clear() {
    lines.clear();
    _pending.clear();
    _pendingAt = null;
  }
}

/// `14:03:07.120`.
String timeOf(DateTime at) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(at.hour)}:${two(at.minute)}:${two(at.second)}.'
      '${at.millisecond.toString().padLeft(3, '0')}';
}

/// The terminal as text to share: one line each, with the time and an
/// arrow for what was sent when asked.
String terminalLog(
  Iterable<TerminalLine> lines, {
  bool timestamps = true,
  bool hex = false,
}) {
  final out = StringBuffer();
  for (final line in lines) {
    if (timestamps) out.write('${timeOf(line.at)} ');
    out.write(line.sent ? '> ' : '  ');
    out.writeln(hex ? line.hex : line.text);
  }
  return out.toString();
}

/// One number read from a line, with the name the board gave it or its
/// place on the line ("1", "2").
typedef PlotValue = ({String name, double value});

final _named = RegExp(
  r'([A-Za-z_][\w .%/-]*?)\s*[:=]\s*(-?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?)',
);
final _number = RegExp(r'^-?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?$');

/// The numbers in a line from a board, for the plotter. A line of
/// `name: value` or `name=value` pairs gives named values
/// (`temp: 21.5 humidity: 40`). A line of plain numbers split by commas,
/// spaces or tabs gives them by place (`21.5,40`). Any other line gives
/// none, so log text is not plotted.
List<PlotValue> plotValues(String line) {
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

/// The numbers of the last [maxPoints] lines, one series per name, for the
/// plotter. A series that misses a line keeps its last point.
class PlotData {
  PlotData({this.maxPoints = 300});

  final int maxPoints;
  final series = <String, List<double>>{};
  var _count = 0;

  /// How many lines have been plotted since the start.
  int get count => _count;

  bool get isEmpty => series.isEmpty;

  /// Adds the numbers of [line]. Returns whether it had any.
  bool add(String line) {
    final values = plotValues(line);
    if (values.isEmpty) return false;
    _count++;
    for (final v in values) {
      final points = series.putIfAbsent(v.name, () => []);
      points.add(v.value);
      if (points.length > maxPoints) points.removeAt(0);
    }
    return true;
  }

  /// The lowest and highest value shown, a little apart when they are the
  /// same.
  (double, double) get range {
    var lo = double.infinity;
    var hi = double.negativeInfinity;
    for (final points in series.values) {
      for (final p in points) {
        if (p < lo) lo = p;
        if (p > hi) hi = p;
      }
    }
    if (lo == double.infinity) return (0, 1);
    if (lo == hi) return (lo - 1, hi + 1);
    return (lo, hi);
  }

  void clear() {
    series.clear();
    _count = 0;
  }
}
