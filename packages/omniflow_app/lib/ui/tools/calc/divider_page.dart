import 'package:flutter/material.dart';

import '../../../tools/calc/calc.dart';
import '../../design/design.dart';
import 'calc_parts.dart';

/// What the divider works out.
enum _Find { vout, r1 }

/// Two resistors in series: the voltage between them, or the top one to
/// pick for the voltage wanted.
class VoltageDividerPage extends StatefulWidget {
  const VoltageDividerPage({super.key});

  @override
  State<VoltageDividerPage> createState() => _VoltageDividerPageState();
}

class _VoltageDividerPageState extends State<VoltageDividerPage> {
  _Find _find = _Find.vout;
  final _vin = CalcInput('The input voltage');
  final _r1 = CalcInput('The top resistor', parse: parseOhms);
  final _r2 = CalcInput('The bottom resistor', parse: parseOhms);
  final _vout = CalcInput('The output voltage');

  @override
  void dispose() {
    for (final i in [_vin, _r1, _r2, _vout]) {
      i.dispose();
    }
    super.dispose();
  }

  void _changed(String _) => setState(() {});

  @override
  Widget build(BuildContext context) => FormPage.instant(
    title: 'Voltage divider',
    children: (context) => [
      OmniSegmented<_Find>(
        key: const ValueKey('calc-divider-mode'),
        segments: const [
          OmniSegment(
            _Find.vout,
            'Find the output',
            key: ValueKey('calc-divider-mode-vout'),
          ),
          OmniSegment(
            _Find.r1,
            'Find R1',
            key: ValueKey('calc-divider-mode-r1'),
          ),
        ],
        selected: _find,
        onChanged: (f) => setState(() => _find = f),
      ),
      if (_find == _Find.vout)
        CalcResult<double>(
          key: const ValueKey('calc-divider-result'),
          outcome: checked(
            [_vin, _r1, _r2],
            () =>
                solveDividerOut(vin: _vin.value, r1: _r1.value, r2: _r2.value),
          ),
          ok: (v) => OmniHeroCard(
            title: formatSi(v, 'V'),
            subtitle: 'Across R2, the bottom resistor',
            footer:
                'Draws ${formatSi(_vin.value! / (_r1.value! + _r2.value!), 'A')} '
                'from the input',
          ),
        )
      else
        CalcResult<DividerR1>(
          key: const ValueKey('calc-divider-result'),
          outcome: checked(
            [_vin, _vout, _r2],
            () => solveDividerR1(
              vin: _vin.value,
              vout: _vout.value,
              r2: _r2.value,
            ),
          ),
          ok: (r) => OmniHeroCard(
            title: formatOhms(r.exact),
            subtitle: _pickLine(r.e12),
            footer: _pickLine(r.e24),
          ),
        ),
      const CalcHint('R1 is the top resistor, from the input. R2 goes to 0 V.'),
      CalcField(
        key: const ValueKey('calc-divider-vin'),
        label: 'Input (V)',
        controller: _vin.controller,
        onChanged: _changed,
      ),
      if (_find == _Find.vout)
        CalcField(
          key: const ValueKey('calc-divider-r1'),
          label: 'R1, top (Ω)',
          hint: '10000',
          controller: _r1.controller,
          onChanged: _changed,
        )
      else
        CalcField(
          key: const ValueKey('calc-divider-vout'),
          label: 'Output wanted (V)',
          controller: _vout.controller,
          onChanged: _changed,
        ),
      CalcField(
        key: const ValueKey('calc-divider-r2'),
        label: 'R2, bottom (Ω)',
        hint: '10000',
        controller: _r2.controller,
        onChanged: _changed,
      ),
    ],
  );
}

/// "Nearest E12: 27 kΩ gives 3.24 V".
String _pickLine(DividerPick p) =>
    'Nearest ${p.series.label}: ${formatOhms(p.ohms)} gives '
    '${formatSi(p.vout, 'V')}';
