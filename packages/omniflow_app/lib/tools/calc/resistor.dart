import 'units.dart';

/// The colours of resistor bands (IEC 60062), with what each means in
/// each band. [swatch] is the colour to draw, as 0xAARRGGBB, and null for
/// "no band".
enum BandColour {
  black('Black', 0xFF000000, digit: 0, power: 0, tempco: 250),
  brown('Brown', 0xFF7B4A2A, digit: 1, power: 1, tolerance: 1, tempco: 100),
  red('Red', 0xFFD32F2F, digit: 2, power: 2, tolerance: 2, tempco: 50),
  orange('Orange', 0xFFF57C00, digit: 3, power: 3, tolerance: 0.05, tempco: 15),
  yellow('Yellow', 0xFFFBC02D, digit: 4, power: 4, tolerance: 0.02, tempco: 25),
  green('Green', 0xFF388E3C, digit: 5, power: 5, tolerance: 0.5, tempco: 20),
  blue('Blue', 0xFF1976D2, digit: 6, power: 6, tolerance: 0.25, tempco: 10),
  violet('Violet', 0xFF7B1FA2, digit: 7, power: 7, tolerance: 0.1, tempco: 5),
  grey('Grey', 0xFF9E9E9E, digit: 8, power: 8, tolerance: 0.01, tempco: 1),
  white('White', 0xFFFFFFFF, digit: 9, power: 9),
  gold('Gold', 0xFFC9A227, power: -1, tolerance: 5),
  silver('Silver', 0xFFBDBDBD, power: -2, tolerance: 10),
  none('No band', null, tolerance: 20);

  const BandColour(
    this.label,
    this.swatch, {
    this.digit,
    this.power,
    this.tolerance,
    this.tempco,
  });

  final String label;
  final int? swatch;

  /// The digit it stands for in a digit band.
  final int? digit;

  /// The power of ten it stands for in the multiplier band.
  final int? power;

  /// Plus or minus this percent, in the tolerance band.
  final double? tolerance;

  /// Parts per million per kelvin, in the sixth band.
  final int? tempco;

  bool fits(BandRole role) => switch (role) {
    BandRole.digit => digit != null,
    BandRole.multiplier => power != null,
    BandRole.tolerance => tolerance != null,
    BandRole.tempco => tempco != null,
  };

  /// What this colour means in [role]: "4", "×100", "±1%", "100 ppm/K".
  String meaning(BandRole role) => switch (role) {
    BandRole.digit => '$digit',
    BandRole.multiplier => multiplierLabel(power!),
    BandRole.tolerance => toleranceLabel(tolerance!),
    BandRole.tempco => '$tempco ppm/K',
  };

  static List<BandColour> forRole(BandRole role) => [
    for (final c in values)
      if (c.fits(role)) c,
  ];
}

/// What a band says.
enum BandRole {
  digit,
  multiplier,
  tolerance,
  tempco;

  String get label => switch (this) {
    BandRole.digit => 'Digit',
    BandRole.multiplier => 'Multiplier',
    BandRole.tolerance => 'Tolerance',
    BandRole.tempco => 'Temperature drift',
  };
}

/// What each band of a 4, 5 or 6 band resistor says, left to right.
List<BandRole> bandRoles(int count) => switch (count) {
  4 => const [
    BandRole.digit,
    BandRole.digit,
    BandRole.multiplier,
    BandRole.tolerance,
  ],
  5 => const [
    BandRole.digit,
    BandRole.digit,
    BandRole.digit,
    BandRole.multiplier,
    BandRole.tolerance,
  ],
  6 => const [
    BandRole.digit,
    BandRole.digit,
    BandRole.digit,
    BandRole.multiplier,
    BandRole.tolerance,
    BandRole.tempco,
  ],
  _ => throw ArgumentError.value(count, 'count', 'A resistor has 4 to 6 bands'),
};

/// "×0.01", "×1", "×100", "×4.7k", "×1M".
String multiplierLabel(int power) =>
    '×${formatSi(pow10(power), '', minExp: 0).trim().replaceAll(' ', '')}';

/// "±5%", "±0.25%".
String toleranceLabel(double percent) => '±${formatSig(percent)}%';

/// What a set of bands reads.
class ResistorReading {
  const ResistorReading({
    required this.ohms,
    required this.tolerance,
    this.tempco,
  });

  final double ohms;

  /// Plus or minus percent.
  final double tolerance;

  /// Parts per million per kelvin, for a 6 band resistor.
  final int? tempco;

  String get value => formatOhms(ohms);

  /// "±1%, 100 ppm/K".
  String get detail => [
    toleranceLabel(tolerance),
    if (tempco != null) '$tempco ppm/K',
  ].join(', ');
}

/// [digits] times ten to the [power], without float noise.
double _scaled(int digits, int power) =>
    power >= 0 ? digits * pow10(power) : digits / pow10(-power);

/// Reads 4, 5 or 6 bands, left to right.
CalcOutcome<ResistorReading> readBands(List<BandColour> bands) {
  final roles = bandRoles(bands.length);
  for (var i = 0; i < bands.length; i++) {
    if (!bands[i].fits(roles[i])) {
      return CalcOutcome.problem(
        '${bands[i].label} cannot be band ${i + 1} of ${bands.length}',
      );
    }
  }
  final digitCount = bands.length == 4 ? 2 : 3;
  var digits = 0;
  for (var i = 0; i < digitCount; i++) {
    digits = digits * 10 + bands[i].digit!;
  }
  return CalcOutcome.value(
    ResistorReading(
      ohms: _scaled(digits, bands[digitCount].power!),
      tolerance: bands[digitCount + 1].tolerance!,
      tempco: bands.length == 6 ? bands[5].tempco : null,
    ),
  );
}

