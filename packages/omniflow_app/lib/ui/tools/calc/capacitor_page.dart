import 'package:flutter/material.dart';

import '../../../tools/calc/calc.dart';
import '../../design/design.dart';
import 'calc_parts.dart';

/// Which way the capacitor code goes.
enum _Way { read, find }

/// Reads the code or value printed on a capacitor, or finds the 3 digit
/// code for a value.
class CapacitorCodePage extends StatefulWidget {
  const CapacitorCodePage({super.key});

  @override
  State<CapacitorCodePage> createState() => _CapacitorCodePageState();
}

class _CapacitorCodePageState extends State<CapacitorCodePage> {
  _Way _way = _Way.read;
  final _code = TextEditingController();
  final _value = TextEditingController();

  @override
  void dispose() {
    _code.dispose();
    _value.dispose();
    super.dispose();
  }

  CalcOutcome<CapacitorCode> _findCode() {
    final pf = parseCapacitance(_value.text);
    if (pf == null && _value.text.trim().isNotEmpty) {
      return const CalcOutcome.problem('Try a value like 100n, 0.1u or 4700');
    }
    return capacitorCode(pf);
  }

  @override
  Widget build(BuildContext context) => FormPage.instant(
    title: 'Capacitor codes',
    children: (context) => [
      OmniSegmented<_Way>(
        key: const ValueKey('calc-cap-mode'),
        segments: const [
          OmniSegment(
            _Way.read,
            'Read a code',
            key: ValueKey('calc-cap-mode-read'),
          ),
          OmniSegment(
            _Way.find,
            'Find the code',
            key: ValueKey('calc-cap-mode-find'),
          ),
        ],
        selected: _way,
        onChanged: (w) => setState(() => _way = w),
      ),
      if (_way == _Way.read) ...[
        CalcResult<CapacitorReading>(
          key: const ValueKey('calc-cap-result'),
          outcome: readCapacitor(_code.text),
          ok: (c) => OmniHeroCard(
            title: c.value,
            subtitle: c.inEachUnit.join(', '),
            footer: c.tolerance == null ? null : 'Tolerance ${c.tolerance}',
          ),
        ),
        CalcField(
          key: const ValueKey('calc-cap-code'),
          label: 'Code or value on the part',
          hint: '104, 4n7 or 2u2',
          text: true,
          controller: _code,
          onChanged: (_) => setState(() {}),
        ),
        const CalcHint(
          'Three digits are two digits then the number of zeros, in pF. '
          'In 4n7 the n marks the point: 4.7 nF.',
        ),
      ] else ...[
        CalcResult<CapacitorCode>(
          key: const ValueKey('calc-cap-result'),
          outcome: _findCode(),
          ok: (c) => OmniHeroCard(
            title: c.code,
            subtitle: c.exact
                ? 'Stands for ${c.value}'
                : 'Stands for ${c.value}, the nearest a code can say',
          ),
        ),
        CalcField(
          key: const ValueKey('calc-cap-value'),
          label: 'Capacitance (pF, or add n or u)',
          hint: '100n, 0.1u or 4700',
          text: true,
          controller: _value,
          onChanged: (_) => setState(() {}),
        ),
      ],
    ],
  );
}
