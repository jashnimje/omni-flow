import 'package:flutter/material.dart';

import '../../../tools/calc/calc.dart';
import '../../design/design.dart';
import 'calc_parts.dart';

/// The three ways in to a resistor's value.
enum _Mode { colours, value, smd }

/// Reads a resistor's colour bands, finds the bands for a value, and
/// reads the code printed on a surface-mount resistor.
class ResistorPage extends StatefulWidget {
  const ResistorPage({super.key});

  @override
  State<ResistorPage> createState() => _ResistorPageState();
}

class _ResistorPageState extends State<ResistorPage> {
  _Mode _mode = _Mode.colours;
  int _count = 4;
  final _bands = {
    4: [BandColour.brown, BandColour.black, BandColour.red, BandColour.gold],
    5: [
      BandColour.brown,
      BandColour.black,
      BandColour.black,
      BandColour.brown,
      BandColour.brown,
    ],
    6: [
      BandColour.brown,
      BandColour.black,
      BandColour.black,
      BandColour.brown,
      BandColour.brown,
      BandColour.brown,
    ],
  };

  int _valueCount = 4;
  final _tolerance = {4: BandColour.gold, 5: BandColour.brown};
  final _value = CalcInput('The resistance', parse: parseOhms);
  final _smd = TextEditingController();

  @override
  void dispose() {
    _value.dispose();
    _smd.dispose();
    super.dispose();
  }

  Future<BandColour?> _pick(String title, BandRole role, BandColour now) =>
      showPickerSheet<BandColour>(
        context,
        title: title,
        selected: now,
        searchFrom: 20,
        sections: [
          PickerSection([
            for (final c in BandColour.forRole(role))
              PickerItem(
                key: ValueKey('calc-colour-${c.name}'),
                value: c,
                title: c.label,
                subtitle: c.meaning(role),
              ),
          ]),
        ],
      );

  Future<void> _pickBand(int i) async {
    final role = bandRoles(_count)[i];
    final picked = await _pick(_bandTitle(_count, i), role, _bands[_count]![i]);
    if (picked == null || !mounted) return;
    setState(() => _bands[_count]![i] = picked);
  }

  Future<void> _pickTolerance() async {
    final picked = await _pick(
      'Tolerance',
      BandRole.tolerance,
      _tolerance[_valueCount]!,
    );
    if (picked == null || !mounted) return;
    setState(() => _tolerance[_valueCount] = picked);
  }

  @override
  Widget build(BuildContext context) => FormPage.instant(
    title: 'Resistor colour codes',
    children: (context) => [
      OmniSegmented<_Mode>(
        key: const ValueKey('calc-resistor-mode'),
        segments: const [
          OmniSegment(
            _Mode.colours,
            'Read colours',
            key: ValueKey('calc-resistor-mode-colours'),
          ),
          OmniSegment(
            _Mode.value,
            'Find colours',
            key: ValueKey('calc-resistor-mode-value'),
          ),
          OmniSegment(
            _Mode.smd,
            'SMD code',
            key: ValueKey('calc-resistor-mode-smd'),
          ),
        ],
        selected: _mode,
        onChanged: (m) => setState(() => _mode = m),
      ),
      ...switch (_mode) {
        _Mode.colours => _readColours(),
        _Mode.value => _findColours(),
        _Mode.smd => _readSmd(),
      },
    ],
  );

  List<Widget> _readColours() {
    final bands = _bands[_count]!;
    final roles = bandRoles(_count);
    return [
      CalcResult<ResistorReading>(
        key: const ValueKey('calc-resistor-result'),
        outcome: readBands(bands),
        ok: (r) => OmniHeroCard(
          title: r.value,
          subtitle: r.detail,
          child: ResistorPicture(bands),
        ),
      ),
      OmniSegmented<int>(
        key: const ValueKey('calc-resistor-bands'),
        segments: [
          for (final n in const [4, 5, 6])
            OmniSegment(n, '$n bands', key: ValueKey('calc-resistor-bands-$n')),
        ],
        selected: _count,
        onChanged: (n) => setState(() => _count = n),
      ),
      const OmniSectionHeader('Bands, left to right'),
      const CalcHint(
        'Hold it with the gap, or the gold or silver band, on the right.',
      ),
      for (var i = 0; i < bands.length; i++)
        OmniListRow(
          key: ValueKey('calc-resistor-band-$i'),
          leading: BandSwatch(bands[i]),
          title: _bandTitle(_count, i),
          subtitle: '${bands[i].label}, ${bands[i].meaning(roles[i])}',
          chevron: true,
          divider: i < bands.length - 1,
          onTap: () => _pickBand(i),
        ),
    ];
  }

