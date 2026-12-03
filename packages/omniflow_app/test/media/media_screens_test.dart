import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omniflow_app/state/providers.dart'
    show engineConnectionProvider, messengerKey;
import 'package:omniflow_app/ui/theme.dart';
import 'package:omniflow_app/ui/media/cast_sheet.dart';
import 'package:omniflow_app/ui/media/now_playing_card.dart';
import 'package:omniflow_app/ui/media/sonos_page.dart';

import '../fake_engine.dart';

/// Screenshots go to the folder `OMNI_SHOTS` names, only when it is set,
/// with the real fonts loaded so the text reads.
final _shots = Platform.environment['OMNI_SHOTS'];

Future<void> _loadFonts() async {
  final flutter = File(Platform.resolvedExecutable).parent.parent.parent.parent;
  final fonts = '${flutter.path}/artifacts/material_fonts';
  // A style with no family falls back to the test font, so Roboto goes in
  // under that name too.
  for (final family in ['Roboto', 'FlutterTest']) {
    final loader = FontLoader(family);
    for (final f in ['Roboto-Regular', 'Roboto-Medium', 'Roboto-Bold']) {
      final file = File('$fonts/$f.ttf');
      if (file.existsSync()) {
        loader.addFont(
          Future.value(ByteData.sublistView(file.readAsBytesSync())),
        );
      }
    }
    await loader.load();
  }
  final home = Platform.environment['HOME'];
  final symbols = Directory('$home/.pub-cache/hosted/pub.dev')
      .listSync()
      .whereType<Directory>()
      .where((d) => d.path.contains('material_symbols_icons-'))
      .firstOrNull;
  final rounded = File('${symbols?.path}/lib/fonts/MaterialSymbolsRounded.ttf');
  if (rounded.existsSync()) {
    await (FontLoader('packages/material_symbols_icons/MaterialSymbolsRounded')
          ..addFont(
            Future.value(ByteData.sublistView(rounded.readAsBytesSync())),
          ))
        .load();
  }
}

final _frame = GlobalKey();

Future<void> _shot(WidgetTester tester, String name) async {
  final dir = _shots;
  if (dir == null) return;
  await tester.pump(const Duration(milliseconds: 400));
  await tester.runAsync(() async {
    final boundary =
        _frame.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(
      pixelRatio: tester.view.devicePixelRatio,
    );
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
  });
}

