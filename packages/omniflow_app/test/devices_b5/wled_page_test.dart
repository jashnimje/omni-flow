import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omniflow_app/ui/wled/wled_calls.dart';
import 'package:omniflow_app/ui/wled/wled_page.dart';

import '../fake_engine.dart';
import 'shots.dart';

/// A WLED strip the way `device.list` and `wled.info` answer for one.
FakeEngine wledEngine({bool infoFails = false}) {
  final engine = FakeEngine();
  engine.devices = [
    {
      'id': 'strip',
      'name': 'Desk strip',
      'driver': 'wled',
      'host': '192.168.1.60',
      'room': 'Study',
      'settings': const <String, Object?>{},
      'state': {
        'on': true,
        'bri': 191,
        'ps': 2,
        'fx': 4,
        'sx': 64,
        'ix': 200,
        'pal': 2,
        'col': [
          [255, 120, 30],
          [0, 0, 0],
          [0, 0, 0],
        ],
      },
      'capabilities': [
        for (final (id, type) in [
          ('power', 'toggle'),
          ('brightness', 'level'),
          ('rgb', 'color_rgb'),
          ('effect', 'action'),
          ('palette', 'action'),
          ('preset', 'action'),
          ('segment', 'action'),
        ])
          {'id': id, 'type': type, 'label': id},
      ],
    },
  ];
  engine.answers[WledCalls.info] = infoFails
      ? {
          'ok': false,
          'error': {'type': 'timeout', 'message': 'no HTTP reply from strip'},
        }
      : {
          'ok': true,
          'effects': [
            {'id': 0, 'name': 'Solid'},
            {'id': 1, 'name': 'Blink'},
            {'id': 2, 'name': 'Breathe'},
            {'id': 4, 'name': 'Rainbow'},
            {'id': 9, 'name': 'Colorloop'},
          ],
          'palettes': [
            {'id': 0, 'name': 'Default'},
            {'id': 1, 'name': '* Random Cycle'},
            {'id': 2, 'name': 'Party'},
          ],
          'presets': [
            {'id': 1, 'name': 'Evening'},
            {'id': 2, 'name': 'Movie'},
          ],
          'segments': [
            {
              'id': 0,
              'start': 0,
              'stop': 30,
              'on': true,
              'bri': 255,
              'fx': 4,
              'pal': 2,
              'col': [
                [255, 120, 30],
              ],
            },
            {
              'id': 1,
              'start': 30,
              'stop': 60,
              'on': false,
              'bri': 200,
              'fx': 9,
              'pal': 0,
              'name': 'Shelf',
              'col': [
                [0, 80, 255],
              ],
            },
          ],
          'version': '0.14.4',
          'leds': 60,
          'mac': 'a4cf12fdaea9',
        };
  return engine;
}

Map<String, Object?> lastInvoke(FakeEngine engine) =>
    engine.callsOf('device.invoke').last.$2;

void main() {
  setUpAll(loadShotFonts);

  testWidgets('shows the strip with names from wled.info', (tester) async {
    final engine = wledEngine();
    await pumpShotScreen(
      tester,
      engine,
      const WledPage(id: 'strip'),
      height: 4400,
    );
    expect(engine.callsOf(WledCalls.info).single.$2, {'id': 'strip'});
    expect(find.text('Desk strip'), findsWidgets);
    expect(find.text('On, 75%'), findsOneWidget);
    expect(find.text('60 LEDs, WLED 0.14.4'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('wled-effect')),
        matching: find.text('Rainbow'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('wled-palette')),
        matching: find.text('Party'),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('wled-preset-1')), findsOneWidget);
    expect(find.text('Movie'), findsOneWidget);
    expect(find.text('Shelf'), findsOneWidget);
    expect(find.text('LEDs 30 to 59'), findsOneWidget);
    expect(find.text('Segment 0'), findsOneWidget);
    await shot(tester, 'wled-page');
  });

  testWidgets('power, presets and segments send their capabilities', (
    tester,
  ) async {
    final engine = wledEngine();
    await pumpShotScreen(
      tester,
      engine,
      const WledPage(id: 'strip'),
      height: 4400,
    );

    await tester.tap(find.byKey(const ValueKey('wled-power')));
    await tester.pumpAndSettle();
    expect(lastInvoke(engine), {
      'id': 'strip',
      'capability': 'power',
      'params': {'value': false},
    });

    await tester.tap(find.byKey(const ValueKey('wled-preset-1')));
    await tester.pumpAndSettle();
    expect(lastInvoke(engine)['capability'], 'preset');
    expect(lastInvoke(engine)['params'], {'value': 1});
    // A preset changes the segments, so their names load again.
    expect(engine.callsOf(WledCalls.info), hasLength(2));

    await tester.tap(find.byKey(const ValueKey('wled-segment-1-on')));
    await tester.pumpAndSettle();
    expect(lastInvoke(engine)['capability'], 'segment');
    expect(lastInvoke(engine)['params'], {'id': 1, 'on': true});
  });

  testWidgets('the effect and palette pickers list names', (tester) async {
    final engine = wledEngine();
    await pumpShotScreen(tester, engine, const WledPage(id: 'strip'));
    await tester.tap(find.byKey(const ValueKey('wled-effect')));
    await tester.pumpAndSettle();
    expect(find.text('Colorloop'), findsOneWidget);
    await shot(tester, 'wled-effect-picker');
    await tester.tap(find.byKey(const ValueKey('wled-effect-9')));
    await tester.pumpAndSettle();
    expect(lastInvoke(engine)['capability'], 'effect');
    expect(lastInvoke(engine)['params'], {'value': 9});

    await tester.tap(find.byKey(const ValueKey('wled-palette')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('wled-palette-1')));
    await tester.pumpAndSettle();
    expect(lastInvoke(engine)['capability'], 'palette');
    expect(lastInvoke(engine)['params'], {'value': 1});
  });

  testWidgets('a segment colour goes as RRGGBB', (tester) async {
    final engine = wledEngine();
    await pumpShotScreen(
      tester,
      engine,
      const WledPage(id: 'strip'),
      height: 4400,
    );
    await tester.tap(find.byKey(const ValueKey('wled-segment-1-colour')));
    await tester.pumpAndSettle();
    expect(find.text('Colour of Shelf'), findsOneWidget);
    await shot(tester, 'wled-segment-colour');
    final wheel = find.byKey(const ValueKey('wled-segment-wheel'));
    // The right edge of the wheel is hue 0, full saturation: red.
    final box = tester.getRect(wheel);
    await tester.tapAt(Offset(box.right - 4, box.center.dy));
    await tester.pumpAndSettle();
    final params = lastInvoke(engine)['params'] as Map;
    expect(params['id'], 1);
    expect(params['color'], matches(RegExp(r'^[0-9A-F]{6}$')));
    expect(params.containsKey('on'), isFalse);
  });

  testWidgets('a failed wled.info says so and still offers power', (
    tester,
  ) async {
    final engine = wledEngine(infoFails: true);
    await pumpShotScreen(tester, engine, const WledPage(id: 'strip'));
    expect(find.byKey(const ValueKey('wled-info-error')), findsOneWidget);
    expect(find.byKey(const ValueKey('wled-power')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('wled-effect')),
        matching: find.text('Effect 4'),
      ),
      findsOneWidget,
    );
  });

  test('wledHex and wledColour', () {
    expect(wledHex(255, 128, 0), 'FF8000');
    expect(
      wledColour([
        [1, 2, 3],
      ]),
      (1, 2, 3),
    );
    expect(wledColour(null), isNull);
  });
}
