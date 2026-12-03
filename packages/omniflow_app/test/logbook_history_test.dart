import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omniflow_app/api/engine_calls.dart' show DeviceView;
import 'package:omniflow_app/api/history_calls.dart';
import 'package:omniflow_app/ui/devices/history_chart_page.dart';
import 'package:omniflow_app/ui/home/energy_card.dart';
import 'package:omniflow_app/ui/home/logbook_page.dart';
import 'package:omniflow_app/ui/shell/links.dart';

import 'fake_engine.dart';
import 'screen_harness.dart';

/// The home logbook, a device key's history chart, and the energy cost
/// over days, weeks and months.
void main() {
  final now = DateTime.now();
  String at(Duration ago) => now.subtract(ago).toUtc().toIso8601String();

  Map<String, Object?> entry(
    String kind,
    String title,
    String text,
    Duration ago, {
    String? outcome,
  }) => {
    'at': at(ago),
    'kind': kind,
    'title': title,
    'text': text,
    'outcome': ?outcome,
  };

  group('Logbook', () {
    late FakeEngine engine;

    setUp(() {
      engine = FakeEngine();
      engine.answerers[HistoryCalls.logbookList] = (args) {
        final kinds = args['kinds'] as List?;
        final all = [
          entry('device', 'Desk lamp', 'Turned on by you', Duration.zero),
          entry(
            'automation',
            'Good night',
            'Did not finish',
            const Duration(minutes: 5),
            outcome: 'failed',
          ),
          entry('person', 'Asha', 'Got home', const Duration(minutes: 9)),
          entry(
            'mode',
            'House mode',
            'Changed to Night by you',
            const Duration(days: 1),
          ),
        ];
        final shown = [
          for (final e in all)
            if (kinds == null || kinds.contains(e['kind'])) e,
        ];
        if (args['before'] != null) {
          return {
            'ok': true,
            'entries': [
              entry(
                'device',
                'Desk lamp',
                'Turned off',
                const Duration(days: 3),
              ),
            ],
          };
        }
        return {
          'ok': true,
          'entries': shown,
          if (kinds == null)
            'next': {'before': at(const Duration(days: 1)), 'skip': 1},
        };
      };
    });

    testWidgets('shows one timeline by day in plain words, filters by kind, '
        'and reads earlier days', (tester) async {
      await pumpScreen(tester, engine, const LogbookPage());
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('Yesterday'), findsOneWidget);
      expect(find.text('Turned on by you'), findsOneWidget);
      expect(find.text('Got home'), findsOneWidget);
      expect(find.text('Changed to Night by you'), findsOneWidget);
      expect(find.text('Did not finish'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('logbook-earlier')));
      await tester.pumpAndSettle();
      expect(find.text('Turned off'), findsOneWidget);
      final earlier = engine.callsOf(HistoryCalls.logbookList).last.$2;
      expect(earlier['skip'], 1);

      await tester.ensureVisible(
        find.byKey(const ValueKey('logbook-filter-3')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('logbook-filter-3')));
      await tester.pumpAndSettle();
      expect(engine.callsOf(HistoryCalls.logbookList).last.$2['kinds'], [
        'person',
      ]);
      expect(find.text('Got home'), findsOneWidget);
      expect(find.text('Turned on by you'), findsNothing);
      expect(find.byKey(const ValueKey('logbook-earlier')), findsNothing);
    });

    testWidgets('says so when nothing happened yet', (tester) async {
      engine.answers[HistoryCalls.logbookList] = {'ok': true, 'entries': []};
      engine.answerers.remove(HistoryCalls.logbookList);
      await pumpScreen(tester, engine, const LogbookPage());
      expect(find.byKey(const ValueKey('logbook-empty')), findsOneWidget);
      expect(find.text('Nothing has happened yet'), findsOneWidget);
    });

    testWidgets('holds at twice the text size', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpScreen(
        tester,
        engine,
        const LogbookPage(),
        size: const Size(1236, 9000),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Got home'), findsOneWidget);
    });

    testWidgets('Home\'s Activity opens it with See everything', (
      tester,
    ) async {
      await pumpApp(tester, engine);
      await tester.tap(find.byKey(const ValueKey('home-activity')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('home-activity-logbook')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('logbook-page')), findsOneWidget);
      expect(find.text('Got home'), findsOneWidget);
    });

    test('day headings read today, yesterday and the date', () {
      final n = DateTime(2026, 12, 2, 10);
      expect(logbookDay(DateTime(2026, 12, 2, 1), now: n), 'Today');
      expect(logbookDay(DateTime(2026, 12, 1, 23), now: n), 'Yesterday');
      expect(logbookDay(DateTime(2026, 11, 30, 9), now: n), 'Mon 30 Nov');
    });

    test('opens by a link', () {
      expect(ShellLink.parse('omniflow://open/logbook'), const LogbookLink());
      expect(ShellLink.parse('/energy'), const EnergyLink());
      expect(
        ShellLink.parse('/device/desk_lamp/history/dimming'),
        const HistoryLink('desk_lamp', 'dimming'),
      );
      expect(
        const HistoryLink('desk_lamp', 'dimming').location,
        '/device/desk_lamp/history/dimming',
      );
    });
  });

  group('History chart', () {
    late FakeEngine engine;

    setUp(() {
      engine = FakeEngine();
      engine.answerers[HistoryCalls.historySeries] = (args) => {
        'ok': true,
        'id': args['id'],
        'key': args['key'],
        'bucket': args['bucket'],
        'label': 'Brightness',
        'unit': '%',
        'numeric': true,
        'points': [
          {
            'start': at(const Duration(hours: 5)),
            'samples': 3,
            'min': 10.0,
            'max': 40.0,
            'mean': 25.0,
            'last': 40,
          },
          {
            'start': at(const Duration(hours: 2)),
            'samples': 2,
            'min': 60.0,
            'max': 80.0,
            'mean': 70.0,
            'last': 60,
          },
        ],
        'latest': {'at': at(const Duration(hours: 2)), 'value': 60},
      };
    });

    testWidgets('draws the day, switches range, and says the newest, lowest '
        'and highest in words', (tester) async {
      await pumpScreen(
        tester,
        engine,
        const HistoryChartPage(deviceId: 'desk_lamp', stateKey: 'dimming'),
      );
      expect(find.byKey(const ValueKey('chart')), findsOneWidget);
      expect(find.byType(CustomPaint), findsWidgets);
      expect(find.text('60%'), findsWidgets);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('chart-lowest')),
          matching: find.text('10%'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('chart-highest')),
          matching: find.text('80%'),
        ),
        findsOneWidget,
      );
      expect(
        engine.callsOf(HistoryCalls.historySeries).single.$2['bucket'],
        'hour',
      );
      expect(
        find.bySemanticsLabel(RegExp('Chart of the last day. From 10% to 80%')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('chart-range-year')));
      await tester.pumpAndSettle();
      expect(
        engine.callsOf(HistoryCalls.historySeries).last.$2['bucket'],
        'week',
      );
    });

    testWidgets('a key with no history says so', (tester) async {
      engine.answerers.remove(HistoryCalls.historySeries);
      engine.answers[HistoryCalls.historySeries] = {
        'ok': true,
        'key': 'dimming',
        'bucket': 'hour',
        'points': [],
      };
      await pumpScreen(
        tester,
        engine,
        const HistoryChartPage(deviceId: 'desk_lamp', stateKey: 'dimming'),
      );
      expect(find.byKey(const ValueKey('chart-empty')), findsOneWidget);
    });

    testWidgets('a device\'s Activity opens a chart per reading', (
      tester,
    ) async {
      await pumpScreen(
        tester,
        engine,
        Scaffold(body: HistoryChartRows(device: DeviceView(FakeEngine.lamp()))),
      );
      expect(find.text('Over time'), findsOneWidget);
      expect(find.text('Power, Brightness'), findsOneWidget);
      await tester.tap(find.text('Over time'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('history-charts-page')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('chart-key-dimming')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('history-chart-page')), findsOneWidget);
    });

    test('values read in plain words', () {
      expect(chartValueWords(true, {'type': 'toggle'}), 'On');
      expect(
        chartValueWords(250, {
          'type': 'color_temp',
          'params': {
            'value': {'unit': 'mired'},
          },
        }),
        '4000 K',
      );
      expect(chartValueWords(null, null), 'Nothing yet');
    });
  });

  group('Energy over time', () {
    testWidgets('shows cost per day, week and month', (tester) async {
      final engine = FakeEngine();
      engine.answerers[HistoryCalls.energyCost] = (args) {
        final period = args['period'];
        final today = DateTime(now.year, now.month, now.day);
        String key(DateTime d) =>
            '${d.year.toString().padLeft(4, '0')}-'
            '${d.month.toString().padLeft(2, '0')}-'
            '${d.day.toString().padLeft(2, '0')}';
        return {
          'ok': true,
          'period': period,
          'points': [
            {
              'start': key(today.subtract(const Duration(days: 1))),
              'kwh': 2.0,
              'cost': 20.0,
            },
            {'start': key(today), 'kwh': 1.5, 'cost': 15.0},
          ],
          'total': {'kwh': 3.5, 'cost': 35.0},
          'devices': [],
          'price': {'perKwh': 10, 'currency': 'Rs'},
        };
      };
      await pumpScreen(
        tester,
        engine,
        const Scaffold(body: SingleChildScrollView(child: EnergyCostSection())),
      );
      expect(find.text('3.50 kWh, Rs35.00'), findsOneWidget);
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('Rs15.00'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('energy-cost-month')));
      await tester.pumpAndSettle();
      expect(
        engine.callsOf(HistoryCalls.energyCost).last.$2['period'],
        'month',
      );
    });

    testWidgets('says when nothing was used', (tester) async {
      final engine = FakeEngine();
      engine.answers[HistoryCalls.energyCost] = {
        'ok': true,
        'period': 'day',
        'points': [
          {'start': '2026-12-01', 'kwh': 0.0},
        ],
        'total': {'kwh': 0.0},
        'price': {'perKwh': null, 'currency': ''},
      };
      await pumpScreen(
        tester,
        engine,
        const Scaffold(body: SingleChildScrollView(child: EnergyCostSection())),
      );
      expect(find.byKey(const ValueKey('energy-cost-none')), findsOneWidget);
    });

    test('periods read in plain words', () {
      final n = DateTime(2026, 12, 2);
      expect(
        energyPeriodName('day', DateTime(2026, 12, 1), now: n),
        'Yesterday',
      );
      expect(
        energyPeriodName('week', DateTime(2026, 11, 30), now: n),
        'This week',
      );
      expect(
        energyPeriodName('week', DateTime(2026, 11, 23), now: n),
        'Last week',
      );
      expect(
        energyPeriodName('week', DateTime(2026, 11, 16), now: n),
        'Week of 16 Nov',
      );
      expect(
        energyPeriodName('month', DateTime(2026, 12), now: n),
        'This month',
      );
      expect(energyPeriodName('month', DateTime(2026, 10), now: n), 'October');
      expect(
        energyPeriodName('month', DateTime(2025, 12), now: n),
        'December 2025',
      );
    });
  });
}
