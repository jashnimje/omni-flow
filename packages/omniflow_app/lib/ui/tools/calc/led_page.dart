import 'package:flutter/material.dart';

import '../../../tools/calc/calc.dart';
import '../../design/design.dart';
import 'calc_parts.dart';

/// The resistor that keeps one LED, or a row of them, at a safe current.
class LedResistorPage extends StatefulWidget {
  const LedResistorPage({super.key});

  @override
  State<LedResistorPage> createState() => _LedResistorPageState();
}

class _LedResistorPageState extends State<LedResistorPage> {
  final _supply = CalcInput('The supply voltage');
  final _forward = CalcInput('The LED voltage');
  final _current = CalcInput('The current');
  final _count = CalcInput('The number of LEDs');

  List<CalcInput> get _inputs => [_supply, _forward, _current, _count];

  @override
  void dispose() {
    for (final i in _inputs) {
      i.dispose();
    }
    super.dispose();
  }

  CalcOutcome<LedResistor> _solve() {
    final count = _count.value ?? 1;
    if (count != count.roundToDouble()) {
      return const CalcOutcome.problem('Enter a whole number of LEDs');
    }
    return ledResistor(
      supplyVolts: _supply.value,
      forwardVolts: _forward.value,
      milliamps: _current.value,
      count: count.round(),
    );
  }

  @override
  Widget build(BuildContext context) => FormPage.instant(
    title: 'LED resistor',
    children: (context) => [
      CalcResult<LedResistor>(
        key: const ValueKey('calc-led-result'),
        outcome: checked(_inputs, _solve),
        ok: (r) => OmniHeroCard(
          title: formatOhms(r.standard),
          subtitle:
              'Exact ${formatOhms(r.exact)}. The next common value up '
              'gives ${formatSi(r.amps, 'A')}',
          footer: r.rating == null
              ? 'It turns ${formatSi(r.watts, 'W')} into heat, too much for '
                    'one resistor. Use fewer LEDs or a current driver.'
              : 'It turns ${formatSi(r.watts, 'W')} into heat. A '
                    '${r.rating!.label} resistor or bigger is fine.',
        ),
      ),
      CalcField(
        key: const ValueKey('calc-led-supply'),
        label: 'Supply (V)',
        hint: '5',
        controller: _supply.controller,
        onChanged: (_) => setState(() {}),
      ),
      CalcField(
        key: const ValueKey('calc-led-forward'),
        label: 'LED voltage (V)',
        hint: '2',
        helper: 'About 2 V for red, 3 V for blue or white',
        controller: _forward.controller,
        onChanged: (_) => setState(() {}),
      ),
      CalcField(
        key: const ValueKey('calc-led-current'),
        label: 'Current (mA)',
        hint: '20',
        controller: _current.controller,
        onChanged: (_) => setState(() {}),
      ),
      CalcField(
        key: const ValueKey('calc-led-count'),
        label: 'LEDs in a row',
        hint: '1',
        helper: 'LEDs wired one after the other on one resistor',
        controller: _count.controller,
        onChanged: (_) => setState(() {}),
      ),
    ],
  );
}
