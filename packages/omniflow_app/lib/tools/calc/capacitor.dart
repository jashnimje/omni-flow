import 'units.dart';

/// What a capacitor's marking reads, in picofarads.
class CapacitorReading {
  const CapacitorReading({required this.picofarads, this.tolerance});

  final double picofarads;

  /// "±10%", from a letter after a 3 digit code.
  final String? tolerance;

  /// The value with the best prefix: "100 nF", "4.7 nF", "2.2 µF".
  String get value => formatSi(picofarads * 1e-12, 'F', digits: 4);

  /// The same value in pF, nF and µF: "100000 pF", "100 nF", "0.1 µF".
  List<String> get inEachUnit => [
    '${formatSig(picofarads, digits: 4)} pF',
    '${formatSig(picofarads / 1e3, digits: 4)} nF',
    '${formatSig(picofarads / 1e6, digits: 4)} µF',
  ];
}

/// The tolerance letters that may follow a 3 digit code.
const capacitorToleranceLetters = {
  'B': '±0.1 pF',
  'C': '±0.25 pF',
  'D': '±0.5 pF',
  'F': '±1%',
  'G': '±2%',
  'J': '±5%',
  'K': '±10%',
  'M': '±20%',
  'Z': '+80% -20%',
};

const _capacitorHint = 'Try a code like 104, 4n7, 2u2 or 47p';

/// The power of ten a code's third digit stands for: 0 to 6 zeros, 8 for
/// a hundredth and 9 for a tenth. Null for 7, which no code uses.
int? _codePower(int digit) => switch (digit) {
  >= 0 && <= 6 => digit,
  8 => -2,
  9 => -1,
  _ => null,
};

double _pf(int digits, int power) =>
    power >= 0 ? digits * pow10(power) : digits / pow10(-power);

/// Reads what is printed on a capacitor: a 3 digit code in picofarads
/// ("104", "104K"), a value with a prefix ("4n7", "2u2", "47p", "100nF"),
/// a small whole number in picofarads ("47") or a decimal in microfarads
/// ("0.1").
CalcOutcome<CapacitorReading> readCapacitor(String text) {
  final t = text.trim().replaceAll(' ', '').replaceAll(',', '.');
  if (t.isEmpty) {
    return const CalcOutcome.missing('Enter the code or value on the part');
  }
  final code = RegExp(r'^(\d{2})(\d)([A-Z])?$').firstMatch(t.toUpperCase());
  if (code != null) {
    final power = _codePower(int.parse(code.group(2)!));
    final letter = code.group(3);
    if (power == null) {
      return const CalcOutcome.problem(
        'The last digit of a code is 0 to 6, 8 or 9',
      );
    }
    if (letter != null && !capacitorToleranceLetters.containsKey(letter)) {
      return const CalcOutcome.problem(_capacitorHint);
    }
    return CalcOutcome.value(
      CapacitorReading(
        picofarads: _pf(int.parse(code.group(1)!), power),
        tolerance: letter == null ? null : capacitorToleranceLetters[letter],
      ),
    );
  }
  if (RegExp(r'^\d{1,2}$').hasMatch(t) || RegExp(r'^\d{4,}$').hasMatch(t)) {
    return CalcOutcome.value(CapacitorReading(picofarads: double.parse(t)));
  }
  if (RegExp(r'^\d*\.\d+$').hasMatch(t)) {
    return CalcOutcome.value(
      CapacitorReading(picofarads: roundSig(double.parse(t) * 1e6, 9)),
    );
  }
  return _readPrefixed(t);
}

/// A capacitance written with p, n, u or µ: "4n7", "100nF", "0.1u".
CalcOutcome<CapacitorReading> _readPrefixed(String t) {
  final pf = parseCapacitance(t);
  if (pf == null) return const CalcOutcome.problem(_capacitorHint);
  return CalcOutcome.value(CapacitorReading(picofarads: pf));
}

/// A capacitance typed as a value, in picofarads: "100n", "0.1u", "4u7",
/// "47p", or a bare number of picofarads ("4700"). Null when it does not
/// read.
double? parseCapacitance(String text) {
  final t = text.trim().replaceAll(' ', '').replaceAll(',', '.');
  if (t.isEmpty) return null;
  final plain = parseNumber(t);
  if (plain != null) return plain;
  final unitless = t.toLowerCase().endsWith('f')
      ? t.substring(0, t.length - 1)
      : t;
  if (!RegExp(r'^[\d.]*[pnuµμm][\d]*$').hasMatch(unitless)) return null;
  final farads = parseValue(unitless);
  return farads == null ? null : roundSig(farads * 1e12, 9);
}

/// The 3 digit code of a capacitance, and the value it stands for, which
/// is the asked one rounded to two digits when not [exact].
class CapacitorCode {
  const CapacitorCode({
    required this.code,
    required this.picofarads,
    required this.exact,
  });

  final String code;
  final double picofarads;
  final bool exact;

  String get value => formatSi(picofarads * 1e-12, 'F', digits: 4);
}

/// The 3 digit code for [picofarads].
CalcOutcome<CapacitorCode> capacitorCode(double? picofarads) {
  if (picofarads == null) {
    return const CalcOutcome.missing('Enter the capacitance');
  }
  if (picofarads <= 0) {
    return const CalcOutcome.problem('Enter a capacitance above zero');
  }
  var power = floorLog10(picofarads) - 1;
  var digits =
      (power >= 0 ? picofarads / pow10(power) : picofarads * pow10(-power))
          .round();
  if (digits >= 100) {
    digits ~/= 10;
    power++;
  }
  if (power < -2) {
    return const CalcOutcome.problem(
      'Too small for a code. The least is 0.1 pF',
    );
  }
  if (power > 6) {
    return const CalcOutcome.problem('Too large for a code. The most is 99 µF');
  }
  final last = switch (power) {
    -2 => 8,
    -1 => 9,
    _ => power,
  };
  final made = _pf(digits, power);
  return CalcOutcome.value(
    CapacitorCode(
      code: '$digits$last',
      picofarads: made,
      exact: sameValue(made, picofarads),
    ),
  );
}
