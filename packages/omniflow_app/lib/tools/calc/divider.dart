import 'units.dart';

/// The output of two resistors in series across [vin], taken across [r2].
double dividerOut(double vin, double r1, double r2) => vin * r2 / (r1 + r2);

/// Works out the output voltage of a divider.
CalcOutcome<double> solveDividerOut({double? vin, double? r1, double? r2}) {
  if (vin == null) return const CalcOutcome.missing('Enter the input voltage');
  if (r1 == null) return const CalcOutcome.missing('Enter the top resistor');
  if (r2 == null) {
    return const CalcOutcome.missing('Enter the bottom resistor');
  }
  if (vin <= 0 || r1 <= 0 || r2 <= 0) {
    return const CalcOutcome.problem('Enter values above zero');
  }
  return CalcOutcome.value(dividerOut(vin, r1, r2));
}

/// A standard resistor to use for R1, and the output it gives.
class DividerPick {
  const DividerPick({
    required this.series,
    required this.ohms,
    required this.vout,
  });

  final ESeries series;
  final double ohms;
  final double vout;
}

/// The top resistor that gives the output wanted, exactly and as the
/// nearest E12 and E24 values.
class DividerR1 {
  const DividerR1({required this.exact, required this.e12, required this.e24});

  final double exact;
  final DividerPick e12;
  final DividerPick e24;
}

/// Works out R1 for [vout] from [vin] with [r2] at the bottom.
CalcOutcome<DividerR1> solveDividerR1({double? vin, double? vout, double? r2}) {
  if (vin == null) return const CalcOutcome.missing('Enter the input voltage');
  if (vout == null) {
    return const CalcOutcome.missing('Enter the output voltage you want');
  }
  if (r2 == null) {
    return const CalcOutcome.missing('Enter the bottom resistor');
  }
  if (vin <= 0 || vout <= 0 || r2 <= 0) {
    return const CalcOutcome.problem('Enter values above zero');
  }
  if (vout >= vin) {
    return const CalcOutcome.problem('The output must be lower than the input');
  }
  final exact = r2 * (vin - vout) / vout;
  DividerPick pick(ESeries s) {
    final ohms = s.nearest(exact);
    return DividerPick(series: s, ohms: ohms, vout: dividerOut(vin, ohms, r2));
  }

  return CalcOutcome.value(
    DividerR1(exact: exact, e12: pick(ESeries.e12), e24: pick(ESeries.e24)),
  );
}