  List<Widget> _findColours() {
    final outcome = checked(
      [_value],
      () => bandsFor(
        _value.value,
        count: _valueCount,
        tolerance: _tolerance[_valueCount],
      ),
    );
    final tolerance = _tolerance[_valueCount]!;
    return [
      CalcResult<ResistorBands>(
        key: const ValueKey('calc-resistor-result'),
        outcome: outcome,
        ok: (b) => OmniHeroCard(
          title: formatOhms(b.ohms, digits: 4),
          subtitle: b.names,
          footer: b.exact
              ? null
              : 'Rounded to ${_valueCount == 4 ? 'two' : 'three'} digits, '
                    'the most $_valueCount bands hold',
          child: ResistorPicture(b.bands),
        ),
      ),
      CalcField(
        key: const ValueKey('calc-resistor-value'),
        label: 'Resistance (Ω)',
        hint: '4700',
        controller: _value.controller,
        onChanged: (_) => setState(() {}),
      ),
      OmniSegmented<int>(
        key: const ValueKey('calc-resistor-value-bands'),
        segments: [
          for (final n in const [4, 5])
            OmniSegment(
              n,
              '$n bands',
              key: ValueKey('calc-resistor-value-bands-$n'),
            ),
        ],
        selected: _valueCount,
        onChanged: (n) => setState(() => _valueCount = n),
      ),
      OmniListRow(
        key: const ValueKey('calc-resistor-tolerance'),
        leading: BandSwatch(tolerance),
        title: 'Tolerance',
        subtitle:
            '${tolerance.label}, ${tolerance.meaning(BandRole.tolerance)}',
        chevron: true,
        divider: false,
        onTap: _pickTolerance,
      ),
    ];
  }

  List<Widget> _readSmd() => [
    CalcResult<SmdReading>(
      key: const ValueKey('calc-resistor-result'),
      outcome: readSmdCode(_smd.text),
      ok: (s) => OmniHeroCard(
        title: s.value,
        subtitle: s.tolerance == null
            ? s.kind
            : '${s.kind}, usually ${toleranceLabel(s.tolerance!)}',
      ),
    ),
    CalcField(
      key: const ValueKey('calc-resistor-smd'),
      label: 'Code on the part',
      hint: '472, 4701 or 01C',
      text: true,
      controller: _smd,
      onChanged: (_) => setState(() {}),
    ),
    const CalcHint(
      'Three or four digits are the value then the number of zeros. '
      'R marks the point. Two digits and a letter are an EIA-96 code.',
    ),
  ];
}

/// "1st digit", "Multiplier", "Tolerance", "Temperature drift".
String _bandTitle(int count, int i) {
  final role = bandRoles(count)[i];
  if (role != BandRole.digit) return role.label;
  return const ['1st digit', '2nd digit', '3rd digit'][i];
}

/// One band's colour in a rounded square, with a cross for no band.
class BandSwatch extends StatelessWidget {
  const BandSwatch(this.colour, {super.key, this.size = 40});

  final BandColour colour;
  final double size;

  @override
  Widget build(BuildContext context) {
    final palette = OmniPalette.of(context);
    final swatch = colour.swatch;
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: swatch == null ? null : Color(swatch),
          borderRadius: BorderRadius.circular(OmniRadii.iconBox),
          border: Border.all(color: palette.muted),
        ),
        child: swatch == null
            ? Icon(OmniIcons.close, size: 20, color: palette.muted)
            : null,
      ),
    );
  }
}

/// The bands drawn as stripes, in order, as they sit on the resistor.
class ResistorPicture extends StatelessWidget {
  const ResistorPicture(this.bands, {super.key});

  final List<BandColour> bands;

  @override
  Widget build(BuildContext context) {
    final palette = OmniPalette.of(context);
    return ExcludeSemantics(
      child: Container(
        key: const ValueKey('calc-resistor-picture'),
        height: 48,
        margin: const EdgeInsets.only(top: OmniSpace.md),
        padding: const EdgeInsets.symmetric(
          horizontal: OmniSpace.xl,
          vertical: OmniSpace.xs,
        ),
        decoration: BoxDecoration(
          color: palette.raised,
          borderRadius: BorderRadius.circular(OmniRadii.field),
          border: Border.all(color: palette.line),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < bands.length; i++) ...[
              if (i == bands.length - 1) const Spacer(),
              Container(
                width: OmniSpace.md,
                margin: const EdgeInsets.symmetric(horizontal: OmniSpace.xs),
                decoration: BoxDecoration(
                  color: bands[i].swatch == null
                      ? null
                      : Color(bands[i].swatch!),
                  border: bands[i].swatch == null
                      ? Border.all(color: palette.muted)
                      : null,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
