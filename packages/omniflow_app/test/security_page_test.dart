import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omniflow_app/ui/settings/security_page.dart';
import 'package:omniflow_app/ui/settings/settings_screen.dart';
import 'package:omniflow_app/ui/shell/links.dart';

import 'automations_fixtures.dart' show tapKey;
import 'fake_engine.dart';
import 'screen_harness.dart';

Map<String, Object?> _status({
  String state = 'disarmed',
  String words = 'Off',
  String? mode,
  String? until,
  String? trippedBy,
  List<Map<String, Object?>> sensors = const [],
  List<String> sirens = const [],
}) => {
  'ok': true,
  'house': 'home',
  'state': state,
  'words': words,
  'mode': mode,
  'until': ?until,
  'trippedBy': trippedBy,
  'settings': {
    'sensors': sensors,
    'entryDelaySeconds': 30,
    'exitDelaySeconds': 60,
    'sirens': sirens,
    'notify': true,
  },
  'sensorChoices': [
    {
      'ref': 'hall.occupancy',
      'thing': 'hall',
      'name': 'Hall sensor',
      'key': 'occupancy',
      'label': 'Motion',
      'kind': 'motion',
      'trips': true,
    },
    {
      'ref': 'front.contact',
      'thing': 'front',
      'name': 'Front door',
      'key': 'contact',
      'label': 'Contact (closed)',
      'kind': 'door',
      'trips': false,
    },
  ],
  'sirenChoices': [
    {
      'ref': 'plug.power',
      'thing': 'plug',
      'name': 'Hall plug',
      'label': 'Power',
    },
  ],
};

const _chosen = [
  {
    'ref': 'hall.occupancy',
    'trips': true,
    'away': true,
    'home': false,
    'instant': false,
  },
];

