import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:omniflow_app/service/ble.dart';
import 'package:omniflow_app/service/pico_drive.dart';
import 'package:omniflow_app/service/sample_images.dart';
import 'package:omniflow_app/state/providers.dart';
import 'package:omniflow_app/tools/ble/adverts.dart';
import 'package:omniflow_app/tools/samples/sample_index.dart';
import 'package:omniflow_app/ui/tools/ble_scanner_page.dart';
import 'package:omniflow_app/ui/tools/sample_flash.dart';
import 'package:omniflow_app/ui/tools/samples_page.dart';
import 'package:omniflow_app/ui/tools/serial_ports_page.dart';
import 'package:omniflow_app/ui/tools/terminal_screen.dart';
import 'package:omniflow_app/ui/tools/tool_providers.dart';
import 'package:omniflow_app/ui/make/make_screen.dart';

import '../fake_engine.dart';
import '../screen_harness.dart';
import '../section_helpers.dart';

class _Source extends TerminalSource {
  final incomingOut = StreamController<List<int>>.broadcast();
  final endedOut = StreamController<String>.broadcast();
  final sent = <List<int>>[];
  int? opened;
  final bauds = <int>[];
  var resets = 0;

  @override
  Future<String?> open(int baud) async {
    opened = baud;
    return null;
  }

  @override
  Stream<List<int>> get incoming => incomingOut.stream;

  @override
  Stream<String> get ended => endedOut.stream;

  @override
  Future<String?> send(List<int> bytes) async {
    sent.add(bytes);
    return null;
  }

  @override
  bool get hasBaud => true;

  @override
  bool get canReset => true;

  @override
  Future<String?> setBaud(int baud) async {
    bauds.add(baud);
    return null;
  }

  @override
  Future<String?> reset() async {
    resets++;
    return null;
  }

  @override
  Future<void> close() async {}

  void say(String text) => incomingOut.add(utf8.encode(text));
}

class _Radio implements BleRadio {
  _Radio({this.ready = BleReady.ready});

  final BleReady ready;
  final adverts = StreamController<BleAdvert>.broadcast();

  @override
  Future<BleReady> prepare() async => ready;

  @override
  Stream<BleAdvert> scan() => adverts.stream;

  @override
  Future<BleUartLink> connectUart(String id) => throw StateError('none');
}

class _Images implements SampleImages {
  final asked = <String>[];

  @override
  Future<Uint8List> image(
    String name, {
    void Function(double)? onProgress,
  }) async {
    asked.add(name);
    onProgress?.call(1);
    return Uint8List.fromList(List.filled(64, 7));
  }
}

class _Drive implements PicoDrive {
  Uint8List? written;

  @override
  Future<PicoDriveFind> find() async => (found: true, drives: 1);

  @override
  Future<PicoDrivePick?> pick() async => (uri: 'content://rpi-rp2', pico: true);

  @override
  Future<void> write(String uri, Uint8List image) async => written = image;
}

/// The assets read straight from the package folder: a test cannot wait
/// on the isolate the real bundle reads big files with.
class _FileBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async =>
      ByteData.sublistView(File(key).readAsBytesSync());

  @override
  Future<String> loadString(String key, {bool cache = true}) async =>
      File(key).readAsStringSync();
}

Uint8List _hex(String s) {
  final c = s.replaceAll(' ', '');
  return Uint8List.fromList([
    for (var i = 0; i < c.length; i += 2)
      int.parse(c.substring(i, i + 2), radix: 16),
  ]);
}

