import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omniflow_app/api/engine_calls.dart' show BoardGpio;
import 'package:omniflow_app/service/pico_drive.dart';
import 'package:omniflow_app/state/providers.dart';
import 'package:omniflow_app/ui/boards/add_pin_page.dart';
import 'package:omniflow_app/ui/boards/board_maps.dart';
import 'package:omniflow_app/ui/boards/board_page.dart';
import 'package:omniflow_app/ui/boards/firmware_sheet.dart';
import 'package:omniflow_app/ui/boards/pin_parts.dart';
import 'package:omniflow_app/ui/boards/usb_board.dart';
import 'package:omniflow_app/ui/boards/wiring_picture.dart';
// The real template fill, so a saved rule is the one the engine makes.
// ignore: implementation_imports
import 'package:omniflow_engine/src/dag/templates.dart' as tpl;

import 'fake_engine.dart';
import 'screen_harness.dart';

/// The GPIOs a Pico W's firmware offers (picoWCaps in omni_core.cpp).
final picoPins = [
  for (var p = 0; p <= 22; p++)
    {
      'pin': p,
      'caps': ['in', 'pullup', 'out', 'pwm', 'servo'],
    },
  for (var p = 26; p <= 28; p++)
    {
      'pin': p,
      'caps': ['in', 'pullup', 'out', 'pwm', 'servo', 'adc'],
    },
];

/// The GPIOs a classic ESP32's firmware offers (esp32Caps).
final esp32Pins = [
  for (final p in [0, 2, 4, 5, 12, 13, 14, 15, 16, 17, 18, 19, 21, 22, 23])
    {
      'pin': p,
      'caps': ['in', 'pullup', 'out', 'pwm', 'servo'],
    },
  for (final p in [25, 26, 27])
    {
      'pin': p,
      'caps': ['in', 'pullup', 'out', 'pwm', 'servo'],
    },
  for (final p in [32, 33])
    {
      'pin': p,
      'caps': ['in', 'pullup', 'out', 'pwm', 'servo', 'adc'],
    },
  for (final p in [34, 35, 36, 39])
    {
      'pin': p,
      'caps': ['in', 'adc'],
    },
];

List<BoardGpio> gpiosOf(List<Map<String, Object>> pins) => [
  for (final p in pins)
    (pin: p['pin'] as int, caps: {...(p['caps'] as List).cast<String>()}),
];

Map<String, Object?> boardDevice(Map<String, Object?> pins) => {
  'id': 'hall',
  'name': 'Hall board',
  'driver': 'omniflow_board',
  'board': true,
  'host': '192.168.1.80',
  'stableId': 'hall_board',
  'settings': {'pins': pins},
  'state': const {'motion': false},
  'capabilities': const <Object?>[],
};

/// A light that dims and has a white warmth.
Map<String, Object?> lamp() => FakeEngine.lamp(
  extra: [
    {
      'id': 'color_temp',
      'type': 'color_temp',
      'label': 'White',
      'stateKey': 'temp',
      'params': {
        'value': {'type': 'number', 'min': 2200, 'max': 6500, 'unit': 'K'},
      },
    },
  ],
);

/// A UF2 of [blocks] RP2040 blocks, the shape of the real image.
Uint8List uf2({int blocks = 4}) {
  final out = ByteData(blocks * 512);
  for (var i = 0; i < blocks; i++) {
    final at = i * 512;
    out
      ..setUint32(at, 0x0A324655, Endian.little)
      ..setUint32(at + 4, 0x9E5D5157, Endian.little)
      ..setUint32(at + 8, 0x2000, Endian.little)
      ..setUint32(at + 12, 0x10000000 + i * 256, Endian.little)
      ..setUint32(at + 16, 256, Endian.little)
      ..setUint32(at + 20, i, Endian.little)
      ..setUint32(at + 24, blocks, Endian.little)
      ..setUint32(at + 28, rp2040Family, Endian.little)
      ..setUint32(at + 508, 0x0AB16F30, Endian.little);
  }
  return out.buffer.asUint8List();
}

/// The firmware assets, from memory.
class FakeBundle extends CachingAssetBundle {
  FakeBundle(this.files);

  final Map<String, Uint8List> files;

  @override
  Future<ByteData> load(String key) async {
    final f = files[key];
    if (f == null) throw FlutterError('no asset $key');
    return ByteData.sublistView(f);
  }
}

