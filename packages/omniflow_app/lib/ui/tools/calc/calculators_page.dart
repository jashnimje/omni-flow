import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../design/design.dart';
import 'battery_page.dart';
import 'capacitor_page.dart';
import 'divider_page.dart';
import 'led_page.dart';
import 'ohms_law_page.dart';
import 'resistor_page.dart';

/// One calculator on the list.
class _Calculator {
  const _Calculator(this.id, this.icon, this.title, this.subtitle, this.page);

  /// The row's key is `calc-open-<id>`.
  final String id;
  final IconData icon;
  final String title;
  final String subtitle;
  final WidgetBuilder page;
}

final _calculators = [
  _Calculator(
    'resistor',
    Symbols.view_week_rounded,
    'Resistor colour codes',
    'Bands to value, value to bands, SMD',
    (_) => const ResistorPage(),
  ),
  _Calculator(
    'ohm',
    Symbols.electric_bolt_rounded,
    'Ohm\'s law',
    'Volts, amps, ohms or watts from two',
    (_) => const OhmsLawPage(),
  ),
  _Calculator(
    'led',
    OmniIcons.light,
    'LED resistor',
    'The resistor an LED needs',
    (_) => const LedResistorPage(),
  ),
  _Calculator(
    'divider',
    OmniIcons.branch,
    'Voltage divider',
    'The output, or the resistor to pick',
    (_) => const VoltageDividerPage(),
  ),
  _Calculator(
    'capacitor',
    Symbols.settings_input_component_rounded,
    'Capacitor codes',
    'Read 104 or 4n7, or find a code',
    (_) => const CapacitorCodePage(),
  ),
  _Calculator(
    'battery',
    Symbols.battery_full_rounded,
    'Battery life',
    'How long a battery runs a board',
    (_) => const BatteryLifePage(),
  ),
];

/// The electronics calculators, each opening its own page.
class CalculatorsPage extends StatelessWidget {
  const CalculatorsPage({super.key});

  @override
  Widget build(BuildContext context) => ListPage(
    title: 'Calculators',
    children: (context) => [
      for (final (i, c) in _calculators.indexed)
        OmniListRow(
          key: ValueKey('calc-open-${c.id}'),
          icon: c.icon,
          title: c.title,
          subtitle: c.subtitle,
          chevron: true,
          divider: i < _calculators.length - 1,
          onTap: () => OmniContainerRoute.open<void>(context, builder: c.page),
        ),
    ],
  );
}
