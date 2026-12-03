import 'units.dart';

/// How long a battery lasts on a board that wakes, does its work and
/// sleeps again, over and over.
class BatteryLife {
  const BatteryLife({required this.averageMilliamps, required this.hours});

  final double averageMilliamps;
  final double hours;

  double get days => hours / 24;
}

/// The battery life for [capacityMah], drawing [awakeMilliamps] for
/// [awakeSeconds] of every [cycleSeconds] and [sleepMicroamps] the rest
/// of the time. [marginPercent] of the capacity is not counted on.
CalcOutcome<BatteryLife> batteryLife({
  double? capacityMah,
  double? awakeMilliamps,
  double? sleepMicroamps,
  double? awakeSeconds,
  double? cycleSeconds,
  double marginPercent = 0,
}) {
  if (capacityMah == null) {
    return const CalcOutcome.missing('Enter the battery capacity');
  }
  if (awakeMilliamps == null) {
    return const CalcOutcome.missing('Enter the current while awake');
  }
  if (sleepMicroamps == null) {
    return const CalcOutcome.missing('Enter the current while asleep');
  }
  if (awakeSeconds == null) {
    return const CalcOutcome.missing('Enter how long it stays awake');
  }
  if (cycleSeconds == null) {
    return const CalcOutcome.missing('Enter how often it wakes');
  }
  if (capacityMah <= 0 || cycleSeconds <= 0) {
    return const CalcOutcome.problem('Enter a capacity and a cycle above zero');
  }
  if (awakeMilliamps < 0 || sleepMicroamps < 0 || awakeSeconds < 0) {
    return const CalcOutcome.problem('Currents and times cannot be negative');
  }
  if (awakeSeconds > cycleSeconds) {
    return const CalcOutcome.problem(
      'The time awake cannot be longer than the cycle',
    );
  }
  if (marginPercent < 0 || marginPercent >= 100) {
    return const CalcOutcome.problem('The safety margin must be from 0 to 99%');
  }
  final asleep = cycleSeconds - awakeSeconds;
  final average =
      (awakeMilliamps * awakeSeconds + sleepMicroamps / 1000 * asleep) /
      cycleSeconds;
  if (average <= 0) {
    return const CalcOutcome.problem(
      'With no current drawn the battery never runs down',
    );
  }
  final usable = capacityMah * (1 - marginPercent / 100);
  return CalcOutcome.value(
    BatteryLife(averageMilliamps: average, hours: usable / average),
  );
}
