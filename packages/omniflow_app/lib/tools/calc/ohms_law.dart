import 'dart:math' as math;

import 'units.dart';

/// Voltage, current, resistance and power of one part, all four known.
class OhmsLaw {
  const OhmsLaw({
    required this.volts,
    required this.amps,
    required this.ohms,
    required this.watts,
  });

  final double volts;
  final double amps;
  final double ohms;
  final double watts;
}

/// Works out the other two from any two of volts, amps, ohms and watts.
CalcOutcome<OhmsLaw> solveOhmsLaw({
  double? volts,
  double? amps,
  double? ohms,
  double? watts,
}) {
  final given = [volts, amps, ohms, watts].whereType<double>().toList();
  if (given.length < 2) {
    return const CalcOutcome.missing('Enter any two of the four values');
  }
  if (given.length > 2) {
    return const CalcOutcome.problem(
      'Enter only two values. Clear the others to work them out',
    );
  }
  if (given.any((v) => v <= 0)) {
    return const CalcOutcome.problem('Enter values above zero');
  }
  final (v, i, r, p) = switch ((volts, amps, ohms, watts)) {
    (final v?, final i?, null, null) => (v, i, v / i, v * i),
    (final v?, null, final r?, null) => (v, v / r, r, v * v / r),
    (final v?, null, null, final p?) => (v, p / v, v * v / p, p),
    (null, final i?, final r?, null) => (i * r, i, r, i * i * r),
    (null, final i?, null, final p?) => (p / i, i, p / (i * i), p),
    (null, null, final r?, final p?) => (
      math.sqrt(p * r),
      math.sqrt(p / r),
      r,
      p,
    ),
    _ => throw StateError('two values are given'),
  };
  return CalcOutcome.value(OhmsLaw(volts: v, amps: i, ohms: r, watts: p));
}
