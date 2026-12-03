import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omniflow_app/state/providers.dart';
import 'package:omniflow_app/ui/boards/firmware_sheet.dart';

import '../fake_engine.dart';
import '../screen_harness.dart';
import '../tv_fixtures.dart' show FakePhoneFiles;

class _Opener extends StatelessWidget {
  const _Opener();

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: TextButton(
        key: const ValueKey('open'),
        onPressed: () => showFirmwareSheet(context),
        child: const Text('open'),
      ),
    ),
  );
}

void main() {
  late FakeEngine engine;

  setUp(() {
    engine = FakeEngine();
    engine.answers['board.ports'] = {
      'ok': true,
      // A computer's port: the desktop app flashes through it now.
      'ports': ['/dev/cu.usbserial-0001'],
      'canFlash': true,
    };
    engine.answerers['board.flash'] = (args) => {
      'ok': true,
      'chip': 'esp32s3',
      'bytes': 1000,
      'ms': 4200,
    };
  });

  testWidgets(
    'your own ESP32 file goes to any ESP32 chip, erased first when asked',
    (tester) async {
      final files = FakePhoneFiles(
        files: [(name: 'app.ino.merged.bin', path: '/tmp/app.bin')],
      );
      await pumpScreen(
        tester,
        engine,
        const _Opener(),
        overrides: [phoneFilesProvider.overrideWithValue(files)],
      );
      await tester.tap(find.byKey(const ValueKey('open')));
      await tester.pumpAndSettle();
      expect(find.text('The board on USB'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('fw-own')));
      await tester.pumpAndSettle();
      expect(find.textContaining('S2, S3, C3 or C6'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('fw-erase')),
          matching: find.byType(Switch),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('fw-write')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Write it'));
      await tester.pumpAndSettle();
      expect(engine.callsOf('board.flash').single.$2, {
        'port': '/dev/cu.usbserial-0001',
        'chip': 'esp',
        'file': '/tmp/app.bin',
        'erase': true,
      });
    },
  );

  testWidgets('an Uno has no erase step', (tester) async {
    await pumpScreen(tester, engine, const _Opener());
    await tester.tap(find.byKey(const ValueKey('open')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('fw-erase')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('fw-chip-uno')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('fw-erase')), findsNothing);
  });
}
