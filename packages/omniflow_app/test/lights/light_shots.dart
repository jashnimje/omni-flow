import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:omniflow_app/state/providers.dart';
import 'package:omniflow_app/ui/theme.dart';

import '../fake_engine.dart';

/// Where the screenshots go, outside the repo.
final shotsDir = Directory('${Platform.environment['HOME']}/scratch/tv_media');

final _frame = GlobalKey();

/// Real fonts, so the screenshots show words and icons, not boxes.
Future<void> loadShotFonts() async {
  final flutter = Platform.environment['FLUTTER_ROOT'];
  final material = '$flutter/bin/cache/artifacts/material_fonts';
  final fonts = <(String, String)>[
    if (flutter != null)
      for (final w in ['Regular', 'Medium', 'Bold'])
        ('Roboto', '$material/Roboto-$w.ttf'),
    if (flutter != null)
      ('MaterialIcons', '$material/MaterialIcons-Regular.otf'),
  ];
  final cache = Directory(
    '${Platform.environment['HOME']}/.pub-cache/hosted/pub.dev',
  );
  if (cache.existsSync()) {
    for (final d in cache.listSync().whereType<Directory>()) {
      if (d.path.contains('material_symbols_icons-')) {
        fonts.add((
          'packages/material_symbols_icons/MaterialSymbolsRounded',
          '${d.path}/lib/fonts/MaterialSymbolsRounded.ttf',
        ));
      }
    }
  }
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

/// Saves what the screen shows now as `~/scratch/tv_media/lights-<name>.png`.
Future<void> shot(WidgetTester tester, String name) async {
  await tester.runAsync(() async {
    final boundary =
        _frame.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(
      pixelRatio: tester.view.devicePixelRatio,
    );
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    shotsDir.createSync(recursive: true);
    File('${shotsDir.path}/lights-$name.png')
        .writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

/// [page] pushed over a root at a phone's size, in a frame [shot]
/// captures.
Future<void> pumpLightScreen(
  WidgetTester tester,
  FakeEngine engine,
  Widget page, {
  List<Override> overrides = const [],
  double height = 2340,
}) async {
  tester.view.physicalSize = Size(1080, height);
  tester.view.devicePixelRatio = 2.625;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    RepaintBoundary(
      key: _frame,
      child: ProviderScope(
        overrides: [
          engineConnectionProvider.overrideWithValue(engine),
          ...overrides,
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: _withRobotoButtons(omniTheme(brightness: Brightness.dark)),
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

/// Button labels name no font family, so the test font would draw them as
/// boxes. The screenshots give them Roboto, the font the phone uses.
ThemeData _withRobotoButtons(ThemeData t) {
  WidgetStatePropertyAll<TextStyle> roboto(TextStyle s) =>
      WidgetStatePropertyAll(s.copyWith(fontFamily: 'Roboto'));
  return t.copyWith(
    // A button's own style takes the label from the text theme.
    textTheme: t.textTheme.apply(fontFamily: 'Roboto'),
    filledButtonTheme: FilledButtonThemeData(
      style: t.filledButtonTheme.style?.copyWith(
        textStyle: roboto(OmniText.button),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: t.outlinedButtonTheme.style?.copyWith(
        textStyle: roboto(OmniText.button),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: t.textButtonTheme.style?.copyWith(
        textStyle: roboto(OmniText.label),
      ),
    ),
  );
}
