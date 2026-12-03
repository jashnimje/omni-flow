import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omniflow_app/rules/rule_spec.dart';
import 'package:omniflow_app/rules/things.dart';
import 'package:omniflow_app/ui/automations/pickers.dart' show editStep;
import 'package:omniflow_app/ui/automations/rule_words.dart';
import 'package:omniflow_app/ui/lights/fade_step_form.dart';
import 'package:omniflow_app/ui/lights/light_parts.dart';
import 'package:omniflow_app/ui/lights/moving_scenes_page.dart';
import 'package:omniflow_app/ui/lights/music_sync_page.dart';

import '../fake_engine.dart';
import 'light_shots.dart';

/// A colour light, as `device.list` gives it.
Map<String, Object?> _light(String id, String name, {bool colour = true}) => {
  'id': id,
  'name': name,
  'driver': 'philips_wiz_udp',
  'host': '192.168.1.40',
  'room': 'Living room',
  'settings': const <String, Object?>{},
  'state': const {'state': true, 'dimming': 60},
  'capabilities': [
    {'id': 'power', 'type': 'toggle', 'label': 'Power', 'stateKey': 'state'},
    {
      'id': 'brightness',
      'type': 'level',
      'label': 'Brightness',
      'stateKey': 'dimming',
      'params': {
        'value': {'type': 'number', 'min': 10, 'max': 100, 'unit': '%'},
      },
    },
    if (colour) ...[
      {
        'id': 'color_temp',
        'type': 'color_temp',
        'label': 'White temperature',
        'stateKey': 'temp',
      },
      {'id': 'rgb', 'type': 'color_rgb', 'label': 'Colour'},
    ],
  ],
};

/// The microphone in a test: what it allows, what asking gives, and a
/// stream that says when it is listened to and cancelled.
class FakeMic implements MicSource {
  FakeMic({this.allowed = false, this.askGives = true});

  bool allowed;
  bool askGives;
  var asked = 0;
  var open = false;
  var closed = 0;
  StreamController<MicChunk>? _out;

  void send(List<int> bytes, {int rate = 16000}) =>
      _out?.add((rate: rate, samples: Uint8List.fromList(bytes)));

  @override
  Future<bool> granted() async => allowed;

  @override
  Future<bool> ask() async {
    asked++;
    allowed = askGives;
    return askGives;
  }

  @override
  Stream<MicChunk> listen() {
    _out = StreamController<MicChunk>(
      onListen: () => open = true,
      onCancel: () {
        open = false;
        closed++;
      },
    );
    return _out!.stream;
  }
}

FakeEngine _engine() => FakeEngine()
  ..devices = [
    _light('desk', 'Desk'),
    _light('shelf', 'Shelf'),
    _light('hall', 'Hall dimmer', colour: false),
  ];

