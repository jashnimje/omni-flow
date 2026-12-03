import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omniflow_app/ui/theme.dart';
import 'package:omniflow_app/ui/tools/calc/battery_page.dart';
import 'package:omniflow_app/ui/tools/calc/calculators_page.dart';
import 'package:omniflow_app/ui/tools/calc/capacitor_page.dart';
import 'package:omniflow_app/ui/tools/calc/divider_page.dart';
import 'package:omniflow_app/ui/tools/calc/led_page.dart';
import 'package:omniflow_app/ui/tools/calc/ohms_law_page.dart';
import 'package:omniflow_app/ui/tools/calc/resistor_page.dart';

/// A tall phone, so every field of a calculator is laid out at once.
Future<void> _pump(WidgetTester tester, Widget page) async {
  tester.view.physicalSize = const Size(412, 1600) * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(theme: omniTheme(), home: page));
  await tester.pumpAndSettle();
}

Future<void> _type(WidgetTester tester, String key, String text) async {
  await tester.enterText(find.byKey(ValueKey(key)), text);
  await tester.pump();
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
}

/// [text] inside the result card [key].
Finder _result(String key, String text) =>
    find.descendant(of: find.byKey(ValueKey(key)), matching: find.text(text));

Future<void> _pickBand(WidgetTester tester, int band, String colour) async {
  await _tap(tester, 'calc-resistor-band-$band');
  await _tap(tester, 'calc-colour-$colour');
}

