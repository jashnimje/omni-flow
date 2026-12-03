import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omniflow_app/state/providers.dart';
import 'package:omniflow_app/ui/media/library/library_page.dart';
import 'package:omniflow_app/ui/media/library/plex_link_sheet.dart';
import 'package:omniflow_app/ui/theme.dart';

import '../../fake_engine.dart';

/// Where the screenshots go, outside the repo.
final _shots = Directory('${Platform.environment['HOME']}/scratch/tv_media');

final _frame = GlobalKey();

/// Real fonts, so the screenshots show words and icons, not boxes.
Future<void> _loadFonts() async {
  final flutter = Platform.environment['FLUTTER_ROOT'];
  final fonts = [
    if (flutter != null) ...[
      (
        'Roboto',
        '$flutter/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf',
      ),
      (
        'Roboto',
        '$flutter/bin/cache/artifacts/material_fonts/Roboto-Medium.ttf',
      ),
      ('Roboto', '$flutter/bin/cache/artifacts/material_fonts/Roboto-Bold.ttf'),
    ],
  ];
  final symbols =
      Directory('${Platform.environment['HOME']}/.pub-cache/hosted/pub.dev')
          .listSync()
          .whereType<Directory>()
          .where((d) => d.path.contains('material_symbols_icons-'));
  for (final d in symbols) {
    fonts.add((
      'packages/material_symbols_icons/MaterialSymbolsRounded',
      '${d.path}/lib/fonts/MaterialSymbolsRounded.ttf',
    ));
  }
  // A style with no family falls back to the test font, so Roboto goes in
  // under that name too.
  fonts.addAll([
    for (final (family, path) in [...fonts])
      if (family == 'Roboto') ('FlutterTest', path),
  ]);
  final byFamily = <String, FontLoader>{};
  for (final (family, path) in fonts) {
    final file = File(path);
    if (!file.existsSync()) continue;
    final bytes = file.readAsBytesSync();
    (byFamily[family] ??= FontLoader(
      family,
    )).addFont(Future.value(ByteData.view(bytes.buffer)));
  }
  for (final loader in byFamily.values) {
    await loader.load();
  }
}

/// Saves what the screen shows now as `~/scratch/tv_media/<name>.png`.
Future<void> _shot(WidgetTester tester, String name) async {
  await tester.runAsync(() async {
    final boundary =
        _frame.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(
      pixelRatio: tester.view.devicePixelRatio,
    );
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    _shots.createSync(recursive: true);
    File('${_shots.path}/library-$name.png')
        .writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

/// [page] pushed over a root, at a phone's size, in a frame the
/// screenshots capture.
Future<void> _pump(WidgetTester tester, FakeEngine engine, Widget page) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 2.625;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    RepaintBoundary(
      key: _frame,
      child: ProviderScope(
        overrides: [engineConnectionProvider.overrideWithValue(engine)],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: omniTheme(brightness: Brightness.dark),
          scaffoldMessengerKey: messengerKey,
          home: _Root(page: page),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pumpAndSettle();
}

class _Root extends StatefulWidget {
  const _Root({required this.page});

  final Widget page;

  @override
  State<_Root> createState() => _RootState();
}

class _RootState extends State<_Root> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => widget.page));
    });
  }

  @override
  Widget build(BuildContext context) => const Scaffold(
    body: Center(child: Text('root', key: ValueKey('root'))),
  );
}