void main() {
  setUpAll(loadShotFonts);

  group('music sync', () {
    testWidgets('lists the colour lights, asks for the microphone with its '
        'reason, and says Listening the whole time it is open', (tester) async {
      final engine = _engine()
        ..answers['lights.music.frame'] = {
          'ok': true,
          'level': 0.7,
          'beat': true,
          'lights': ['desk', 'shelf'],
        };
      final mic = FakeMic();
      await pumpLightScreen(
        tester,
        engine,
        const MusicSyncPage(),
        overrides: [micSourceProvider.overrideWithValue(mic)],
      );
      expect(find.byKey(const ValueKey('light-pick-desk')), findsOneWidget);
      expect(find.byKey(const ValueKey('light-pick-hall')), findsNothing);
      expect(find.byKey(const ValueKey('music-listening')), findsNothing);
      await shot(tester, 'music-1-ready');

      await tester.tap(find.byKey(const ValueKey('music-mode-calm')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('music-start')));
      await tester.pumpAndSettle();
      expect(find.text('Use the microphone?'), findsOneWidget);
      expect(find.textContaining('keeps none of it'), findsOneWidget);
      await shot(tester, 'music-2-permission');
      await tester.tap(find.text('Allow the microphone'));
      await tester.pumpAndSettle();

      expect(mic.asked, 1);
      expect(mic.open, isTrue);
      expect(engine.callsOf('lights.music.start').single.$2, {
        'lights': ['desk', 'shelf'],
        'mode': 'calm',
        'sensitivity': 50,
      });
      expect(find.byKey(const ValueKey('music-listening')), findsOneWidget);

      mic.send([1, 0, 255, 255]);
      await tester.pumpAndSettle();
      final frame = engine.callsOf('lights.music.frame').single.$2;
      expect(frame['rate'], 16000);
      expect(base64Decode(frame['samples']! as String), [1, 0, 255, 255]);
      final level = tester.widget<LinearProgressIndicator>(
        find.byKey(const ValueKey('music-level')),
      );
      expect(level.value, 0.7);
      await shot(tester, 'music-3-listening');

      await tester.tap(find.byKey(const ValueKey('music-stop')));
      await tester.pumpAndSettle();
      expect(mic.open, isFalse);
      expect(mic.closed, 1);
      expect(engine.callsOf('lights.music.stop'), hasLength(1));
      expect(find.byKey(const ValueKey('music-listening')), findsNothing);
    });

    testWidgets('a refused microphone says how to allow it and starts '
        'nothing', (tester) async {
      final engine = _engine();
      final mic = FakeMic(askGives: false);
      await pumpLightScreen(
        tester,
        engine,
        const MusicSyncPage(),
        overrides: [micSourceProvider.overrideWithValue(mic)],
      );
      await tester.tap(find.byKey(const ValueKey('music-start')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Allow the microphone'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('music-problem')), findsOneWidget);
      expect(engine.callsOf('lights.music.start'), isEmpty);
      expect(mic.open, isFalse);
    });

    testWidgets('leaving the page closes the microphone and stops', (
      tester,
    ) async {
      final engine = _engine();
      final mic = FakeMic(allowed: true);
      await pumpLightScreen(
        tester,
        engine,
        const MusicSyncPage(),
        overrides: [micSourceProvider.overrideWithValue(mic)],
      );
      await tester.tap(find.byKey(const ValueKey('light-pick-shelf')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('music-start')));
      await tester.pumpAndSettle();
      expect(engine.callsOf('lights.music.start').single.$2['lights'], [
        'desk',
      ]);
      expect(mic.open, isTrue);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(mic.open, isFalse);
      expect(engine.callsOf('lights.music.stop'), hasLength(1));
    });

    testWidgets('no colour light says what to add', (tester) async {
      final engine = FakeEngine()
        ..devices = [_light('hall', 'Hall dimmer', colour: false)];
      await pumpLightScreen(
        tester,
        engine,
        const MusicSyncPage(),
        overrides: [micSourceProvider.overrideWithValue(FakeMic())],
      );
      expect(find.byKey(const ValueKey('music-no-lights')), findsOneWidget);
      final start = tester.widget<FilledButton>(
        find.descendant(
          of: find.byKey(const ValueKey('music-start')),
          matching: find.byType(FilledButton),
        ),
      );
      expect(start.onPressed, isNull);
    });
  });

  group('moving scenes', () {
    final party = {
      'id': 'party',
      'name': 'Party',
      'steps': [
        {'color': '#ff0000', 'brightness': 100, 'holdMs': 2000, 'fadeMs': 0},
        {'color': '#0000ff', 'brightness': 60, 'holdMs': 2000, 'fadeMs': 1000},
        {'kelvin': 2700, 'brightness': 80, 'holdMs': 1500, 'fadeMs': 500},
      ],
      'loop': true,
      'lights': ['desk', 'shelf'],
      'playing': <String>[],
    };

    testWidgets('lists each scene with its steps, and plays and stops it', (
      tester,
    ) async {
      final engine = _engine()
        ..answers['lights.effect.list'] = {
          'ok': true,
          'effects': [
            party,
            {
              ...party,
              'id': 'calm',
              'name': 'Calm evening',
              'loop': false,
              'lights': ['desk'],
              'playing': ['desk'],
            },
          ],
        };
      await pumpLightScreen(tester, engine, const MovingScenesPage());
      expect(find.text('Party'), findsOneWidget);
      expect(find.text('3 steps · loops · 2 lights'), findsOneWidget);
      expect(
        find.text('3 steps · plays once · 1 light · playing'),
        findsOneWidget,
      );
      await shot(tester, 'scenes-1-list');
      await tester.tap(find.byKey(const ValueKey('scene-play-party')));
      await tester.pumpAndSettle();
      expect(engine.callsOf('lights.effect.start').single.$2, {'id': 'party'});
      await tester.tap(find.byKey(const ValueKey('scene-play-calm')));
      await tester.pumpAndSettle();
      expect(engine.callsOf('lights.effect.stop').single.$2, {'id': 'calm'});
    });

    testWidgets('no scene yet offers to make one', (tester) async {
      final engine = _engine()
        ..answers['lights.effect.list'] = {'ok': true, 'effects': []};
      await pumpLightScreen(tester, engine, const MovingScenesPage());
      expect(find.byKey(const ValueKey('scenes-empty')), findsOneWidget);
    });

    testWidgets('makes a scene: a name, steps changed in a sheet, the loop '
        'and the lights, then saves it', (tester) async {
      final engine = _engine()
        ..answers['lights.effect.list'] = {'ok': true, 'effects': []};
      await pumpLightScreen(tester, engine, const MovingScenesPage());
      await tester.tap(find.byKey(const ValueKey('scenes-add')));
      await tester.pumpAndSettle();
      final save = find.byKey(const ValueKey('template-primary'));
      expect(find.text('Give it a name'), findsOneWidget);
      await tester.enterText(
        find.descendant(
          of: find.byKey(const ValueKey('scene-name')),
          matching: find.byType(TextField),
        ),
        'Sunset party',
      );
      await tester.pumpAndSettle();
      expect(find.text('Pick a colour light'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('light-pick-desk')));
      await tester.pumpAndSettle();
      await shot(tester, 'scenes-2-editor');

      await tester.tap(find.byKey(const ValueKey('scene-step-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('step-kind-white')));
      await tester.pumpAndSettle();
      await shot(tester, 'scenes-3-step');
      await tester.tap(find.byKey(const ValueKey('form-done')));
      await tester.pumpAndSettle();
      expect(find.text('2. Warm white 2700 K, 100%'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('scene-loop')));
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(engine.callsOf('lights.effect.save').single.$2, {
        'name': 'Sunset party',
        'steps': [
          {
            'color': '#ff0000',
            'brightness': 100,
            'holdMs': 2000,
            'fadeMs': 1000,
          },
          {'kelvin': 2700, 'brightness': 100, 'holdMs': 2000, 'fadeMs': 1000},
        ],
        'loop': false,
        'lights': ['desk'],
      });
      expect(find.byType(MovingSceneEditor), findsNothing);
    });

    testWidgets('a scene that is there opens to change, and deletes after '
        'asking', (tester) async {
      final engine = _engine()
        ..answers['lights.effect.list'] = {
          'ok': true,
          'effects': [party],
        };
      await pumpLightScreen(tester, engine, const MovingScenesPage());
      await tester.tap(find.byKey(const ValueKey('scene-party')));
      await tester.pumpAndSettle();
      expect(find.text('Change Party'), findsOneWidget);
      expect(find.text('3. Warm white 2700 K, 80%'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('scene-delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(engine.callsOf('lights.effect.remove').single.$2, {'id': 'party'});
    });
  });

  group('the fade step', () {
    /// Opens the form, new or on [current]; the step it gives back lands
    /// in the notifier.
    Future<ValueNotifier<RuleStep?>> open(
      WidgetTester tester,
      FakeEngine engine,
      RuleStep? current,
    ) async {
      final got = ValueNotifier<RuleStep?>(null);
      final things = thingsOf([
        for (final d in (engine.answers['device.list']!['devices'] as List))
          Map<String, Object?>.from(d as Map),
      ]);
      await pumpLightScreen(
        tester,
        engine,
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                key: const ValueKey('open-fade'),
                onPressed: () async {
                  got.value = current == null
                      ? await fadeStepForm(context, things)
                      : await editStep(
                          context,
                          RuleWords(things),
                          current,
                          automations: const [],
                        );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('open-fade')));
      await tester.pumpAndSettle();
      return got;
    }

    testWidgets('fills in a fade of chosen lights to a white over minutes', (
      tester,
    ) async {
      final engine = _engine();
      final got = await open(tester, engine, null);
      expect(find.text('Pick a light'), findsOneWidget);
      expect(find.byKey(const ValueKey('light-pick-hall')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('light-pick-desk')));
      await tester.tap(find.byKey(const ValueKey('light-pick-hall')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('fade-kind-white')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byKey(const ValueKey('fade-minutes')),
          matching: find.byType(TextField),
        ),
        '2000',
      );
      await tester.pumpAndSettle();
      expect(find.text('Minutes are 1 to 1440 (24 hours)'), findsOneWidget);
      await tester.enterText(
        find.descendant(
          of: find.byKey(const ValueKey('fade-minutes')),
          matching: find.byType(TextField),
        ),
        '45',
      );
      await tester.pumpAndSettle();
      await shot(tester, 'fade-1-form');
      await tester.tap(find.byKey(const ValueKey('form-done')));
      await tester.pumpAndSettle();
      expect((got.value! as UnknownStep).json, {
        'fade': {
          'lights': ['desk', 'hall'],
          'brightness': 20,
          'kelvin': 2700,
          'minutes': 45,
        },
      });
    });

    testWidgets('returns the step the engine words, and reopens it', (
      tester,
    ) async {
      final engine = _engine();
      final step = UnknownStep(const {
        'fade': {
          'lights': ['shelf'],
          'brightness': 10,
          'color': '#ff8800',
          'minutes': 20,
        },
      });
      expect(isFadeStep(step.json), isTrue);
      expect(RuleWords(const []).stepIcon(step), LightIcons.fade);
      expect(RuleWords(const []).step(step), 'Fade a light');
      await open(tester, engine, step);
      expect(find.text('Change the fade'), findsOneWidget);
      final shelf = tester.widget<Checkbox>(
        find.descendant(
          of: find.byKey(const ValueKey('light-pick-shelf')),
          matching: find.byType(Checkbox),
        ),
      );
      expect(shelf.value, isTrue);
      expect(find.byKey(const ValueKey('fade-colour-#ff8800')), findsOneWidget);
      await shot(tester, 'fade-2-reopened');
    });
  });
}