/// The bands that make a value, and the value they make, which is the
/// typed one rounded to the digits the bands hold when it is not [exact].
class ResistorBands {
  const ResistorBands({
    required this.bands,
    required this.ohms,
    required this.exact,
  });

  final List<BandColour> bands;
  final double ohms;
  final bool exact;

  /// "Yellow, violet, red, gold".
  String get names {
    final s = bands.map((b) => b.label.toLowerCase()).join(', ');
    return s[0].toUpperCase() + s.substring(1);
  }
}

/// The bands of a 4 or 5 band resistor of [ohms], ending in [tolerance].
CalcOutcome<ResistorBands> bandsFor(
  double? ohms, {
  required int count,
  BandColour? tolerance,
}) {
  if (count != 4 && count != 5) {
    throw ArgumentError.value(count, 'count', 'Pick 4 or 5 bands');
  }
  if (ohms == null) return const CalcOutcome.missing('Enter the resistance');
  if (ohms <= 0) {
    return const CalcOutcome.problem('Enter a resistance above zero');
  }
  final n = count == 4 ? 2 : 3;
  var power = floorLog10(ohms) - (n - 1);
  var digits = (power >= 0 ? ohms / pow10(power) : ohms * pow10(-power))
      .round();
  if (digits >= pow10(n)) {
    digits ~/= 10;
    power++;
  }
  if (power < -2) {
    return CalcOutcome.problem(
      'Too small for colour bands. The least is ${formatOhms(_scaled(pow10(n - 1).round(), -2))}',
    );
  }
  if (power > 9) {
    return const CalcOutcome.problem('Too large for colour bands');
  }
  final tol = tolerance ?? (count == 4 ? BandColour.gold : BandColour.brown);
  final digitColours = [
    for (final ch in digits.toString().padLeft(n, '0').split(''))
      BandColour.values[int.parse(ch)],
  ];
  final multiplier = BandColour.values.firstWhere((c) => c.power == power);
  final made = _scaled(digits, power);
  return CalcOutcome.value(
    ResistorBands(
      bands: [...digitColours, multiplier, tol],
      ohms: made,
      exact: sameValue(made, ohms),
    ),
  );
}

/// The E96 values that EIA-96 codes 01 to 96 stand for.
const eia96Values = [
  100, 102, 105, 107, 110, 113, 115, 118, 121, 124, 127, 130, //
  133, 137, 140, 143, 147, 150, 154, 158, 162, 165, 169, 174,
  178, 182, 187, 191, 196, 200, 205, 210, 215, 221, 226, 232,
  237, 243, 249, 255, 261, 267, 274, 280, 287, 294, 301, 309,
  316, 324, 332, 340, 348, 357, 365, 374, 383, 392, 402, 412,
  422, 432, 442, 453, 464, 475, 487, 499, 511, 523, 536, 549,
  562, 576, 590, 604, 619, 634, 649, 665, 681, 698, 715, 732,
  750, 768, 787, 806, 825, 845, 866, 887, 909, 931, 953, 976,
];

/// The EIA-96 multiplier letters, as powers of ten.
const eia96Letters = {
  'Z': -3,
  'Y': -2,
  'R': -2,
  'X': -1,
  'S': -1,
  'A': 0,
  'B': 1,
  'H': 1,
  'C': 2,
  'D': 3,
  'E': 4,
  'F': 5,
};

/// What a code printed on a surface-mount resistor reads.
class SmdReading {
  const SmdReading({required this.ohms, required this.kind, this.tolerance});

  final double ohms;

  /// "3 digit code", "4 digit code", "EIA-96 code", "Zero ohm link".
  final String kind;

  /// The usual tolerance of that kind of code, plus or minus percent.
  final double? tolerance;

  String get value => formatOhms(ohms);
}

const _smdHint = 'Try a code like 472, 4701 or 01C';

/// Reads an SMD resistor code: "472", "R47", "4701", "10R0" or "01C".
CalcOutcome<SmdReading> readSmdCode(String text) {
  final code = text.trim().toUpperCase().replaceAll(' ', '');
  if (code.isEmpty) {
    return const CalcOutcome.missing('Enter the code printed on the part');
  }
  if (RegExp(r'^0{1,4}$').hasMatch(code)) {
    return const CalcOutcome.value(SmdReading(ohms: 0, kind: 'Zero ohm link'));
  }
  final eia = RegExp(r'^(\d{2})([A-Z])$').firstMatch(code);
  if (eia != null) {
    final index = int.parse(eia.group(1)!);
    final power = eia96Letters[eia.group(2)!];
    if (index < 1 || index > 96 || power == null) {
      return const CalcOutcome.problem(_smdHint);
    }
    return CalcOutcome.value(
      SmdReading(
        ohms: _scaled(eia96Values[index - 1], power),
        kind: 'EIA-96 code',
        tolerance: 1,
      ),
    );
  }
  final kind = code.length == 3 ? '3 digit code' : '4 digit code';
  final tolerance = code.length == 3 ? 5.0 : 1.0;
  if ((code.length == 3 || code.length == 4) &&
      RegExp(r'^\d*R\d*$').hasMatch(code)) {
    final ohms = double.parse('0${code.replaceFirst('R', '.')}0');
    return CalcOutcome.value(
      SmdReading(ohms: ohms, kind: kind, tolerance: tolerance),
    );
  }
  if (RegExp(r'^\d{3,4}$').hasMatch(code)) {
    final digits = int.parse(code.substring(0, code.length - 1));
    final power = int.parse(code[code.length - 1]);
    return CalcOutcome.value(
      SmdReading(
        ohms: _scaled(digits, power),
        kind: kind,
        tolerance: tolerance,
      ),
    );
  }
  return const CalcOutcome.problem(_smdHint);
}
