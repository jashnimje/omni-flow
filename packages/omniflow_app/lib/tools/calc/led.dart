import 'units.dart';

/// The resistor that sets the current through one or more LEDs in series.
class LedResistor {
  const LedResistor({
    required this.exact,
    required this.standard,
    required this.amps,
    required this.watts,
    required this.rating,
  });

  /// The resistance that gives exactly the current asked for.
  final double exact;

  /// The nearest E12 value at or above [exact], so the current is never
  /// more than asked for.
  final double standard;

  /// The current with the [standard] resistor.
  final double amps;

  /// The heat the [standard] resistor gives off.
  final double watts;

  /// The smallest common rating with twice [watts] in hand, or null when
  /// even 5 W is not enough.
  final ResistorRating? rating;
}

/// The common power ratings of through-hole resistors.
enum ResistorRating {
  eighth(0.125, '1/8 W'),
  quarter(0.25, '1/4 W'),
  half(0.5, '1/2 W'),
  one(1, '1 W'),
  two(2, '2 W'),
  three(3, '3 W'),
  five(5, '5 W');

  const ResistorRating(this.watts, this.label);

  final double watts;
  final String label;

  /// The smallest rating at least twice [watts], or null above 5 W.
  static ResistorRating? forLoad(double watts) {
    for (final r in values) {
      if (r.watts >= 2 * watts) return r;
    }
    return null;
  }
}

/// The series resistor for [count] LEDs of [forwardVolts] each, at
/// [milliamps], from a [supplyVolts] supply.
CalcOutcome<LedResistor> ledResistor({
  double? supplyVolts,
  double? forwardVolts,
  double? milliamps,
  int count = 1,
}) {
  if (supplyVolts == null) {
    return const CalcOutcome.missing('Enter the supply voltage');
  }
  if (forwardVolts == null) {
    return const CalcOutcome.missing('Enter the LED voltage');
  }
  if (milliamps == null) {
    return const CalcOutcome.missing('Enter the LED current');
  }
  if (supplyVolts <= 0 || forwardVolts <= 0 || milliamps <= 0) {
    return const CalcOutcome.problem('Enter values above zero');
  }
  if (count < 1) {
    return const CalcOutcome.problem('Enter at least one LED');
  }
  final drop = supplyVolts - forwardVolts * count;
  if (drop <= 0) {
    return const CalcOutcome.problem('The supply is lower than the LED needs');
  }
  final exact = drop / (milliamps / 1000);
  final standard = ESeries.e12.atOrAbove(exact);
  final amps = drop / standard;
  final watts = amps * amps * standard;
  return CalcOutcome.value(
    LedResistor(
      exact: exact,
      standard: standard,
      amps: amps,
      watts: watts,
      rating: ResistorRating.forLoad(watts),
    ),
  );
}
