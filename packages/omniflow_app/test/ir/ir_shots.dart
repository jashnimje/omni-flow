import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omniflow_app/ui/ir/ir_add_page.dart';
import 'package:omniflow_app/ui/ir/ir_remote_page.dart';

import '../screen_harness.dart';
import 'ir_fixtures.dart';

/// Writes a PNG of each IR screen to ~/scratch/tv_media/ (or
/// OMNI_SHOTS_DIR), with Roboto from the Flutter SDK and Material Symbols
/// from the pub cache. Not part of the suite (no _test suffix). Run with
/// `flutter test test/ir/ir_shots.dart`. A label with no font family of
/// its own (a button's) still draws in the test font's boxes.
void main() {
  final home = Platform.environment['HOME'] ?? '.';
  final out = Directory(
    Platform.environment['OMNI_SHOTS_DIR'] ?? '$home/scratch/tv_media',
  );

  setUpAll(() async {
    final flutterRoot =
        Platform.environment['FLUTTER_ROOT'] ?? '/opt/homebrew/share/flutter';
    final fonts = '$flutterRoot/bin/cache/artifacts/material_fonts';
    // Text with no family of its own (a button's label) uses the test
    // font, so Roboto stands in for it too.
    for (final family in ['Roboto', 'FlutterTest']) {
      final roboto = FontLoader(family);
      for (final f in ['Regular', 'Medium', 'Bold']) {
        final file = File('$fonts/Roboto-$f.ttf');
        if (file.existsSync()) {
          roboto.addFont(
            Future.value(ByteData.sublistView(file.readAsBytesSync())),
          );
        }
      }
      await roboto.load();
    }
    final symbols = Directory('$home/.pub-cache/hosted/pub.dev')
        .listSync()
        .whereType<Directory>()
        .where((d) => d.path.contains('material_symbols_icons-'))
        .map((d) => File('${d.path}/lib/fonts/MaterialSymbolsRounded.ttf'))
        .where((f) => f.existsSync())
        .firstOrNull;
    if (symbols != null) {
      final loader = FontLoader(
        'packages/material_symbols_icons/MaterialSymbolsRounded',
      )..addFont(Future.value(ByteData.sublistView(symbols.readAsBytesSync())));
      await loader.load();
    }
    out.createSync(recursive: true);
  });

  Future<void> shot(WidgetTester tester, String name) async {
    await tester.pumpAndSettle();
    final boundary = tester.firstRenderObject<RenderRepaintBoundary>(
      find.byType(RepaintBoundary).first,
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 1);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('${out.path}/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    final f = find.byKey(ValueKey(key));
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  // A phone screen, 412 x 915 dp at 3x.
  const size = Size(1236, 2745);

  testWidgets('add flow screens', (tester) async {
    final engine = irEngine(status: irStatus(board: true));
    await pumpScreen(tester, engine, const IrAddPage(), size: size);
    await tapKey(tester, 'ir-kind-tv');
    await shot(tester, 'ir-add-1-what');
    await tapKey(tester, 'ir-add-primary-1');
    await shot(tester, 'ir-add-2-brand');
    await tapKey(tester, 'ir-brand-Philips');
    await tapKey(tester, 'ir-send-test');
    await shot(tester, 'ir-add-3-test');
    await tapKey(tester, 'ir-did-not-react');
    await tapKey(tester, 'ir-send-test');
    await tapKey(tester, 'ir-did-not-react');
    await shot(tester, 'ir-add-3-no-codes');
  });

  testWidgets('learn-only brand', (tester) async {
    await pumpScreen(tester, irEngine(), const IrAddPage(), size: size);
    await tapKey(tester, 'ir-kind-tv');
    await tapKey(tester, 'ir-add-primary-1');
    await tapKey(tester, 'ir-brand-Hisense');
    await shot(tester, 'ir-add-2-learn-only');
  });

  testWidgets('name step', (tester) async {
    await pumpScreen(tester, irEngine(), const IrAddPage(), size: size);
    await tapKey(tester, 'ir-kind-tv');
    await tapKey(tester, 'ir-add-primary-1');
    await tapKey(tester, 'ir-brand-Samsung');
    await tapKey(tester, 'ir-send-test');
    await tapKey(tester, 'ir-add-primary-3');
    await shot(tester, 'ir-add-4-name');
  });

  testWidgets('remote screens', (tester) async {
    await pumpScreen(
      tester,
      irEngine(),
      const IrRemotePage(id: 'living_tv'),
      size: const Size(1236, 4200),
    );
    await shot(tester, 'ir-remote-tv');
  });

  testWidgets('ac screen', (tester) async {
    await pumpScreen(
      tester,
      irEngine(),
      const IrRemotePage(id: 'bedroom_ac'),
      size: size,
    );
    await shot(tester, 'ir-remote-ac');
  });

  testWidgets('hidden on a phone with no IR blaster', (tester) async {
    await pumpScreen(
      tester,
      irEngine(status: irStatus(hasEmitter: false)),
      const IrAddPage(),
      size: size,
    );
    await shot(tester, 'ir-add-nothing-sends');
  });
}
