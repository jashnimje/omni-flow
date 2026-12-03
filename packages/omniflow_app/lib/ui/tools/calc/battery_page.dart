import 'package:flutter/material.dart';

import '../../../tools/calc/calc.dart';
import '../../design/design.dart';
import 'calc_parts.dart';

/// How long a battery runs a board that wakes, reports and sleeps.
class BatteryLifePage extends StatefulWidget {
  const BatteryLifePage({super.key});

  @override
  State<BatteryLifePage> createState() => _BatteryLifePageState();
}

class _BatteryLifePageState extends State<BatteryLifePage> {
  final _capacity = CalcInput('The capacity');
  final _awake = CalcInput('The current while awake');
  final _sleep = CalcInput('The current while asleep');
  final _awakeFor = CalcInput('The time awake');
  final _cycle = CalcInput('The cycle');
  final _margin = CalcInput('The safety margin');

  List<CalcInput> get _inputs => [
    _capacity,
    _awake,
    _sleep,
    _awakeFor,
    _cycle,
    _margin,
  ];

  @override
  void dispose() {
    for (final i in _inputs) {
      i.dispose();
    }
    super.dispose();
  }

  void _changed(String _) => setState(() {});

  @override
  Widget build(BuildContext context) => FormPage.instant(
    title: 'Battery life',
    children: (context) => [
      CalcResult<BatteryLife>(
        key: const ValueKey('calc-battery-result'),
        outcome: checked(
          _inputs,
          () => batteryLife(
            capacityMah: _capacity.value,
            awakeMilliamps: _awake.value,
            sleepMicroamps: _sleep.value,
            awakeSeconds: _awakeFor.value,
            cycleSeconds: _cycle.value,
            marginPercent: _margin.value ?? 0,
          ),
        ),
        ok: (b) => OmniHeroCard(
          title: _lifeTitle(b),
          subtitle: _lifeDetail(b),
          footer: 'Average current ${formatSi(b.averageMilliamps / 1000, 'A')}',
        ),
      ),
      const CalcHint(
        'For a board that wakes, reports and sleeps, over and over.',
      ),
      CalcField(
        key: const ValueKey('calc-battery-capacity'),
        label: 'Battery capacity (mAh)',
        hint: '2000',
        controller: _capacity.controller,
        onChanged: _changed,
      ),
      CalcField(
        key: const ValueKey('calc-battery-awake'),
        label: 'Current while awake (mA)',
        hint: '20',
        controller: _awake.controller,
        onChanged: _changed,
      ),
      CalcField(
        key: const ValueKey('calc-battery-sleep'),
        label: 'Current while asleep (µA)',
        hint: '10',
        controller: _sleep.controller,
        onChanged: _changed,
      ),
      CalcField(
        key: const ValueKey('calc-battery-awake-seconds'),
        label: 'Time awake each time (s)',
        hint: '2',
        controller: _awakeFor.controller,
        onChanged: _changed,
      ),
      CalcField(
        key: const ValueKey('calc-battery-cycle'),
        label: 'Wakes every (s)',
        hint: '60',
        helper: 'From one wake-up to the next',
        controller: _cycle.controller,
        onChanged: _changed,
      ),
      CalcField(
        key: const ValueKey('calc-battery-margin'),
        label: 'Safety margin (%)',
        hint: '20',
        helper: 'Batteries give less when cold or old. 20% is usual.',
        controller: _margin.controller,
        onChanged: _changed,
      ),
    ],
  );
}

/// "98.6 days", or "2.7 years" from two years on.
String _lifeTitle(BatteryLife b) => b.days >= 730
    ? countOf(formatFixed(b.days / 365, 1), 'year', 'years')
    : countOf(formatSig(b.days), 'day', 'days');

/// "2366 hours", with the days too once it runs to years.
String _lifeDetail(BatteryLife b) {
  final hours = countOf(formatSig(b.hours, digits: 4), 'hour', 'hours');
  return b.days >= 730 ? '${b.days.round()} days, $hours' : hours;
}