FakeBundle bundleWith(Uint8List image, {String? sha}) => FakeBundle({
  picoFirmwareAsset: image,
  firmwareManifestAsset: utf8.encode(
    jsonEncode({
      'pico_w': {
        'file': 'pico_w.uf2',
        'bytes': image.length,
        'sha256': sha ?? sha256.convert(image).toString(),
      },
    }),
  ),
});

class FakePicoDrive implements PicoDrive {
  PicoDriveFind found = (found: true, drives: 1);
  PicoDrivePick? picked = (uri: 'content://usb/tree/RPI-RP2', pico: true);
  PicoDriveException? failWith;
  final writes = <(String, int)>[];
  var picks = 0;

  @override
  Future<PicoDriveFind> find() async => found;

  @override
  Future<PicoDrivePick?> pick() async {
    picks++;
    return picked;
  }

  @override
  Future<void> write(String uri, Uint8List image) async {
    if (failWith case final e?) throw e;
    writes.add((uri, image.length));
  }
}

void main() {
  late FakeEngine engine;

  void useBoard(
    String board,
    List<Map<String, Object>> pins, {
    Map<String, Object?> named = const {},
    List<int> boot = const [],
  }) {
    engine.devices = [boardDevice(named), lamp()];
    engine.answers['board.describe'] = {
      'ok': true,
      'id': 'hall',
      'live': true,
      'describe': {
        'board': board,
        'fw': '2',
        'node': 'hall_board',
        'pins': pins,
      },
      'bootPins': boot,
      'warnings': const <Object?>[],
    };
    // board.pins keeps what it was sent, as the engine does.
    engine.onCall = (command, args) {
      if (command != 'board.pins') return;
      engine.devices = [
        {
          ...boardDevice(Map<String, Object?>.from(args['pins'] as Map)),
          'state': const {'motion': false, 'button': false, 'door': true},
        },
        lamp(),
      ];
    };
  }

  setUp(() {
    engine = FakeEngine();
    useBoard('pico_w', picoPins);
    // The engine's own template fill answers automation.templates.
    engine.answerers['automation.templates'] = (args) {
      final template = tpl.templateById('${args['id']}')!;
      return {
        'ok': true,
        'templates': [
          {
            ...template.toJson(),
            'spec': tpl.fillTemplate(
              template,
              Map<String, Object?>.from(args['values'] as Map),
            ),
          },
        ],
      };
    };
  });

  Future<void> tapKey(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(ValueKey(key)));
    await tester.tap(find.byKey(ValueKey(key)));
    await tester.pumpAndSettle();
  }

  Map<String, Object?> sentPin(String name) => Map<String, Object?>.from(
    (engine.callsOf('board.pins').last.$2['pins'] as Map)[name] as Map,
  );

  Future<void> openPart(WidgetTester tester, String part) async {
    await pumpScreen(tester, engine, const AddPinPage(id: 'hall'));
    await tapKey(tester, 'part-$part');
  }

  group('what are you connecting', () {
    testWidgets('the picker lists every part with its icon', (tester) async {
      await pumpScreen(tester, engine, const AddPinPage(id: 'hall'));
      expect(find.text('What are you connecting?'), findsOneWidget);
      for (final p in PinPart.values) {
        expect(find.byKey(ValueKey('part-${p.name}')), findsOneWidget);
        expect(find.text(p.label), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(ValueKey('part-${p.name}')),
            matching: find.byIcon(p.icon),
          ),
          findsOneWidget,
        );
      }
    });

    for (final (part, name, pin, spec) in [
      (
        'motion',
        'motion',
        15,
        {
          'pin': 15,
          'mode': 'in',
          'watch': {'ms': 100},
          'kind': 'motion',
        },
      ),
      (
        'button',
        'button',
        15,
        {
          'pin': 15,
          'mode': 'in_pullup',
          'watch': {'ms': 30},
          'kind': 'button',
        },
      ),
      (
        'contact',
        'door',
        15,
        {
          'pin': 15,
          'mode': 'in_pullup',
          'watch': {'ms': 100},
          'kind': 'contact',
        },
      ),
      ('relay', 'relay', 15, {'pin': 15, 'mode': 'out', 'kind': 'relay'}),
      ('buzzer', 'buzzer', 15, {'pin': 15, 'mode': 'out', 'kind': 'buzzer'}),
      ('led', 'led', 15, {'pin': 15, 'mode': 'out', 'kind': 'led'}),
      ('servo', 'servo', 15, {'pin': 15, 'mode': 'servo', 'kind': 'servo'}),
      (
        'light',
        'light_level',
        26,
        {
          'pin': 26,
          'mode': 'adc',
          'watch': {'ms': 1000, 'delta': 3},
          'kind': 'light',
        },
      ),
    ]) {
      testWidgets('a $part presets its name, mode, pull-up and kind', (
        tester,
      ) async {
        await openPart(tester, part);
        expect(
          tester
              .widget<TextField>(find.byKey(const ValueKey('part-name')))
              .controller!
              .text,
          PinPart.values.byName(part).defaultName,
        );
        await tapKey(tester, 'part-next');
        expect(sentPin(name), spec);
        expect(sentPin(name)['pin'], pin);
      });
    }

    testWidgets('a relay is active low only when asked, said plainly', (
      tester,
    ) async {
      await openPart(tester, 'relay');
      expect(find.text('Switches on when the pin is low'), findsOneWidget);
      expect(
        find.textContaining('clicks on when it should be off'),
        findsOneWidget,
      );
      await tapKey(tester, 'part-active-low');
      await tapKey(tester, 'part-next');
      expect(sentPin('relay'), {
        'pin': 15,
        'mode': 'out',
        'invert': true,
        'kind': 'relay',
      });
    });

    testWidgets('a second motion sensor gets a name of its own', (
      tester,
    ) async {
      useBoard(
        'pico_w',
        picoPins,
        named: {
          'motion': {'pin': 15, 'mode': 'in', 'kind': 'motion'},
        },
      );
      await openPart(tester, 'motion');
      expect(find.text('Motion 2'), findsOneWidget);
      // GP15 is taken, so the next pin down is offered.
      expect(find.text('GP14'), findsOneWidget);
    });

    testWidgets('Other opens the form of old, and back returns to the parts', (
      tester,
    ) async {
      await openPart(tester, 'other');
      expect(find.text('What is wired to it?'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('What are you connecting?'), findsOneWidget);
    });
  });

  group('the pin it suggests', () {
    test('avoids boot pins, flash and serial pins and used pins', () {
      final gpios = gpiosOf(esp32Pins);
      expect(
        suggestPin(
          map: esp32DevKitC,
          part: PinPart.motion,
          gpios: gpios,
          boot: {0, 2, 5, 12, 15},
        ),
        27,
      );
      expect(
        suggestPin(
          map: esp32DevKitC,
          part: PinPart.motion,
          gpios: gpios,
          used: {27, 26},
          boot: {0, 2, 5, 12, 15},
        ),
        25,
      );
      // A board offering only boot pins and used ones has nothing to offer.
      expect(
        suggestPin(
          map: esp32DevKitC,
          part: PinPart.button,
          gpios: gpiosOf([
            for (final p in [0, 2, 4])
              {
                'pin': p,
                'caps': ['in', 'pullup', 'out'],
              },
          ]),
          used: {4},
          boot: {0, 2},
        ),
        isNull,
      );
    });

    test('takes a pin that can do the job', () {
      final esp32 = gpiosOf(esp32Pins);
      // 34 to 39 have no pull-up, and only ADC1 reads with Wi-Fi on.
      expect(
        suggestPin(map: esp32DevKitC, part: PinPart.light, gpios: esp32),
        34,
      );
      expect(
        suggestPin(map: picoW, part: PinPart.light, gpios: gpiosOf(picoPins)),
        26,
      );
      expect(
        suggestPin(map: picoW, part: PinPart.relay, gpios: gpiosOf(picoPins)),
        15,
      );
      expect(
        suggestPin(
          map: picoW,
          part: PinPart.button,
          gpios: gpiosOf(picoPins),
          used: {15, 14},
        ),
        13,
      );
    });

    test('every board avoids its own boot and serial pins', () {
      for (final (map, part, expected) in [
        (nodeMcu, PinPart.motion, 14),
        (nodeMcu, PinPart.light, 17),
        (arduinoUno, PinPart.motion, 2),
        (arduinoUno, PinPart.servo, 5),
        (arduinoUno, PinPart.light, 14),
        (esp32S3DevKitC1, PinPart.motion, 4),
      ]) {
        final pin = suggestPin(map: map, part: part, gpios: const []);
        expect(pin, expected, reason: '${map.id} ${part.name}');
        expect(map.avoid, isNot(contains(pin)));
      }
      expect(
        suggestPin(map: nodeMcu, part: PinPart.motion, gpios: const []),
        isNot(anyOf(0, 2, 15)),
      );
    });

    testWidgets(
      'the wire step shows the suggestion and lets you pick another',
      (tester) async {
        useBoard(
          'esp32',
          esp32Pins,
          named: {
            'fan': {'pin': 27, 'mode': 'out'},
          },
          boot: [0, 2, 5, 12, 15],
        );
        await openPart(tester, 'motion');
        expect(find.text('IO26'), findsOneWidget);
        expect(find.text('Free and safe to use'), findsOneWidget);
        await tapKey(tester, 'part-change-pin');
        expect(find.byKey(const ValueKey('pin-grid')), findsOneWidget);
        await tapKey(tester, 'gpio-15');
        expect(find.byKey(const ValueKey('pin-boot-warning')), findsOneWidget);
        expect(find.text('Picked by you'), findsOneWidget);
        await tapKey(tester, 'part-next');
        expect(sentPin('motion')['pin'], 15);
      },
    );
  });

  group('the wiring', () {
    test('a PIR on a Pico W, in the board\'s own pin numbers', () {
      expect(
        wiringLines(picoW, PinPart.motion, 15).join(', '),
        'PIR VCC -> pin 40 (VBUS 5V), GND -> pin 38, OUT -> pin 20 (GP15)',
      );
    });

    test('each board says where each wire goes', () {
      for (final (map, part, gpio, text) in [
        (
          esp32DevKitC,
          PinPart.motion,
          27,
          'PIR VCC -> left pin 19 (5V), GND -> left pin 14, '
              'OUT -> left pin 11 (IO27)',
        ),
        (
          esp32S3DevKitC1,
          PinPart.motion,
          4,
          'PIR VCC -> left pin 21 (5V), GND -> left pin 22, '
              'OUT -> left pin 4 (4)',
        ),
        (
          nodeMcu,
          PinPart.motion,
          14,
          'PIR VCC -> left pin 15 (Vin 5V), GND -> left pin 14, '
              'OUT -> right pin 8 (D5)',
        ),
        (
          arduinoUno,
          PinPart.motion,
          2,
          'PIR VCC -> 5V, GND -> GND, OUT -> pin 2',
        ),
        (
          picoW,
          PinPart.button,
          15,
          'Button one leg -> pin 20 (GP15), Other leg -> pin 18 (GND)',
        ),
        (
          picoW,
          PinPart.led,
          15,
          'LED long leg, through a 220 ohm resistor -> pin 20 (GP15), '
              'Short leg -> pin 18 (GND)',
        ),
        (
          picoW,
          PinPart.light,
          26,
          'LDR one leg -> pin 36 (3V3), Other leg -> pin 31 (GP26), '
              '10k resistor from that leg -> pin 38 (GND)',
        ),
        (
          arduinoUno,
          PinPart.light,
          14,
          'LDR one leg -> 5V, Other leg -> A0, '
              '10k resistor from that leg -> GND',
        ),
      ]) {
        expect(wiringLines(map, part, gpio).join(', '), text, reason: map.id);
      }
    });

    test(
      'every pin map has its 3.3 V, 5 V and ground pins, and GPIOs once',
      () {
        for (final map in [
          picoW,
          esp32DevKitC,
          esp32S3DevKitC1,
          nodeMcu,
          arduinoUno,
        ]) {
          expect(map.powerPin(PartPower.fiveVolt), isNotNull, reason: map.id);
          expect(
            map.pins.where((p) => p.$2.kind == HeaderUse.threeVolt),
            isNotEmpty,
          );
          expect(
            map.pins.where((p) => p.$2.kind == HeaderUse.ground),
            isNotEmpty,
          );
          // The Uno's SDA and SCL are A4 and A5 again.
          final gpios = map.gpios.where((g) => map.id != 'uno' || g < 18);
          expect(gpios.toSet().length, gpios.length, reason: map.id);
          for (final g in [...map.digital, ...map.analog]) {
            expect(map.pinForGpio(g), isNotNull, reason: '${map.id} $g');
          }
        }
        expect(picoW.left.length + picoW.right.length, 40);
        expect(esp32DevKitC.left.length + esp32DevKitC.right.length, 38);
        expect(esp32S3DevKitC1.left.length + esp32S3DevKitC1.right.length, 44);
        expect(nodeMcu.left.length + nodeMcu.right.length, 30);
      },
    );

    test('5 V parts warn on a 3.3 V board only where it matters', () {
      List<bool> warns(BoardMap map, PinPart part) => [
        for (final n in voltageNotes(map, part))
          if (n.warn) true,
      ];
      expect(warns(picoW, PinPart.motion), isEmpty, reason: 'the PIR is 3.3 V');
      expect(warns(picoW, PinPart.relay), [true]);
      expect(warns(esp32DevKitC, PinPart.light), [true]);
      expect(warns(arduinoUno, PinPart.relay), isEmpty);
      expect(warns(arduinoUno, PinPart.light), isEmpty);
    });

    testWidgets('the wire step draws the board and lists the wires', (
      tester,
    ) async {
      await openPart(tester, 'motion');
      expect(find.byType(WiringPicture), findsOneWidget);
      expect(find.text('PIR VCC -> pin 40 (VBUS 5V)'), findsOneWidget);
      expect(find.text('GND -> pin 38'), findsOneWidget);
      expect(find.text('OUT -> pin 20 (GP15)'), findsOneWidget);
      expect(find.byKey(const ValueKey('part-volts-warning')), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tapKey(tester, 'part-relay');
      expect(find.byKey(const ValueKey('part-volts-warning')), findsOneWidget);
    });

    testWidgets('a board with no picture still lists each wire', (
      tester,
    ) async {
      useBoard('host', picoPins);
      await openPart(tester, 'motion');
      expect(find.byKey(const ValueKey('part-no-picture')), findsOneWidget);
      expect(find.text('PIR VCC -> a 5V pin'), findsOneWidget);
      expect(find.text('GND -> a GND pin'), findsOneWidget);
      expect(find.text('OUT -> GPIO 0'), findsOneWidget);
    });

    testWidgets('a pin added as a part reads as that part', (tester) async {
      useBoard(
        'pico_w',
        picoPins,
        named: {
          'motion': {'pin': 15, 'mode': 'in', 'kind': 'motion'},
          'door': {'pin': 14, 'mode': 'in_pullup', 'kind': 'contact'},
        },
      );
      engine.devices = [
        {
          ...boardDevice({
            'motion': {'pin': 15, 'mode': 'in', 'kind': 'motion'},
            'door': {'pin': 14, 'mode': 'in_pullup', 'kind': 'contact'},
          }),
          'state': const {'motion': true, 'door': false},
        },
      ];
      await pumpScreen(tester, engine, const BoardPage(id: 'hall'));
      expect(find.text('GPIO 15 · motion sensor'), findsOneWidget);
      expect(find.text('motion'), findsOneWidget);
      expect(find.text('GPIO 14 · door or window sensor'), findsOneWidget);
      expect(find.text('open'), findsOneWidget);
    });

    testWidgets('meets the tap target and label guidelines', (tester) async {
      final handle = tester.ensureSemantics();
      await openPart(tester, 'motion');
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      expect(
        find.bySemanticsLabel(RegExp('Pico W wiring. PIR VCC -> pin 40')),
        findsOneWidget,
      );
      handle.dispose();
    });
  });

  group('the live test', () {
    void report(Map<String, Object?> state) => engine.eventsOut.add({
      'event': 'device.stateChanged',
      'device': {'id': 'hall', 'state': state},
    });

    testWidgets('shows motion as the board reports it, then saves', (
      tester,
    ) async {
      await openPart(tester, 'motion');
      await tapKey(tester, 'part-next');
      expect(find.text('Test it'), findsOneWidget);
      expect(find.text('Wave a hand in front of it'), findsOneWidget);
      expect(find.text('No motion'), findsOneWidget);
      report({'motion': true});
      await tester.pumpAndSettle();
      expect(find.text('Motion seen'), findsOneWidget);
      expect(find.text('It works: 1 change seen'), findsOneWidget);
      report({'motion': false});
      await tester.pumpAndSettle();
      expect(find.text('It works: 2 changes seen'), findsOneWidget);
      await tester.pump(AddPinPage.quietAfter);
      expect(find.byKey(const ValueKey('part-quiet')), findsNothing);
      await tapKey(tester, 'part-save');
      expect(find.text('Motion is ready'), findsOneWidget);
      expect(engine.callsOf('board.pins'), hasLength(1));
    });

    testWidgets('says the PIR warms up when nothing changes for a minute', (
      tester,
    ) async {
      await openPart(tester, 'motion');
      await tapKey(tester, 'part-next');
      await tester.pump(const Duration(seconds: 59));
      expect(find.byKey(const ValueKey('part-quiet')), findsNothing);
      await tester.pump(const Duration(seconds: 2));
      expect(find.byKey(const ValueKey('part-quiet')), findsOneWidget);
      expect(find.textContaining('about a minute to warm up'), findsOneWidget);
      report({'motion': true});
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('part-quiet')), findsNothing);
    });

    testWidgets('back puts the board\'s pins back as they were', (
      tester,
    ) async {
      useBoard(
        'pico_w',
        picoPins,
        named: {
          'fan': {'pin': 2, 'mode': 'out'},
        },
      );
      await openPart(tester, 'motion');
      await tapKey(tester, 'part-next');
      expect((engine.callsOf('board.pins').last.$2['pins'] as Map).keys, [
        'fan',
        'motion',
      ]);
      await tapKey(tester, 'step-back');
      expect(find.text('Wire the motion sensor'), findsOneWidget);
      expect(engine.callsOf('board.pins').last.$2['pins'], {
        'fan': {'pin': 2, 'mode': 'out'},
      });
    });

    testWidgets('an output is switched from the test step', (tester) async {
      await openPart(tester, 'relay');
      await tapKey(tester, 'part-next');
      await tapKey(tester, 'part-try-switch');
      expect(engine.callsOf('device.invoke').single.$2, {
        'id': 'hall',
        'capability': 'relay',
        'params': {'value': true},
      });
    });
  });

  group('the ready-made automations', () {
    Future<Map<String, Object?>> saved() async => Map<String, Object?>.from(
      engine.callsOf('automation.save').single.$2['spec'] as Map,
    );

    Future<void> toOffer(WidgetTester tester, String part, String offer) async {
      await openPart(tester, part);
      await tapKey(tester, 'part-next');
      await tapKey(tester, 'part-save');
      await tapKey(tester, 'offer-$offer');
    }

    testWidgets('a motion light at night stays on while there is movement', (
      tester,
    ) async {
      await toOffer(tester, 'motion', 'motionLight');
      expect(find.text('Light on with movement'), findsOneWidget);
      // As the phone shows the time, 12 or 24 hour.
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('offer-window-words')))
            .data,
        matches(r'^From (11:00 PM|23:00) to (6:00 AM|06:00)\.$'),
      );
      await tapKey(tester, 'offer-save');
      final spec = await saved();
      expect(spec['name'], 'Desk lamp on with motion');
      expect(spec['when'], [
        {
          'on': 'hall.motion',
          'change': {'to': true},
        },
        {
          'on': 'hall.motion',
          'change': {'to': false},
          'for': 120000,
        },
      ]);
      final step = (spec['then'] as List).single as Map;
      expect(step['if'], [
        {'state': 'hall.motion', 'value': true},
        {
          'between': ['23:00', '06:00'],
        },
      ]);
      expect(step['then'], [
        {
          'do': 'desk_lamp.power',
          'params': {'value': true},
        },
        {
          'do': 'desk_lamp.brightness',
          'params': {'value': 60},
        },
        {
          'do': 'desk_lamp.color_temp',
          'params': {'value': 2700},
        },
        {
          'set': {'var': matches(r'^\$motion_light_while_'), 'value': true},
        },
      ]);
      expect(spec['mode'], 'queued');
      // Back on the done step it shows as added.
      expect(find.text('Added'), findsOneWidget);
    });

    testWidgets('a second motion light gets a name of its own', (tester) async {
      engine.answers['automation.list'] = {
        'ok': true,
        'automations': [
          {
            'id': 'desk_lamp_on_with_motion',
            'name': 'Desk lamp on with motion',
          },
        ],
      };
      await toOffer(tester, 'motion', 'motionLight');
      await tapKey(tester, 'offer-save');
      expect((await saved())['name'], 'Desk lamp on with motion 2');
    });

    testWidgets('on for N minutes, any time, without brightness', (
      tester,
    ) async {
      await toOffer(tester, 'motion', 'motionLight');
      await tapKey(tester, 'offer-window-always');
      await tapKey(tester, 'offer-keep-for');
      // Dragged to its far end: 30 minutes.
      await tester.ensureVisible(find.byKey(const ValueKey('offer-minutes')));
      await tester.drag(
        find.byKey(const ValueKey('offer-minutes')),
        const Offset(2000, 0),
      );
      await tester.pumpAndSettle();
      expect(find.text('On for 30 min'), findsOneWidget);
      await tapKey(tester, 'offer-save');
      final spec = await saved();
      expect(spec.containsKey('onlyIf'), isFalse);
      expect(spec['then'], [
        {
          'do': 'desk_lamp.power',
          'params': {'value': true},
        },
        {
          'do': 'desk_lamp.brightness',
          'params': {'value': 60},
        },
        {
          'do': 'desk_lamp.color_temp',
          'params': {'value': 2700},
        },
        {'wait': 1800000},
        {
          'do': 'desk_lamp.power',
          'params': {'value': false},
        },
      ]);
      expect(spec['mode'], 'single');
    });

    testWidgets('sunset to sunrise when home has a place', (tester) async {
      engine.answers['home.location'] = {
        'ok': true,
        'location': {'latitude': 12.97, 'longitude': 77.59},
        'today': {
          'sunrise': DateTime(2026, 11, 27, 6, 21).toUtc().toIso8601String(),
          'sunset': DateTime(2026, 11, 27, 17, 52).toUtc().toIso8601String(),
        },
      };
      await toOffer(tester, 'motion', 'motionLight');
      expect(find.text('Sunset to sunrise'), findsOneWidget);
      await tapKey(tester, 'offer-save');
      final step = ((await saved())['then'] as List).single as Map;
      // The sun window, which moves with the seasons, never today's times.
      expect((step['if'] as List).last, {
        'sun': {'after': 'sunset', 'before': 'sunrise'},
      });
      expect(
        (step['if'] as List).any((c) => c is Map && c.containsKey('between')),
        isFalse,
      );
    });

    testWidgets('a button toggles the light it is given', (tester) async {
      useBoard('pico_w', picoPins);
      await toOffer(tester, 'button', 'buttonToggle');
      await tapKey(tester, 'offer-save');
      final spec = await saved();
      expect(spec['when'], [
        {'on': 'hall.button.pressed', 'event': true},
      ]);
      expect(spec['then'], [
        {'toggle': 'desk_lamp.power'},
      ]);
      expect(spec['name'], 'Button toggles Desk lamp');
    });

    testWidgets('a door sensor tells you when it opens', (tester) async {
      await toOffer(tester, 'contact', 'contactOpened');
      expect(find.text('Door opened'), findsOneWidget);
      await tapKey(tester, 'offer-save');
      final spec = await saved();
      expect(spec['when'], [
        {
          'on': 'hall.door',
          'change': {'to': false},
        },
      ]);
      expect(spec['then'], [
        {
          'notify': {'title': 'Door opened'},
        },
      ]);
    });

    testWidgets('a relay has no offer and ends at Done', (tester) async {
      await openPart(tester, 'relay');
      await tapKey(tester, 'part-next');
      await tapKey(tester, 'part-save');
      expect(find.byKey(const ValueKey('offer-motionLight')), findsNothing);
      await tapKey(tester, 'part-done');
      expect(find.byType(AddPinPage), findsNothing);
    });
  });

  group('flashing a Pico W', () {
    late FakePicoDrive drive;

    Widget opener() => Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: TextButton(
            key: const ValueKey('open'),
            onPressed: () => showFirmwareSheet(context),
            child: const Text('open'),
          ),
        ),
      ),
    );

    setUp(() {
      drive = FakePicoDrive();
      engine.answers['board.ports'] = {
        'ok': true,
        'ports': <Object?>[],
        'canFlash': true,
      };
    });

    Future<void> openPico(WidgetTester tester, {FakeBundle? bundle}) async {
      await pumpScreen(
        tester,
        engine,
        opener(),
        overrides: [
          picoDriveProvider.overrideWithValue(drive),
          firmwareBundleProvider.overrideWithValue(bundle ?? bundleWith(uf2())),
        ],
      );
      await tapKey(tester, 'open');
      await tapKey(tester, 'fw-pico');
    }

    testWidgets('checks the program, writes it to the drive, then goes on '
        'to Wi-Fi and name', (tester) async {
      await openPico(tester);
      expect(
        find.text('Hold the BOOTSEL button on the Pico W.'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('fw-pico-checked')), findsOneWidget);
      await tapKey(tester, 'fw-pico-find');
      expect(drive.writes, [('content://usb/tree/RPI-RP2', 2048)]);
      expect(find.byKey(const ValueKey('fw-pico-done')), findsOneWidget);
      await tapKey(tester, 'fw-pico-next');
      expect(find.text('Plug in a board'), findsOneWidget);
    });

    testWidgets('from the USB setup it returns to that one setup sheet', (
      tester,
    ) async {
      await pumpScreen(
        tester,
        engine,
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                key: const ValueKey('open-usb'),
                onPressed: () => showUsbBoardSheet(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
        overrides: [
          picoDriveProvider.overrideWithValue(drive),
          firmwareBundleProvider.overrideWithValue(bundleWith(uf2())),
        ],
      );
      await tapKey(tester, 'open-usb');
      await tapKey(tester, 'usb-install');
      await tapKey(tester, 'fw-pico');
      await tapKey(tester, 'fw-pico-find');
      await tapKey(tester, 'fw-pico-next');
      expect(find.text('Plug in a board'), findsOneWidget);
      expect(find.byKey(const ValueKey('fw-pico-done')), findsNothing);
      // It looked for the board again, now running OmniFlow.
      expect(engine.callsOf('device.discover'), hasLength(2));
    });

    testWidgets('a program whose checksum does not match is not written', (
      tester,
    ) async {
      await openPico(
        tester,
        bundle: bundleWith(uf2(), sha: sha256.convert([1]).toString()),
      );
      expect(find.byKey(const ValueKey('fw-pico-damaged')), findsOneWidget);
      expect(find.byKey(const ValueKey('fw-pico-find')), findsNothing);
      expect(drive.picks, 0);
    });

    testWidgets('an image that is not an RP2040 UF2 is not written', (
      tester,
    ) async {
      final image = uf2()..[512] ^= 0xFF;
      await openPico(tester, bundle: bundleWith(image));
      expect(find.byKey(const ValueKey('fw-pico-damaged')), findsOneWidget);
    });

    testWidgets('no drive plugged in says how to show it, and can still pick', (
      tester,
    ) async {
      drive.found = (found: false, drives: 0);
      await openPico(tester);
      await tapKey(tester, 'fw-pico-find');
      expect(find.byKey(const ValueKey('fw-pico-not-found')), findsOneWidget);
      expect(drive.picks, 0);
      await tapKey(tester, 'template-secondary');
      expect(drive.picks, 1);
      expect(find.byKey(const ValueKey('fw-pico-done')), findsOneWidget);
    });

    testWidgets('a closed picker writes nothing and says so', (tester) async {
      drive.picked = null;
      await openPico(tester);
      await tapKey(tester, 'fw-pico-find');
      expect(find.byKey(const ValueKey('fw-pico-cancelled')), findsOneWidget);
      expect(drive.writes, isEmpty);
    });

    testWidgets('a drive that is not the Pico\'s is refused', (tester) async {
      drive.picked = (uri: 'content://usb/tree/STICK', pico: false);
      await openPico(tester);
      await tapKey(tester, 'fw-pico-find');
      expect(find.byKey(const ValueKey('fw-pico-wrong-drive')), findsOneWidget);
      expect(drive.writes, isEmpty);
    });

    testWidgets('a failed write says what to try', (tester) async {
      drive.failWith = const PicoDriveException(
        'The program could not be written to the drive.',
      );
      await openPico(tester);
      await tapKey(tester, 'fw-pico-find');
      expect(find.byKey(const ValueKey('fw-pico-failed')), findsOneWidget);
      expect(find.textContaining('hold BOOTSEL again'), findsOneWidget);
      // It can be tried again from the same sheet.
      drive.failWith = null;
      await tapKey(tester, 'fw-pico-find');
      expect(find.byKey(const ValueKey('fw-pico-done')), findsOneWidget);
    });

    test('the real UF2 check takes whole RP2040 blocks only', () {
      expect(uf2Problem(uf2()), isNull);
      expect(uf2Problem(Uint8List(100)), isNotNull);
      final other = uf2();
      ByteData.sublistView(other).setUint32(28, 0x12345678, Endian.little);
      expect(uf2Problem(other), contains('another chip'));
    });
  });
}