/// [pumpScreen] with the whole app inside a boundary the screenshots read,
/// so a sheet over the page is in the picture too.
Future<void> _pump(
  WidgetTester tester,
  FakeEngine engine,
  Widget page, {
  Size size = const Size(1236, 5400),
}) async {
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    RepaintBoundary(
      key: _frame,
      child: ProviderScope(
        overrides: [engineConnectionProvider.overrideWithValue(engine)],
        child: MaterialApp(
          theme: omniTheme(brightness: Brightness.dark),
          debugShowCheckedModeBanner: false,
          scaffoldMessengerKey: messengerKey,
          home: page,
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pumpAndSettle();
}

Map<String, Object?> _state({
  String state = 'playing',
  List<String> features = const [
    'nowPlaying',
    'control',
    'seek',
    'volume',
    'playUrl',
  ],
  int volume = 35,
}) => {
  'ok': true,
  'id': 'kitchen',
  'backend': 'sonos',
  'features': features,
  'nowPlaying': {
    'state': state,
    'title': 'Holocene',
    'artist': 'Bon Iver',
    'album': 'Bon Iver',
    'positionMs': 65000,
    'durationMs': 200000,
    'volume': volume,
    'muted': false,
  },
};

class FakeHands implements CastHands {
  final asked = <CastKind>[];

  @override
  Future<String?> pickFile(CastKind kind) async {
    asked.add(kind);
    return switch (kind) {
      CastKind.photo => '/data/user/0/app/cache/Beach.JPG',
      CastKind.video => '/data/user/0/app/cache/clip.mp4',
      CastKind.music => '/data/user/0/app/cache/chime.mp3',
    };
  }
}

/// A page with one button that opens the cast sheet.
class _Opener extends StatelessWidget {
  const _Opener({this.deviceId, required this.hands});

  final String? deviceId;
  final CastHands hands;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: TextButton(
        key: const ValueKey('open-cast'),
        onPressed: () =>
            showCastSheet(context, deviceId: deviceId, hands: hands),
        child: const Text('Cast'),
      ),
    ),
  );
}

List<Map<String, Object?>> _args(FakeEngine engine, String command) => [
  for (final (c, a) in engine.calls)
    if (c == command) a,
];

void main() {
  setUpAll(() async {
    if (_shots != null) await _loadFonts();
  });

  const phone = Size(1080, 2340);

  group('now playing card', () {
    testWidgets('shows what plays and only the controls it can use', (
      tester,
    ) async {
      final engine = FakeEngine()..answers['media.state'] = _state();
      await _pump(
        tester,
        engine,
        const Scaffold(
          body: Padding(
            padding: EdgeInsets.all(16),
            child: NowPlayingCard(id: 'kitchen'),
          ),
        ),
        size: phone,
      );
      expect(find.text('Holocene'), findsOneWidget);
      expect(find.text('Bon Iver · Bon Iver'), findsOneWidget);
      expect(find.byKey(const ValueKey('np-seek')), findsOneWidget);
      expect(find.text('1:05'), findsOneWidget);
      expect(find.text('3:20'), findsOneWidget);
      expect(find.byKey(const ValueKey('np-pause')), findsOneWidget);
      expect(find.byKey(const ValueKey('np-volume')), findsOneWidget);
      await _shot(tester, 'now_playing_card');

      await tester.tap(find.byKey(const ValueKey('np-pause')));
      await tester.pump();
      expect(_args(engine, 'media.control').single, {
        'id': 'kitchen',
        'action': 'pause',
      });
      await tester.tap(find.byKey(const ValueKey('np-mute')));
      await tester.pump();
      expect(_args(engine, 'media.volume').single, {
        'id': 'kitchen',
        'muted': true,
      });
    });

    testWidgets('without seek or volume those controls are not shown', (
      tester,
    ) async {
      final engine = FakeEngine()
        ..answers['media.state'] = _state(
          state: 'paused',
          features: const ['nowPlaying', 'control'],
        );
      await _pump(
        tester,
        engine,
        const Scaffold(body: NowPlayingCard(id: 'kitchen')),
        size: phone,
      );
      expect(find.byKey(const ValueKey('np-play')), findsOneWidget);
      expect(find.byKey(const ValueKey('np-seek')), findsNothing);
      expect(find.byKey(const ValueKey('np-volume')), findsNothing);
    });

    testWidgets('dragging the position seeks there', (tester) async {
      final engine = FakeEngine()..answers['media.state'] = _state();
      await _pump(
        tester,
        engine,
        const Scaffold(
          body: Padding(
            padding: EdgeInsets.all(16),
            child: NowPlayingCard(id: 'kitchen'),
          ),
        ),
        size: phone,
      );
      final slider = find.byKey(const ValueKey('np-seek'));
      final box = tester.getRect(slider);
      await tester.tapAt(Offset(box.left + box.width * 0.75, box.center.dy));
      await tester.pump();
      final seek = _args(engine, 'media.control').single;
      expect(seek['action'], 'seek');
      expect(seek['positionMs'] as int, closeTo(150000, 15000));
    });

    testWidgets('asks every 2 s while shown and stops when gone', (
      tester,
    ) async {
      final engine = FakeEngine()..answers['media.state'] = _state();
      await _pump(
        tester,
        engine,
        const Scaffold(body: NowPlayingCard(id: 'kitchen')),
        size: phone,
      );
      final first = _args(engine, 'media.state').length;
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 2));
      expect(_args(engine, 'media.state').length, first + 2);
      await tester.pumpWidget(const SizedBox());
      final after = _args(engine, 'media.state').length;
      await tester.pump(const Duration(seconds: 6));
      expect(_args(engine, 'media.state').length, after);
    });
  });

  group('cast sheet', () {
    FakeEngine castEngine() => FakeEngine()
      ..answers['cast.targets'] = {
        'ok': true,
        'targets': [
          {'id': 'den_tv', 'name': 'Den TV', 'backend': 'cast'},
          {'id': 'kitchen', 'name': 'Kitchen', 'backend': 'sonos'},
          {'id': 'bedroom_tv', 'name': 'Bedroom TV', 'backend': 'dlna'},
        ],
      }
      ..answers['cast.play'] = {
        'ok': true,
        'id': 'den_tv',
        'serving': true,
        'expires': '2026-12-03T12:00:00Z',
      }
      ..answers['media.state'] = {
        ..._state(),
        'id': 'den_tv',
        'backend': 'cast',
        'nowPlaying': {
          'state': 'playing',
          'title': 'Beach.JPG',
          'app': 'Default Media Receiver',
          'volume': 50,
        },
      };

    testWidgets('pick a TV, then a photo: it is served while it plays', (
      tester,
    ) async {
      final engine = castEngine();
      final hands = FakeHands();
      await _pump(tester, engine, _Opener(hands: hands), size: phone);
      await tester.tap(find.byKey(const ValueKey('open-cast')));
      await tester.pumpAndSettle();
      expect(find.text('Den TV'), findsOneWidget);
      expect(find.text('Chromecast'), findsOneWidget);
      await _shot(tester, 'cast_sheet_targets');

      await tester.tap(find.byKey(const ValueKey('cast-target-den_tv')));
      await tester.pumpAndSettle();
      expect(find.text('Cast to Den TV'), findsOneWidget);
      await _shot(tester, 'cast_sheet_media');

      await tester.tap(find.byKey(const ValueKey('cast-pick-photo')));
      await tester.pumpAndSettle();
      expect(hands.asked, [CastKind.photo]);
      expect(_args(engine, 'cast.play').single, {
        'id': 'den_tv',
        'path': '/data/user/0/app/cache/Beach.JPG',
        'mime': 'image/jpeg',
      });
      expect(
        find.text(
          'Den TV can fetch this file from this phone until you stop casting',
        ),
        findsOneWidget,
      );
      expect(find.byType(NowPlayingCard), findsOneWidget);
      await _shot(tester, 'cast_sheet_serving');

      await tester.tap(find.byKey(const ValueKey('cast-stop')));
      await tester.pumpAndSettle();
      expect(_args(engine, 'cast.stop').single, {'id': 'den_tv'});
      expect(find.text('Casting to Den TV'), findsNothing);
    });

    testWidgets('a pasted link plays on the device the sheet opened for', (
      tester,
    ) async {
      final engine = castEngine()
        ..answers['cast.play'] = {'ok': true, 'id': 'den_tv', 'serving': false};
      await _pump(
        tester,
        engine,
        _Opener(deviceId: 'den_tv', hands: FakeHands()),
        size: phone,
      );
      await tester.tap(find.byKey(const ValueKey('open-cast')));
      await tester.pumpAndSettle();
      expect(find.text('Cast to Den TV'), findsOneWidget);
      final play = find.byKey(const ValueKey('cast-link-play'));
      await tester.enterText(
        find.descendant(
          of: find.byKey(const ValueKey('cast-link')),
          matching: find.byType(TextField),
        ),
        'https://example.org/live/index.m3u8',
      );
      await tester.pump();
      await tester.ensureVisible(play);
      await tester.tap(play);
      await tester.pumpAndSettle();
      expect(_args(engine, 'cast.play').single, {
        'id': 'den_tv',
        'url': 'https://example.org/live/index.m3u8',
        'mime': 'application/x-mpegURL',
      });
      expect(find.text('Casting to Den TV'), findsOneWidget);
      expect(find.byKey(const ValueKey('cast-serving')), findsNothing);
    });

    testWidgets('with nothing to cast to it says so', (tester) async {
      final engine = FakeEngine()
        ..answers['cast.targets'] = {'ok': true, 'targets': <Object>[]};
      await _pump(tester, engine, _Opener(hands: FakeHands()), size: phone);
      await tester.tap(find.byKey(const ValueKey('open-cast')));
      await tester.pumpAndSettle();
      expect(find.text('Nothing to cast to yet'), findsOneWidget);
    });
  });

  group('Sonos page', () {
    FakeEngine sonosEngine() => FakeEngine()
      ..answers['media.state'] = _state()
      ..answers['sonos.groups'] = {
        'ok': true,
        'id': 'kitchen',
        'group': 'RINCON_K:7',
        'groups': [
          {
            'id': 'RINCON_K:7',
            'coordinator': 'RINCON_K',
            'name': 'Kitchen',
            'members': [
              {
                'uuid': 'RINCON_K',
                'name': 'Kitchen',
                'thing': 'kitchen',
                'coordinator': true,
              },
              {
                'uuid': 'RINCON_D',
                'name': 'Dining',
                'thing': 'dining',
                'coordinator': false,
              },
            ],
          },
          {
            'id': 'RINCON_S:2',
            'coordinator': 'RINCON_S',
            'name': 'Study',
            'members': [
              {
                'uuid': 'RINCON_S',
                'name': 'Study',
                'thing': 'study',
                'coordinator': true,
              },
            ],
          },
        ],
      }
      ..answerers['media.browse'] = (args) => {
        'ok': true,
        'id': 'kitchen',
        'items': args['parent'] == 'FV:2'
            ? [
                {
                  'id': 'FV:2/7',
                  'title': 'Jazz radio',
                  'kind': 'radio',
                  'subtitle': 'Radio station',
                  'playable': true,
                },
                {
                  'id': 'FV:2/8',
                  'title': 'Morning mix',
                  'kind': 'favourite',
                  'playable': true,
                },
              ]
            : [
                {
                  'id': 'SQ:3',
                  'title': 'Dinner',
                  'kind': 'playlist',
                  'playable': true,
                },
              ],
      };

    testWidgets('shows the group, favourites and playlists, and plays one', (
      tester,
    ) async {
      final engine = sonosEngine();
      await _pump(tester, engine, const SonosPage(id: 'kitchen'));
      expect(find.text('Kitchen'), findsWidgets);
      expect(find.text('Kitchen, Dining'), findsOneWidget);
      expect(find.text('Playing together, led by Kitchen'), findsOneWidget);
      expect(find.text('Jazz radio'), findsOneWidget);
      expect(find.text('Dinner'), findsOneWidget);
      expect(find.byType(NowPlayingCard), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('sonos-item-FV:2/7')));
      await tester.pump();
      expect(_args(engine, 'media.play').single, {
        'id': 'kitchen',
        'item': 'FV:2/7',
      });
    });

    testWidgets('join another group, or leave this one', (tester) async {
      final engine = sonosEngine();
      await _pump(tester, engine, const SonosPage(id: 'kitchen'));
      await tester.tap(find.byKey(const ValueKey('sonos-join')));
      await tester.pumpAndSettle();
      expect(find.text('Play with'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('sonos-join-RINCON_S:2')));
      await tester.pumpAndSettle();
      expect(_args(engine, 'sonos.join').single, {
        'id': 'kitchen',
        'to': 'study',
      });
      await tester.tap(find.byKey(const ValueKey('sonos-leave')));
      await tester.pumpAndSettle();
      expect(_args(engine, 'sonos.leave').single, {'id': 'kitchen'});
    });

    testWidgets('announce typed words or a sound file', (tester) async {
      final engine = sonosEngine();
      final hands = FakeHands();
      await _pump(tester, engine, SonosPage(id: 'kitchen', hands: hands));
      await tester.enterText(
        find.descendant(
          of: find.byKey(const ValueKey('sonos-words')),
          matching: find.byType(TextField),
        ),
        'Dinner is ready',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('sonos-say')));
      await tester.pumpAndSettle();
      expect(_args(engine, 'sonos.announce').single, {
        'id': 'kitchen',
        'speech': 'Dinner is ready',
        'volume': 30,
      });
      await tester.tap(find.byKey(const ValueKey('sonos-announce-file')));
      await tester.pumpAndSettle();
      expect(_args(engine, 'sonos.announce').last, {
        'id': 'kitchen',
        'path': '/data/user/0/app/cache/chime.mp3',
        'volume': 30,
      });
    });

    testWidgets('screenshot', (tester) async {
      final engine = sonosEngine();
      await _pump(
        tester,
        engine,
        const SonosPage(id: 'kitchen'),
        size: const Size(1080, 4200),
      );
      await _shot(tester, 'sonos_page');
    });
  });
}