/// A Plex server the way the engine's `media.*` commands answer for one:
/// two libraries, a show with a season, a film, two players with one
/// playing.
FakeEngine _plex({bool linked = true, List<Map<String, Object?>>? players}) {
  final engine = FakeEngine();
  engine.answers['media.state'] = {
    'ok': true,
    'id': 'plex',
    'backend': 'plex',
    'features': [
      'nowPlaying',
      'control',
      'seek',
      'volume',
      'browse',
      'playItem',
      'players',
    ],
    'nowPlaying': {
      'state': 'playing',
      'title': 'Pilot',
      'artist': 'Space Show',
      'album': 'Season 1',
      'app': 'Plex for Android (TV)',
      'positionMs': 612000,
      'durationMs': 1800000,
      'volume': 60,
      'player': 'tv-1',
    },
  };
  engine.answers['media.players'] = {
    'ok': true,
    'id': 'plex',
    'players':
        players ??
        [
          {
            'id': 'tv-1',
            'name': 'Living Room TV',
            'product': 'Plex for Android (TV)',
            'state': 'playing',
          },
          {
            'id': 'phone-2',
            'name': 'Kitchen Phone',
            'product': 'Plex for Android (Mobile)',
          },
        ],
  };
  engine.answerers['media.browse'] = (args) {
    if (!linked) {
      return {
        'ok': false,
        'error': {
          'type': 'needs_user',
          'message': 'plex has no Plex token yet. Link it first',
        },
      };
    }
    final query = args['query'];
    final items = switch ((args['parent'], query)) {
      (_, 'bunny') => [
        {
          'id': '10',
          'title': 'Big Buck Bunny',
          'kind': 'movie',
          'subtitle': '2008',
          'playable': true,
          'browsable': false,
          'durationMs': 596000,
        },
      ],
      (_, final String _) => const <Map<String, Object?>>[],
      (null, _) => [
        {
          'id': 'section/1',
          'title': 'Films',
          'kind': 'library',
          'subtitle': 'Films',
          'browsable': true,
        },
        {
          'id': 'section/2',
          'title': 'Series',
          'kind': 'library',
          'subtitle': 'TV shows',
          'browsable': true,
        },
      ],
      ('section/1', _) => [
        {
          'id': '10',
          'title': 'Big Buck Bunny',
          'kind': 'movie',
          'subtitle': '2008',
          'playable': true,
          'durationMs': 596000,
        },
        {
          'id': '11',
          'title': 'Sintel',
          'kind': 'movie',
          'subtitle': '2010',
          'playable': true,
          'durationMs': 888000,
        },
      ],
      ('section/2', _) => [
        {
          'id': '20',
          'title': 'Space Show',
          'kind': 'show',
          'subtitle': '2020',
          'browsable': true,
        },
      ],
      _ => const <Map<String, Object?>>[],
    };
    return {
      'ok': true,
      'id': 'plex',
      'parent': ?args['parent'],
      'items': items,
    };
  };
  engine.answers['media.play'] = {'ok': true, 'id': 'plex'};
  return engine;
}

List<Map<String, Object?>> _browses(FakeEngine engine) => [
  for (final (_, args) in engine.callsOf('media.browse')) args,
];

