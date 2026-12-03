import 'package:flutter/material.dart';

import '../../../tools/calc/calc.dart';
import '../../design/design.dart';
import 'calc_parts.dart';

/// Voltage, current, resistance and power: any two give the other two.
class OhmsLawPage extends StatefulWidget {
  const OhmsLawPage({super.key});

  @override
  State<OhmsLawPage> createState() => _OhmsLawPageState();
}

class _OhmsLawPageState extends State<OhmsLawPage> {
  final _volts = CalcInput('The voltage');
  final _amps = CalcInput('The current');
  final _ohms = CalcInput('The resistance', parse: parseOhms);
  final _watts = CalcInput('The power');

  List<CalcInput> get _inputs => [_volts, _amps, _ohms, _watts];

  @override
  void dispose() {
    for (final i in _inputs) {
      i.dispose();
    }
    super.dispose();
  }

  void _clear() => setState(() {
    for (final i in _inputs) {
      i.controller.clear();
    }
  });

  @override
  Widget build(BuildContext context) {
    final outcome = checked(
      _inputs,
      () => solveOhmsLaw(
        volts: _volts.value,
        amps: _amps.value,
        ohms: _ohms.value,
        watts: _watts.value,
      ),
    );
    return FormPage.instant(
      title: 'Ohm\'s law',
      actions: [
        OmniIconAction(
          key: const ValueKey('calc-ohm-clear'),
          icon: OmniIcons.retry,
          label: 'Clear all',
          onPressed: _clear,
        ),
      ],
      children: (context) => [
        CalcResult<OhmsLaw>(
          key: const ValueKey('calc-ohm-result'),
          outcome: outcome,
          ok: (o) {
            final worked = [
              if (_volts.isEmpty) 'Voltage ${formatSi(o.volts, 'V')}',
              if (_amps.isEmpty) 'Current ${formatSi(o.amps, 'A')}',
              if (_ohms.isEmpty) 'Resistance ${formatOhms(o.ohms)}',
              if (_watts.isEmpty) 'Power ${formatSi(o.watts, 'W')}',
            ];
            return OmniHeroCard(title: worked.first, subtitle: worked.last);
          },
        ),
        const CalcHint('Fill in any two. The other two are worked out.'),
        CalcField(
          key: const ValueKey('calc-ohm-volts'),
          label: 'Voltage (V)',
          controller: _volts.controller,
          onChanged: (_) => setState(() {}),
        ),
        CalcField(
          key: const ValueKey('calc-ohm-amps'),
          label: 'Current (A)',
          hint: '0.02 for 20 mA',
          controller: _amps.controller,
          onChanged: (_) => setState(() {}),
        ),
        CalcField(
          key: const ValueKey('calc-ohm-ohms'),
          label: 'Resistance (Ω)',
          controller: _ohms.controller,
          onChanged: (_) => setState(() {}),
        ),
        CalcField(
          key: const ValueKey('calc-ohm-watts'),
          label: 'Power (W)',
          controller: _watts.controller,
          onChanged: (_) => setState(() {}),
        ),
      ],
    );
  }
}