void main() {
  testWidgets('the list opens each calculator', (tester) async {
    await _pump(tester, const CalculatorsPage());
    final pages = {
      'resistor': ResistorPage,
      'ohm': OhmsLawPage,
      'led': LedResistorPage,
      'divider': VoltageDividerPage,
      'capacitor': CapacitorCodePage,
      'battery': BatteryLifePage,
    };
    expect(find.text('Resistor colour codes'), findsOneWidget);
    expect(find.text('How long a battery runs a board'), findsOneWidget);
    for (final MapEntry(key: id, value: type) in pages.entries) {
      await _tap(tester, 'calc-open-$id');
      expect(find.byType(type), findsOneWidget, reason: id);
      Navigator.of(tester.element(find.byType(type))).pop();
      await tester.pumpAndSettle();
      expect(find.byType(type), findsNothing, reason: id);
    }
  });

  group('resistor', () {
    const result = 'calc-resistor-result';

    testWidgets('reads 4, 5 and 6 bands picked from the sheet', (tester) async {
      await _pump(tester, const ResistorPage());
      expect(_result(result, '1 kΩ'), findsOneWidget);
      expect(_result(result, '±5%'), findsOneWidget);
      expect(find.byKey(const ValueKey('calc-resistor-picture')), findsOne);

      await _pickBand(tester, 2, 'orange');
      expect(_result(result, '10 kΩ'), findsOneWidget);
      expect(find.text('Orange, ×1k'), findsOneWidget);

      await _tap(tester, 'calc-resistor-bands-5');
      await _pickBand(tester, 0, 'yellow');
      await _pickBand(tester, 1, 'violet');
      expect(_result(result, '4.7 kΩ'), findsOneWidget);
      expect(_result(result, '±1%'), findsOneWidget);

      await _tap(tester, 'calc-resistor-bands-6');
      await _pickBand(tester, 5, 'red');
      expect(_result(result, '±1%, 50 ppm/K'), findsOneWidget);
    });

    testWidgets('finds the bands for a value', (tester) async {
      await _pump(tester, const ResistorPage());
      await _tap(tester, 'calc-resistor-mode-value');
      expect(_result(result, 'Enter the resistance'), findsOneWidget);
      await _type(tester, 'calc-resistor-value', '4700');
      expect(_result(result, 'Yellow, violet, red, gold'), findsOneWidget);
      await _tap(tester, 'calc-resistor-value-bands-5');
      expect(
        _result(result, 'Yellow, violet, black, brown, brown'),
        findsOneWidget,
      );
      await _tap(tester, 'calc-resistor-tolerance');
      await _tap(tester, 'calc-colour-red');
      expect(
        _result(result, 'Yellow, violet, black, brown, red'),
        findsOneWidget,
      );
      await _type(tester, 'calc-resistor-value', 'abc');
      expect(_result(result, 'The resistance is not a number'), findsOne);
    });

    testWidgets('reads SMD codes', (tester) async {
      await _pump(tester, const ResistorPage());
      await _tap(tester, 'calc-resistor-mode-smd');
      await _type(tester, 'calc-resistor-smd', '472');
      expect(_result(result, '4.7 kΩ'), findsOneWidget);
      expect(_result(result, '3 digit code, usually ±5%'), findsOneWidget);
      await _type(tester, 'calc-resistor-smd', '01C');
      expect(_result(result, '10 kΩ'), findsOneWidget);
      await _type(tester, 'calc-resistor-smd', '97A');
      expect(
        _result(result, 'Try a code like 472, 4701 or 01C'),
        findsOneWidget,
      );
    });
  });

  testWidgets('Ohm\'s law works out the other two', (tester) async {
    const result = 'calc-ohm-result';
    await _pump(tester, const OhmsLawPage());
    expect(_result(result, 'Enter any two of the four values'), findsOne);
    await _type(tester, 'calc-ohm-volts', '12');
    await _type(tester, 'calc-ohm-ohms', '100');
    expect(_result(result, 'Current 120 mA'), findsOneWidget);
    expect(_result(result, 'Power 1.44 W'), findsOneWidget);
    await _type(tester, 'calc-ohm-watts', '2');
    expect(
      _result(
        result,
        'Enter only two values. Clear the others to work them out',
      ),
      findsOneWidget,
    );
    await _tap(tester, 'calc-ohm-clear');
    expect(_result(result, 'Enter any two of the four values'), findsOne);
  });

  testWidgets('LED resistor gives the value, heat and rating', (tester) async {
    const result = 'calc-led-result';
    await _pump(tester, const LedResistorPage());
    expect(_result(result, 'Enter the supply voltage'), findsOneWidget);
    await _type(tester, 'calc-led-supply', '5');
    await _type(tester, 'calc-led-forward', '2');
    await _type(tester, 'calc-led-current', '20');
    expect(_result(result, '150 Ω'), findsOneWidget);
    expect(
      _result(result, 'Exact 150 Ω. The next common value up gives 20 mA'),
      findsOneWidget,
    );
    expect(
      _result(
        result,
        'It turns 60 mW into heat. A 1/8 W resistor or bigger is fine.',
      ),
      findsOneWidget,
    );
    await _type(tester, 'calc-led-current', '15');
    expect(_result(result, '220 Ω'), findsOneWidget);
    await _type(tester, 'calc-led-supply', '3');
    await _type(tester, 'calc-led-forward', '3.2');
    expect(
      _result(result, 'The supply is lower than the LED needs'),
      findsOneWidget,
    );
  });

  testWidgets('voltage divider finds the output and R1', (tester) async {
    const result = 'calc-divider-result';
    await _pump(tester, const VoltageDividerPage());
    await _type(tester, 'calc-divider-vin', '12');
    await _type(tester, 'calc-divider-r1', '10000');
    await _type(tester, 'calc-divider-r2', '10k');
    expect(_result(result, '6 V'), findsOneWidget);

    await _tap(tester, 'calc-divider-mode-r1');
    await _type(tester, 'calc-divider-vout', '4');
    expect(_result(result, '20 kΩ'), findsOneWidget);
    expect(_result(result, 'Nearest E12: 22 kΩ gives 3.75 V'), findsOne);
    expect(_result(result, 'Nearest E24: 20 kΩ gives 4 V'), findsOne);
    await _type(tester, 'calc-divider-vout', '13');
    expect(
      _result(result, 'The output must be lower than the input'),
      findsOneWidget,
    );
  });

  testWidgets('capacitor codes read and are found', (tester) async {
    const result = 'calc-cap-result';
    await _pump(tester, const CapacitorCodePage());
    await _type(tester, 'calc-cap-code', '104');
    expect(_result(result, '100 nF'), findsOneWidget);
    expect(_result(result, '100000 pF, 100 nF, 0.1 µF'), findsOneWidget);
    await _type(tester, 'calc-cap-code', '4n7');
    expect(_result(result, '4.7 nF'), findsOneWidget);
    await _type(tester, 'calc-cap-code', '104K');
    expect(_result(result, 'Tolerance ±10%'), findsOneWidget);

    await _tap(tester, 'calc-cap-mode-find');
    await _type(tester, 'calc-cap-value', '0.1u');
    expect(_result(result, '104'), findsOneWidget);
    expect(_result(result, 'Stands for 100 nF'), findsOneWidget);
    await _type(tester, 'calc-cap-value', 'big');
    expect(_result(result, 'Try a value like 100n, 0.1u or 4700'), findsOne);
  });

  testWidgets('battery life in days and hours', (tester) async {
    const result = 'calc-battery-result';
    await _pump(tester, const BatteryLifePage());
    expect(_result(result, 'Enter the battery capacity'), findsOneWidget);
    await _type(tester, 'calc-battery-capacity', '2000');
    await _type(tester, 'calc-battery-awake', '20');
    await _type(tester, 'calc-battery-sleep', '10');
    await _type(tester, 'calc-battery-awake-seconds', '2');
    await _type(tester, 'calc-battery-cycle', '60');
    await _type(tester, 'calc-battery-margin', '20');
    expect(_result(result, '98.6 days'), findsOneWidget);
    expect(_result(result, '2366 hours'), findsOneWidget);
    expect(_result(result, 'Average current 676 µA'), findsOneWidget);
    await _type(tester, 'calc-battery-awake-seconds', '70');
    expect(
      _result(result, 'The time awake cannot be longer than the cycle'),
      findsOneWidget,
    );
  });

  testWidgets('a calculator holds at 200 % text with no overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 1600) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: omniTheme(),
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: const ResistorPage(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await _tap(tester, 'calc-resistor-bands-6');
    expect(tester.takeException(), isNull);
  });
}