void main() {
  setUpAll(_loadFonts);

  testWidgets('opens on the libraries, the playing player chosen, with its '
      'now playing card', (tester) async {
    final engine = _plex();
    await _pump(tester, engine, const LibraryPage(id: 'plex', name: 'Plex'));
    expect(find.text('Living Room TV'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('library-now-playing-tv-1')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('np-title')), findsOneWidget);
    expect(
      engine.callsOf('media.state').any((c) => c.$2['player'] == 'tv-1'),
      isTrue,
      reason: 'the card asks about the chosen player',
    );
    expect(
      find.byKey(const ValueKey('library-item-section/1')),
      findsOneWidget,
    );
    expect(find.text('Everything'), findsOneWidget);
    expect(_browses(engine).single, {'id': 'plex'});
    await _shot(tester, '1-plex-top');
  });

  testWidgets('a folder opens, back goes up one, and an item plays on the '
      'chosen player', (tester) async {
    final engine = _plex();
    await _pump(tester, engine, const LibraryPage(id: 'plex', name: 'Plex'));
    await tester.tap(find.byKey(const ValueKey('library-item-section/1')));
    await tester.pumpAndSettle();
    expect(_browses(engine).last, {'id': 'plex', 'parent': 'section/1'});
    expect(find.text('Films'), findsWidgets);
    expect(find.text('Sintel'), findsOneWidget);
    expect(find.text('2010 · 15 min'), findsOneWidget);
    await _shot(tester, '2-plex-folder');
    await tester.tap(find.byKey(const ValueKey('library-item-11')));
    await tester.pumpAndSettle();
    expect(engine.callsOf('media.play').single.$2, {
      'id': 'plex',
      'item': '11',
      'player': 'tv-1',
    });
    expect(find.text('Playing Sintel on Living Room TV'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(_browses(engine).last, {'id': 'plex'});
    expect(find.byKey(const ValueKey('library-page')), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('root')), findsOneWidget);
  });

  testWidgets('search sends the words, Up clears it', (tester) async {
    final engine = _plex();
    await _pump(tester, engine, const LibraryPage(id: 'plex'));
    await tester.enterText(
      find.byKey(const ValueKey('library-search')),
      'bunny',
    );
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(_browses(engine).last, {'id': 'plex', 'query': 'bunny'});
    expect(find.text('Results for "bunny"'), findsOneWidget);
    expect(find.text('Big Buck Bunny'), findsOneWidget);
    await _shot(tester, '3-plex-search');
    await tester.enterText(find.byKey(const ValueKey('library-search')), 'zzz');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.text('Nothing matches'), findsOneWidget);
    await tester.tap(find.text('Up'));
    await tester.pumpAndSettle();
    expect(_browses(engine).last, {'id': 'plex'});
    expect(find.text('Everything'), findsOneWidget);
  });

  testWidgets('the player picker lists the players and switches the card', (
    tester,
  ) async {
    final engine = _plex();
    await _pump(tester, engine, const LibraryPage(id: 'plex'));
    await tester.tap(find.byKey(const ValueKey('library-player')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('library-player-phone-2')),
      findsOneWidget,
    );
    await _shot(tester, '4-plex-players');
    await tester.tap(find.byKey(const ValueKey('library-player-phone-2')));
    await tester.pumpAndSettle();
    expect(find.text('Kitchen Phone'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('library-now-playing-phone-2')),
      findsOneWidget,
    );
  });

  testWidgets('with no player chosen, playing asks for one first', (
    tester,
  ) async {
    final engine = _plex(
      players: [
        {'id': 'tv-1', 'name': 'Living Room TV'},
        {'id': 'phone-2', 'name': 'Kitchen Phone'},
      ],
    );
    await _pump(tester, engine, const LibraryPage(id: 'plex'));
    expect(find.text('Choose a player'), findsOneWidget);
    expect(find.text('2 players open'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('library-search')),
      'bunny',
    );
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('library-item-10')));
    await tester.pumpAndSettle();
    expect(engine.callsOf('media.play'), isEmpty);
    await tester.tap(find.byKey(const ValueKey('library-player-phone-2')));
    await tester.pumpAndSettle();
    expect(engine.callsOf('media.play').single.$2, {
      'id': 'plex',
      'item': '10',
      'player': 'phone-2',
    });
  });

  testWidgets('a Plex server with no token offers the link, and linking '
      'reloads', (tester) async {
    var linked = false;
    final engine = _plex(linked: false);
    engine.answers['plex.link.start'] = {
      'ok': true,
      'id': 'plex',
      'code': 'pincode0123456789abcdefgh',
      'linkUrl': 'https://app.plex.tv/auth#?clientID=abc&code=pincode0123456789abcdefgh',
      'expires': '2026-12-03T11:00:00.000Z',
    };
    engine.answerers['plex.link.finish'] = (_) => linked
        ? {'ok': true, 'id': 'plex', 'linked': true}
        : {
            'ok': false,
            'error': {'type': 'needs_user', 'message': 'sign in first'},
          };
    await _pump(tester, engine, const LibraryPage(id: 'plex', name: 'Plex'));
    expect(find.byKey(const ValueKey('library-needs-link')), findsOneWidget);
    await _shot(tester, '5-plex-not-linked');
    await tester.tap(find.byKey(const ValueKey('library-link')));
    await tester.pumpAndSettle();
    expect(engine.callsOf('plex.link.start').single.$2, {'id': 'plex'});
    expect(find.byKey(const ValueKey('plex-link-code')), findsOneWidget);
    await _shot(tester, '6-plex-link-sheet');
    await tester.tap(find.text('I have signed in'));
    await tester.pumpAndSettle();
    expect(engine.callsOf('plex.link.finish'), hasLength(1));
    expect(find.byKey(const ValueKey('plex-link-code')), findsOneWidget);
    linked = true;
    engine.answerers['media.browse'] = _plex().answerers['media.browse']!;
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(engine.callsOf('plex.link.finish'), hasLength(2));
    expect(find.byKey(const ValueKey('plex-link-code')), findsNothing);
    expect(find.text('Plex account linked'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('library-item-section/1')),
      findsOneWidget,
    );
  });

  testWidgets('the link sheet opens the sign-in link it was given', (
    tester,
  ) async {
    final engine = FakeEngine();
    engine.answers['plex.link.start'] = {
      'ok': true,
      'code': 'c0de',
      'linkUrl': 'https://app.plex.tv/auth#?code=c0de',
      'expires': '2026-12-03T11:00:00.000Z',
    };
    engine.answers['plex.link.finish'] = {
      'ok': false,
      'error': {'type': 'needs_user', 'message': 'sign in first'},
    };
    final opened = <Uri>[];
    await _pump(
      tester,
      engine,
      Scaffold(
        body: PlexLinkSheet(id: 'plex', open: (link) async => opened.add(link)),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('plex-link-open')));
    await tester.pumpAndSettle();
    expect(opened, [Uri.parse('https://app.plex.tv/auth#?code=c0de')]);
  });

  testWidgets('Kodi: its one player is chosen, and its folders browse', (
    tester,
  ) async {
    final engine = FakeEngine();
    engine.answers['media.state'] = {
      'ok': true,
      'id': 'kodi',
      'backend': 'kodi',
      'features': [
        'nowPlaying',
        'control',
        'seek',
        'volume',
        'playUrl',
        'browse',
        'playItem',
        'players',
      ],
      'nowPlaying': {
        'state': 'paused',
        'title': 'Opening',
        'artist': 'The Band',
        'album': 'First Album',
        'positionMs': 42000,
        'durationMs': 215000,
        'volume': 80,
        'muted': false,
      },
    };
    engine.answers['media.players'] = {
      'ok': true,
      'players': [
        {
          'id': 'kodi',
          'name': 'Den Kodi',
          'product': 'Kodi',
          'state': 'playing',
        },
      ],
    };
    engine.answers['media.browse'] = {
      'ok': true,
      'items': [
        {
          'id': 'movies',
          'title': 'Films',
          'kind': 'library',
          'browsable': true,
        },
        {
          'id': 'tvshows',
          'title': 'TV shows',
          'kind': 'library',
          'browsable': true,
        },
        {
          'id': 'albums',
          'title': 'Music',
          'kind': 'library',
          'browsable': true,
        },
        {
          'id': 'album:7',
          'title': 'First Album',
          'kind': 'album',
          'subtitle': 'The Band',
          'playable': true,
          'browsable': true,
        },
        {
          'id': 'sources:video',
          'title': 'Video files',
          'kind': 'folder',
          'browsable': true,
        },
      ],
    };
    await _pump(
      tester,
      engine,
      const LibraryPage(id: 'kodi', name: 'Den Kodi'),
    );
    expect(find.text('Den Kodi'), findsWidgets);
    expect(
      find.byKey(const ValueKey('library-now-playing-kodi')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('np-play')), findsOneWidget);
    await _shot(tester, '7-kodi');
    await tester.tap(find.byKey(const ValueKey('library-play-album:7')));
    await tester.pumpAndSettle();
    expect(engine.callsOf('media.play').single.$2, {
      'id': 'kodi',
      'item': 'album:7',
      'player': 'kodi',
    });
  });

  testWidgets('an empty folder says so and keeps the player', (tester) async {
    final engine = _plex();
    engine.answerers['media.browse'] = (args) => {
      'ok': true,
      'items': const [],
    };
    await _pump(tester, engine, const LibraryPage(id: 'plex'));
    expect(find.byKey(const ValueKey('library-empty')), findsOneWidget);
    expect(find.byKey(const ValueKey('library-player')), findsOneWidget);
  });

  testWidgets('a server that does not answer shows the error with Try again', (
    tester,
  ) async {
    final engine = _plex();
    var down = true;
    engine.answerers['media.browse'] = (args) => down
        ? {
            'ok': false,
            'error': {'type': 'timeout', 'message': 'plex did not answer'},
          }
        : {'ok': true, 'items': const []};
    await _pump(tester, engine, const LibraryPage(id: 'plex'));
    expect(find.text('Try again'), findsOneWidget);
    down = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('library-empty')), findsOneWidget);
  });
}