void main() {
  late FakeEngine engine;
  late MemoryTerminalPrefsStore prefs;
  late List<String> shared;

  setUp(() {
    engine = FakeEngine();
    prefs = MemoryTerminalPrefsStore();
    shared = [];
  });

  List<Override> overrides({
    BleRadio? radio,
    SampleImages? images,
    FlashRoute route = FlashRoute.phone,
    PicoDrive? drive,
  }) => [
    terminalPrefsStoreProvider.overrideWithValue(prefs),
    shareTextProvider.overrideWithValue((text, _) async => shared.add(text)),
    bleRadioProvider.overrideWithValue(radio ?? _Radio()),
    sampleImagesProvider.overrideWithValue(images ?? _Images()),
    flashRouteProvider.overrideWithValue(route),
    if (drive != null) picoDriveProvider.overrideWithValue(drive),
    sampleBundleProvider.overrideWithValue(_FileBundle()),
    sampleTempDirProvider.overrideWithValue(() async => Directory.systemTemp),
  ];

  testWidgets('Make reaches every tool, and pinouts draw', (tester) async {
    await pumpScreen(
      tester,
      engine,
      const MakeScreen(),
      overrides: overrides(),
    );
    // Calculators and pinouts are one tap away, under Look things up.
    await openSectionKey(tester, 'make-look-up');
    for (final k in [
      'tools-terminal',
      'tools-ble',
      'tools-samples',
      'tools-firmware',
      'tools-calc',
      'tools-pinouts',
    ]) {
      expect(find.byKey(ValueKey(k)), findsOneWidget, reason: k);
    }
    await tester.tap(find.byKey(const ValueKey('tools-pinouts')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pinout-esp32c3')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pinout-esp32c3')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pinout-board-esp32c3')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('pin 4, IO2')), findsOneWidget);
    expect(find.textContaining('keep free'), findsWidgets);
  });

  testWidgets('Make says an iPhone has no serial terminal', (tester) async {
    await pumpScreen(
      tester,
      engine,
      const MakeScreen(),
      overrides: overrides(route: FlashRoute.none),
    );
    expect(find.textContaining('Not on an iPhone'), findsOneWidget);
  });

  group('serial terminal', () {
    testWidgets('lists USB and Bluetooth ports and opens one', (tester) async {
      engine.answers['serial.ports'] = {
        'ok': true,
        'ports': [
          {
            'path': 'usb:1a86:7523',
            'kind': 'usb',
            'name': 'USB serial',
            'maker': 'QinHeng',
          },
          {
            'path': 'bt:98:D3:31:F5:2A:10',
            'kind': 'bluetooth',
            'name': 'HC-05',
          },
        ],
      };
      await pumpScreen(
        tester,
        engine,
        const SerialPortsPage(),
        overrides: overrides(),
      );
      expect(find.text('On USB'), findsOneWidget);
      expect(find.text('HC-05'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('port-usb:1a86:7523')));
      await tester.pumpAndSettle();
      final open = engine.calls.lastWhere((c) => c.$1 == 'serial.open');
      expect(open.$2, {'port': 'usb:1a86:7523', 'baud': 115200});

      engine.eventsOut.add({
        'event': 'serial.data',
        'port': 'usb:1a86:7523',
        'data': base64.encode(utf8.encode('hello from the board\n')),
      });
      await tester.pumpAndSettle();
      expect(
        find.textContaining('hello from the board', findRichText: true),
        findsOneWidget,
      );

      await tester.enterText(
        find.byKey(const ValueKey('term-input')),
        'status',
      );
      await tester.tap(find.byKey(const ValueKey('term-send')));
      await tester.pumpAndSettle();
      final write = engine.calls.lastWhere((c) => c.$1 == 'serial.write');
      expect(utf8.decode(base64.decode('${write.$2['data']}')), 'status\n');

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(engine.calls.where((c) => c.$1 == 'serial.close'), hasLength(1));
    });

    testWidgets('no port says how to plug a board in', (tester) async {
      engine.answers['serial.ports'] = {'ok': true, 'ports': <Object>[]};
      await pumpScreen(
        tester,
        engine,
        const SerialPortsPage(),
        overrides: overrides(),
      );
      expect(find.byKey(const ValueKey('ports-none')), findsOneWidget);
      expect(find.textContaining('data cable'), findsOneWidget);
    });

    testWidgets(
      'plots numbers, shows hex, sends saved commands and shares the log',
      (tester) async {
        final source = _Source();
        await pumpScreen(
          tester,
          engine,
          TerminalScreen(title: 'Desk board', source: source),
          overrides: overrides(),
        );
        expect(source.opened, 115200);
        source
          ..say('temp: 21.5 humidity: 40\n')
          ..say('temp: 22.0 humidity: 41\n');
        await tester.pumpAndSettle();
        expect(
          find.textContaining('temp: 22.0', findRichText: true),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const ValueKey('term-plot')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('plotter')), findsOneWidget);
        expect(find.text('temp 22'), findsOneWidget);
        expect(find.text('humidity 41'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('term-plot')));
        await tester.pumpAndSettle();

        // A saved command is sent with the line ending.
        await tester.tap(find.byKey(const ValueKey('term-saved-1')));
        await tester.pumpAndSettle();
        expect(utf8.decode(source.sent.last), 'status\n');

        // Settings: hex view, CR LF and a new speed.
        await tester.tap(find.byKey(const ValueKey('term-settings')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('term-baud-9600')));
        await tester.tap(find.byKey(const ValueKey('term-ending-crlf')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byKey(const ValueKey('term-hex')),
            matching: find.byType(Switch),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('term-settings-done')));
        await tester.pumpAndSettle();
        expect(source.bauds, [9600]);
        expect(prefs.prefs.hex, isTrue);
        expect(
          find.textContaining('74 65 6D 70', findRichText: true),
          findsWidgets,
        );

        // Hex typed in is sent as bytes.
        await tester.enterText(
          find.byKey(const ValueKey('term-input')),
          '01 FF',
        );
        await tester.tap(find.byKey(const ValueKey('term-send')));
        await tester.pumpAndSettle();
        expect(source.sent.last, [0x01, 0xFF]);

        await tester.tap(find.byKey(const ValueKey('term-more')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('term-share')));
        await tester.pumpAndSettle();
        expect(shared.single, contains('> 73 74 61 74 75 73 0A'));

        await tester.tap(find.byKey(const ValueKey('term-more')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('term-reset')));
        await tester.pumpAndSettle();
        expect(source.resets, 1);
      },
    );

    testWidgets('a board that goes away says so', (tester) async {
      final source = _Source();
      await pumpScreen(
        tester,
        engine,
        TerminalScreen(title: 'Desk board', source: source),
        overrides: overrides(),
      );
      source.endedOut.add(
        'The board went away. Check the cable, then open it again.',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('term-ended')), findsOneWidget);
    });

    testWidgets('a command can be saved', (tester) async {
      await pumpScreen(
        tester,
        engine,
        TerminalScreen(title: 'Desk board', source: _Source()),
        overrides: overrides(),
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('term-save-command')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('term-save-command')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('prompt-field')),
        'led on',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('prompt-save')));
      await tester.pumpAndSettle();
      expect(prefs.prefs.saved.last, (label: 'led on', text: 'led on'));
      expect(find.byKey(const ValueKey('term-saved-2')), findsOneWidget);
    });
  });

  group('BLE scanner', () {
    testWidgets(
      'lists what it hears, decodes a beacon, and opens a BLE board',
      (tester) async {
        final radio = _Radio();
        await pumpScreen(
          tester,
          engine,
          const BleScannerPage(),
          overrides: overrides(radio: radio),
          settle: false,
        );
        await tester.pump();
        radio.adverts
          ..add(
            BleAdvert(
              id: 'aa:bb',
              name: 'Hall beacon',
              rssi: -59,
              manufacturer: {
                0x004C: _hex(
                  '0215 E2C56DB5DFFB48D2B060D0F5A71096E0 0001 0002 C5',
                ),
              },
            ),
          )
          ..add(
            const BleAdvert(
              id: 'cc:dd',
              name: 'Desk node',
              rssi: -70,
              services: [nordicUartService],
            ),
          )
          ..add(const BleAdvert(id: 'ee:ff', rssi: -95));
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.byKey(const ValueKey('ble-aa:bb')), findsOneWidget);
        expect(find.textContaining('iBeacon'), findsOneWidget);
        expect(find.textContaining('Serial over BLE'), findsOneWidget);
        expect(find.text('No name'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('ble-named')));
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.text('No name'), findsNothing);

        await tester.enterText(
          find.byKey(const ValueKey('ble-search')),
          'desk',
        );
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.byKey(const ValueKey('ble-aa:bb')), findsNothing);
        await tester.enterText(find.byKey(const ValueKey('ble-search')), '');
        await tester.pump(const Duration(milliseconds: 600));

        await tester.tap(find.byKey(const ValueKey('ble-aa:bb')));
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump(const Duration(milliseconds: 600));
        expect(
          find.text('E2C56DB5-DFFB-48D2-B060-D0F5A71096E0'),
          findsOneWidget,
        );
        expect(find.text('1, 2'), findsOneWidget);
        expect(find.byKey(const ValueKey('ble-open-terminal')), findsNothing);
        await tester.pageBack();
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump(const Duration(milliseconds: 600));
        await tester.tap(find.byKey(const ValueKey('ble-cc:dd')));
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.byKey(const ValueKey('ble-open-terminal')), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets('says plainly when Bluetooth is not allowed or off', (
      tester,
    ) async {
      await pumpScreen(
        tester,
        engine,
        const BleScannerPage(),
        overrides: overrides(radio: _Radio(ready: BleReady.denied)),
      );
      expect(
        find.byKey(const ValueKey('ble-not-ready-denied')),
        findsOneWidget,
      );
      expect(find.textContaining('Nearby devices'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await pumpScreen(
        tester,
        engine,
        const BleScannerPage(),
        overrides: overrides(radio: _Radio(ready: BleReady.off)),
      );
      expect(find.text('Bluetooth is off'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('sample programs', () {
    testWidgets('browse, search, read the wiring and the code', (tester) async {
      await pumpScreen(
        tester,
        engine,
        const SamplesPage(),
        overrides: overrides(),
      );
      expect(find.byKey(const ValueKey('sample-blink')), findsOneWidget);
      expect(find.byKey(const ValueKey('samples-cat-all')), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('samples-search')),
        'relay',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('sample-blink')), findsNothing);
      expect(find.byKey(const ValueKey('sample-relay')), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('samples-search')),
        'zzzz',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('samples-none')), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('samples-search')), '');
      await tester.ensureVisible(
        find.byKey(const ValueKey('samples-cat-Wireless')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('samples-cat-Wireless')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('sample-mqtt')), findsOneWidget);
      expect(find.byKey(const ValueKey('sample-blink')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('sample-mqtt')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('sample-wifi-note')), findsOneWidget);
      expect(find.text('PubSubClient'), findsOneWidget);
      expect(find.byKey(const ValueKey('sample-board-uno')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('sample-code')));
      await tester.pumpAndSettle();
      final code = tester.widget<SelectableText>(
        find.byKey(const ValueKey('code-text')),
      );
      expect(code.data, contains('void setup()'));
      await tester.tap(find.byKey(const ValueKey('code-share')));
      await tester.pumpAndSettle();
      expect(shared.single, contains('PubSubClient'));
    });

    testWidgets(
      'Install on board on a phone writes the ready-built image and offers OmniFlow back',
      (tester) async {
        engine.answers['board.ports'] = {
          'ok': true,
          'ports': ['usb:1a86:7523'],
        };
        engine.answers['board.flash'] = {
          'ok': true,
          'chip': 'esp32',
          'ms': 900,
        };
        final images = _Images();
        final blink = await _blink(tester);
        await pumpScreen(
          tester,
          engine,
          SamplePage(sample: blink),
          overrides: overrides(images: images),
        );
        expect(
          find.textContaining('left pin', findRichText: true),
          findsWidgets,
        );
        await tester.tap(find.byKey(const ValueKey('sample-flash')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('sample-replaces')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('sample-flash-go')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('confirm')));
        await tester.pumpAndSettle();
        expect(images.asked, ['blink/esp32.bin']);
        final flash = engine.calls.lastWhere((c) => c.$1 == 'board.flash');
        expect(flash.$2['port'], 'usb:1a86:7523');
        expect(flash.$2['chip'], 'esp32');
        expect('${flash.$2['file']}', endsWith('sample-blink-esp32.bin'));
        expect(find.byKey(const ValueKey('sample-done')), findsOneWidget);
        expect(find.byKey(const ValueKey('sample-put-back')), findsOneWidget);
      },
    );

    testWidgets('a Pico W sample on a phone goes to its drive', (tester) async {
      engine.answers['board.ports'] = {'ok': true, 'ports': <Object>[]};
      final drive = _Drive();
      final blink = await _blink(tester);
      await pumpScreen(
        tester,
        engine,
        SampleFlashSheet(sample: blink, board: 'pico_w'),
        overrides: overrides(drive: drive),
      );
      await tester.tap(find.byKey(const ValueKey('sample-flash-go')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm')));
      await tester.pumpAndSettle();
      expect(drive.written, hasLength(64));
      expect(engine.calls.where((c) => c.$1 == 'board.flash'), isEmpty);
      expect(find.byKey(const ValueKey('sample-done')), findsOneWidget);
    });
  });
}

Future<Sample> _blink(WidgetTester tester) async =>
    parseSampleIndex(File('assets/samples/index.json').readAsStringSync())
        .first;