void main() {
  late FakeEngine engine;

  setUp(() => engine = FakeEngine());

  testWidgets('not set up: the arm buttons wait for a sensor, and settings '
      'are behind a closed section', (tester) async {
    engine.answers['security.get'] = _status();
    await pumpScreen(tester, engine, const SecurityPage());
    expect(find.text('Off'), findsOneWidget);
    expect(find.byKey(const ValueKey('security-not-set-up')), findsOneWidget);
    await tapKey(tester, 'security-arm-away');
    expect(engine.calls.where((c) => c.$1 == 'security.arm'), isEmpty);
    // Closed: the sensors are not shown until it opens.
    expect(find.text('Hall sensor'), findsNothing);
    await tapKey(tester, 'security-settings');
    expect(find.text('Hall sensor'), findsOneWidget);
    expect(find.text('Doors and windows'), findsOneWidget);
    expect(find.text('Motion'), findsWidgets);
  });

  testWidgets('choosing a sensor saves it, a door counting at home too, '
      'and a siren is a switch', (tester) async {
    engine.answers['security.get'] = _status();
    await pumpScreen(tester, engine, const SecurityPage());
    await tapKey(tester, 'security-settings');
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('security-sensor-front.contact')),
        matching: find.byType(Switch),
      ),
    );
    await tester.pumpAndSettle();
    final set = engine.calls.lastWhere((c) => c.$1 == 'security.set').$2;
    expect(set['sensors'], [
      {
        'ref': 'front.contact',
        'trips': false,
        'away': true,
        'home': true,
        'instant': false,
      },
    ]);
    await tester.ensureVisible(
      find.byKey(const ValueKey('security-siren-plug.power')),
    );
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('security-siren-plug.power')),
        matching: find.byType(Switch),
      ),
    );
    await tester.pumpAndSettle();
    expect(engine.calls.lastWhere((c) => c.$1 == 'security.set').$2['sirens'], [
      'plug.power',
    ]);
  });

  testWidgets('set up: Arm away and Arm at home send the mode, and a chosen '
      'sensor opens its options', (tester) async {
    engine.answers['security.get'] = _status(sensors: _chosen);
    await pumpScreen(tester, engine, const SecurityPage());
    expect(find.byKey(const ValueKey('security-not-set-up')), findsNothing);
    await tapKey(tester, 'security-arm-away');
    expect(engine.calls.lastWhere((c) => c.$1 == 'security.arm').$2, {
      'mode': 'away',
    });
    await tapKey(tester, 'security-arm-home');
    expect(engine.calls.lastWhere((c) => c.$1 == 'security.arm').$2, {
      'mode': 'home',
    });
    await tapKey(tester, 'security-settings');
    expect(find.textContaining('Away only'), findsOneWidget);
    await tapKey(tester, 'security-sensor-hall.occupancy');
    expect(find.text('Sets the alarm off at once'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('security-sensor-instant')),
        matching: find.byType(Switch),
      ),
    );
    await tester.pumpAndSettle();
    final sensors =
        engine.calls.lastWhere((c) => c.$1 == 'security.set').$2['sensors']
            as List;
    expect((sensors.single as Map)['instant'], isTrue);
  });

  testWidgets('the entry delay counts down in front with Disarm first', (
    tester,
  ) async {
    final until = DateTime.now()
        .add(const Duration(seconds: 25))
        .toUtc()
        .toIso8601String();
    engine.answers['security.get'] = _status(
      state: 'entry_delay',
      words: 'Someone came in. Disarm now',
      mode: 'away',
      until: until,
      trippedBy: 'hall.occupancy',
      sensors: _chosen,
    );
    await pumpScreen(tester, engine, const SecurityPage(), settle: false);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Someone came in. Disarm now'), findsOneWidget);
    expect(find.textContaining('The alarm goes off in 2'), findsOneWidget);
    expect(find.textContaining('Hall sensor, motion'), findsOneWidget);
    final disarm = tester.getTopLeft(
      find.byKey(const ValueKey('security-disarm')),
    );
    final away = tester.getTopLeft(
      find.byKey(const ValueKey('security-arm-away')),
    );
    expect(disarm.dy, lessThan(away.dy));
    await tester.tap(find.byKey(const ValueKey('security-disarm')));
    await tester.pump(const Duration(milliseconds: 500));
    expect(engine.calls.map((c) => c.$1), contains('security.disarm'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the auto-arm automation is offered and added from its '
      'template', (tester) async {
    engine.answers['security.get'] = _status(sensors: _chosen);
    engine.answers['automation.templates'] = {
      'ok': true,
      'templates': [
        {
          'id': 'security_arm_when_away',
          'spec': {
            'name': SecurityPage.autoArmName,
            'when': [
              {'people': 'last_leaves'},
            ],
            'then': [
              {'do': 'security.arm_away'},
            ],
          },
        },
      ],
    };
    await pumpScreen(tester, engine, const SecurityPage());
    await tapKey(tester, 'security-automations');
    await tapKey(tester, 'security-auto-arm');
    final save = engine.calls.lastWhere((c) => c.$1 == 'automation.save').$2;
    expect((save['spec'] as Map)['name'], SecurityPage.autoArmName);
    expect(save['trusted'], isTrue);
  });

  testWidgets('Settings has a Security setup row that says the state', (
    tester,
  ) async {
    engine.answers['security.get'] = _status(
      state: 'armed_away',
      words: 'Armed, away',
      mode: 'away',
      sensors: _chosen,
    );
    await pumpScreen(tester, engine, const SettingsScreen());
    expect(find.byKey(const ValueKey('settings-security')), findsOneWidget);
    expect(find.text('Armed, away'), findsOneWidget);
    expect(settingsPlaces.map((p) => p.title), contains('Security setup'));
  });

  testWidgets('holds at 200% text', (tester) async {
    engine.answers['security.get'] = _status(sensors: _chosen);
    await pumpScreen(
      tester,
      engine,
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(2)),
        child: const SecurityPage(),
      ),
      size: const Size(1080, 2400),
    );
    expect(tester.takeException(), isNull);
    await tapKey(tester, 'security-settings');
    expect(tester.takeException(), isNull);
  });

  test('the alarm notification opens the security page', () {
    expect(ShellLink.parse('/settings/security'), const SecurityLink());
    expect(
      ShellLink.parse('omniflow://open${const SecurityLink().location}'),
      const SecurityLink(),
    );
  });
}
