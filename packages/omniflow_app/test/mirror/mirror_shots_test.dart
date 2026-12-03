import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omniflow_app/state/providers.dart';
import 'package:omniflow_app/ui/theme.dart';
import 'package:omniflow_app/ui/tv/tv_controller.dart';
import 'package:omniflow_app/ui/tv/tv_mirror.dart';

import '../fake_engine.dart';
import 'tv_mirror_test.dart' show FakeDecoder;

/// Screenshots of the mirror page, written to ~/scratch/tv_media only when
/// OMNI_SHOTS is set:
///
///     OMNI_SHOTS=1 flutter test test/mirror/mirror_shots_test.dart
///
/// A test cannot draw a platform texture, so the picture area is black.
void main() {
  final on = Platform.environment['OMNI_SHOTS'] != null;
  final dir = Directory('${Platform.environment['HOME']}/scratch/tv_media');
  final frame = GlobalKey();

  Future<void> fonts() async {
    final flutter = Platform.environment['FLUTTER_ROOT'];
    final loaders = <String, FontLoader>{};
    void add(String family, String path) {
      final file = File(path);
      if (!file.existsSync()) return;
      final bytes = file.readAsBytesSync();
      (loaders[family] ??= FontLoader(
        family,
      )).addFont(Future.value(ByteData.view(bytes.buffer)));
    }

    if (flutter != null) {
      final material = '$flutter/bin/cache/artifacts/material_fonts';
      for (final w in ['Regular', 'Medium', 'Bold']) {
        add('Roboto', '$material/Roboto-$w.ttf');
        add('FlutterTest', '$material/Roboto-$w.ttf');
      }
      add('MaterialIcons', '$material/MaterialIcons-Regular.otf');
    }
    final cache = Directory(
      '${Platform.environment['HOME']}/.pub-cache/hosted/pub.dev',
    );
    if (cache.existsSync()) {
      for (final d in cache.listSync().whereType<Directory>()) {
        if (d.path.contains('material_symbols_icons-')) {
          add(
            'packages/material_symbols_icons/MaterialSymbolsRounded',
            '${d.path}/lib/fonts/MaterialSymbolsRounded.ttf',
          );
        }
      }
    }
    for (final l in loaders.values) {
      await l.load();
    }
  }

  Future<void> shot(WidgetTester tester, String name) async {
    await tester.runAsync(() async {
      final boundary =
          frame.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 3);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      dir.createSync(recursive: true);
      File('${dir.path}/mirror-page-$name.png')
          .writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  Future<FakeEngine> pump(WidgetTester tester, FakeDecoder decoder) async {
    await tester.runAsync(fonts);
    tester.view
      ..physicalSize = const Size(1236, 2700)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final engine = FakeEngine();
    var frames = 0;
    engine.answers['tv.mirror.start'] = {
      'ok': true,
      'session': 'mirror-1',
      'width': 1280,
      'height': 720,
      'socket': '/data/user/0/app/files/omniflow/mirror/0123456789abcdef.sock',
      'token': 'ab' * 32,
    };
    engine.answerers['tv.mirror.status'] = (_) => {
      'ok': true,
      'frames': frames += 30,
      'seconds': frames / 30,
    };
    final tv = TvController(
      client: engine,
      id: 'lounge_tv',
      poll: const Duration(hours: 1),
    );
    addTearDown(tv.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [engineConnectionProvider.overrideWithValue(engine)],
        child: RepaintBoundary(
          key: frame,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: omniTheme(brightness: Brightness.dark),
            home: TvMirrorPage(
              key: ObjectKey(decoder),
              tv: tv,
              decoder: decoder,
              serverFile: () async => '/tmp/scrcpy-server-v5.0.1',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return engine;
  }

  testWidgets('live, ended and desktop', (tester) async {
    final engine = await pump(tester, FakeDecoder());
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    await shot(tester, 'live');
    engine.eventsOut.add({
      'event': 'tv.mirror.ended',
      'session': 'mirror-1',
      'reason': 'connection_lost',
    });
    await tester.pumpAndSettle();
    await shot(tester, 'ended');
    await pump(tester, FakeDecoder(available: false));
    await shot(tester, 'desktop');
  }, skip: !on);
}
