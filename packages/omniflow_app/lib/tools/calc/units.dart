import 'dart:math' as math;

/// The answer of a calculator: a [value], or the plain words of what is
/// [missing] (nothing to work with yet) or wrong ([problem]).
class CalcOutcome<T> {
  const CalcOutcome.value(T this.value) : missing = null, problem = null;
  const CalcOutcome.missing(String this.missing) : value = null, problem = null;
  const CalcOutcome.problem(String this.problem) : value = null, missing = null;

  final T? value;

  /// "Enter the supply voltage": an input is still empty.
  final String? missing;

  /// "The supply is lower than the LED needs": the inputs cannot work.
  final String? problem;

  bool get ok => missing == null && problem == null;

  /// What to tell the user when there is no value.
  String? get message => missing ?? problem;
}

/// 10 to the power [e], exact for the whole powers a double can hold.
double pow10(int e) =>
    e >= 0 ? math.pow(10, e).toDouble() : 1 / math.pow(10, -e).toDouble();

/// The power of ten at or below [v] (v > 0), safe against the rounding of
/// `log10` right on a power of ten.
int floorLog10(double v) {
  var e = (math.log(v) / math.ln10).floor();
  if (pow10(e + 1) <= v * (1 + 1e-12)) e++;
  if (pow10(e) > v * (1 + 1e-12)) e--;
  return e;
}

/// [v] rounded to [digits] significant digits.
double roundSig(double v, int digits) {
  if (v == 0 || !v.isFinite) return v;
  final sign = v < 0 ? -1.0 : 1.0;
  final a = v.abs();
  final k = digits - 1 - floorLog10(a);
  final r = k >= 0
      ? (a * pow10(k)).round() / pow10(k)
      : (a / pow10(-k)).round() * pow10(-k);
  return sign * r;
}

/// Whether [a] and [b] are the same value but for float noise.
bool sameValue(double a, double b) =>
    a == b || (a - b).abs() <= 1e-9 * math.max(a.abs(), b.abs());

/// [v] with up to [digits] significant digits and no trailing zeros:
/// 100000, 0.1, 4.7, 0.0047.
String formatSig(double v, {int digits = 3}) {
  if (v == 0 || !v.isFinite) return '0';
  final r = roundSig(v, digits);
  final decimals = math.max(0, digits - 1 - floorLog10(r.abs()));
  return _trim(r.toStringAsFixed(decimals));
}

/// [v] with [decimals] places at most and no trailing zeros.
String formatFixed(double v, int decimals) =>
    _trim(v.toStringAsFixed(decimals));

String _trim(String s) {
  if (!s.contains('.')) return s;
  s = s.replaceFirst(RegExp(r'0+$'), '');
  return s.endsWith('.') ? s.substring(0, s.length - 1) : s;
}

const _prefixes = {
  -12: 'p',
  -9: 'n',
  -6: 'µ',
  -3: 'm',
  0: '',
  3: 'k',
  6: 'M',
  9: 'G',
};

/// [v] in [unit] with the metric prefix that keeps the number between 1
/// and 999: "4.7 kΩ", "220 Ω", "20 mA", "100 nF". [minExp] and [maxExp]
/// bound the prefixes (0 keeps "0.47 Ω" rather than "470 mΩ").
String formatSi(
  double v,
  String unit, {
  int digits = 3,
  int minExp = -12,
  int maxExp = 9,
}) {
  if (v == 0 || !v.isFinite) return '0 $unit';
  final sign = v < 0 ? '-' : '';
  final r = roundSig(v.abs(), digits);
  final e3 = ((floorLog10(r) / 3).floor() * 3).clamp(minExp, maxExp);
  final scaled = r / pow10(e3);
  return '$sign${formatSig(scaled, digits: digits)} ${_prefixes[e3]}$unit';
}

/// A resistance: "4.7 kΩ", "220 Ω", "1 MΩ", "0.47 Ω".
String formatOhms(double ohms, {int digits = 3}) =>
    formatSi(ohms, 'Ω', digits: digits, minExp: 0);

/// A plain number from a field, with a comma or a point for the decimal.
/// Null when empty or not a number.
double? parseNumber(String text) {
  final t = text.trim().replaceAll(',', '.');
  if (t.isEmpty) return null;
  final v = double.tryParse(t);
  return v == null || !v.isFinite ? null : v;
}

const _multipliers = {
  'p': 1e-12,
  'n': 1e-9,
  'u': 1e-6,
  'µ': 1e-6,
  'μ': 1e-6,
  'm': 1e-3,
  'R': 1.0,
  'r': 1.0,
  'k': 1e3,
  'K': 1e3,
  'M': 1e6,
  'G': 1e9,
  'g': 1e9,
};

final _valuePattern = RegExp(r'^(\d*)(?:\.(\d+))?([pnuµμmRrkKMGg]?)(\d*)$');

/// A value with an optional metric prefix, written either way: "4.7k",
/// "4k7", "4R7", "R47", "2u2", "100n", "1M", "220". [units] are stripped
/// from the end first ("Ω", "ohm", "F"). Null when it does not read.
double? parseValue(String text, {List<String> units = const []}) {
  var t = text.trim().replaceAll(' ', '').replaceAll(',', '.');
  for (final u in units) {
    if (t.toLowerCase().endsWith(u.toLowerCase()) && t.length > u.length) {
      t = t.substring(0, t.length - u.length);
      break;
    }
  }
  final m = _valuePattern.firstMatch(t);
  if (m == null) return null;
  final whole = m.group(1)!;
  final fraction = m.group(2);
  final prefix = m.group(3)!;
  final tail = m.group(4)!;
  if (whole.isEmpty && fraction == null && tail.isEmpty) return null;
  if (tail.isNotEmpty && (prefix.isEmpty || fraction != null)) return null;
  final number = double.parse(
    '${whole.isEmpty ? '0' : whole}.${fraction ?? (tail.isEmpty ? '0' : tail)}',
  );
  return number * (prefix.isEmpty ? 1.0 : _multipliers[prefix]!);
}

/// A resistance typed as "4700", "4.7k", "4k7" or "220R".
double? parseOhms(String text) =>
    parseValue(text, units: const ['ohms', 'ohm', 'Ω']);

/// The standard resistor series: each value's two significant digits.
enum ESeries {
  e12('E12', [10, 12, 15, 18, 22, 27, 33, 39, 47, 56, 68, 82]),
  e24('E24', [
    10, 11, 12, 13, 15, 16, 18, 20, 22, 24, 27, 30, //
    33, 36, 39, 43, 47, 51, 56, 62, 68, 75, 82, 91,
  ]);

  const ESeries(this.label, this.mantissas);

  final String label;
  final List<int> mantissas;

  /// Every value of the series in the decades around [v].
  List<double> _around(double v) {
    final e = floorLog10(v) - 1;
    return [
      for (var d = e - 1; d <= e + 1; d++)
        for (final m in mantissas) m * pow10(d),
    ];
  }

  /// The smallest value of the series at or above [v] (v > 0).
  double atOrAbove(double v) {
    final values = _around(v);
    for (final c in values) {
      if (c >= v * (1 - 1e-9)) return roundSig(c, 2);
    }
    return roundSig(values.last, 2);
  }

  /// The value of the series closest to [v] (v > 0), by ratio.
  double nearest(double v) {
    var best = v;
    var bestDistance = double.infinity;
    for (final c in _around(v)) {
      final d = (math.log(c / v)).abs();
      if (d < bestDistance) {
        bestDistance = d;
        best = c;
      }
    }
    return roundSig(best, 2);
  }
}
