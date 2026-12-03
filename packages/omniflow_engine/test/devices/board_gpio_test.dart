import 'dart:io';

import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:test/test.dart';

import '../support/virtual_board.dart';
import 'fake_mdns.dart';

/// The issues a pins setting with one pin raises, or none when it parses.
List<String> _issues(Object? pin, BoardGpio gpio) {
  try {
    parseBoardPins({
      'led': {'pin': pin, 'mode': 'out'},
    }, gpio: gpio);
    return const [];
  } on ValidationException catch (e) {
    return [for (final i in e.issues) '${i.path} ${i.message}'];
  }
}

void main() async {
  final noCompiler = await VirtualBoard.build() == null;

  group('the GPIOs of each board', () {
    test('every board before the S3 keeps the 0 to 39 check and its words', () {
      for (final board in [null, 'esp32', 'esp8266', 'pico_w', 'uno', 'x']) {
        final gpio = boardGpioOf(board: board);
        for (final pin in [-2, -1, 0, 1, 20, 39, 40, 45, 48, 49, 100]) {
          expect(
            _issues(pin, gpio),
            pin < 0 || pin > 39
                ? [r'$.led.pin must be a GPIO number 0 to 39']
                : isEmpty,
            reason: '$board pin $pin',
          );
        }
        expect(_issues('4', gpio), [
          r'$.led.pin must be a GPIO number 0 to 39',
        ]);
      }
    });

    test('a describe of an existing board changes nothing', () {
      final describe = {
        'board': 'esp32',
        'pins': [
          for (final p in [0, 2, 4, 34, 39]) {'pin': p},
        ],
      };
      final gpio = boardGpioOf(describe: describe);
      expect(identical(gpio, BoardGpio.legacy), isTrue);
    });

    test('the S3 has GPIO 0 to 21 and 26 to 48', () {
      final gpio = boardGpioOf(board: 'esp32s3');
      for (final pin in [0, 1, 18, 21, 38, 39, 40, 41, 42, 45, 46, 47, 48]) {
        expect(_issues(pin, gpio), isEmpty, reason: 'pin $pin');
      }
      for (final pin in [-1, 22, 23, 24, 25, 49, 60]) {
        expect(_issues(pin, gpio), [
          r'$.led.pin must be a GPIO number the esp32s3 has: 0 to 21 or 26 '
              'to 48',
        ], reason: 'pin $pin');
      }
    });

    test('the S3 refuses the pins its module keeps, with why', () {
      final gpio = boardGpioOf(describe: const {'board': 'esp32s3'});
      String why(int pin) => _issues(pin, gpio).single;
      for (final pin in [19, 20]) {
        expect(why(pin), contains('the native USB port'));
      }
      for (final pin in [26, 29, 32]) {
        expect(why(pin), contains('wired to the flash memory'));
      }
      for (final pin in [33, 35, 37]) {
        expect(why(pin), contains('wired to the PSRAM memory'));
      }
      expect(why(43), contains('the USB serial port (UART0 TX)'));
      expect(why(44), contains('the USB serial port (UART0 RX)'));
      expect(
        why(33),
        r'$.led.pin GPIO 33 on the esp32s3 is wired to the PSRAM memory, so '
        'it cannot be used: pick another pin',
      );
    });

    test('a describe that lists a higher pin raises the top', () {
      final gpio = boardGpioOf(
        describe: {
          'board': 'newboard',
          'pins': [
            {'pin': 2},
            {'pin': 44},
          ],
        },
      );
      expect(_issues(44, gpio), isEmpty);
      expect(_issues(45, gpio), [
        r'$.led.pin must be a GPIO number the newboard has: 0 to 44',
      ]);
    });

    test('the S3 boot strapping pins warn and are never refused', () {
      expect(strappingPins['esp32s3'], {0, 3, 45, 46});
      expect(bootPinsOf({'board': 'esp32s3'}), [0, 3, 45, 46]);
      final pins = parseBoardPins({
        'a': {'pin': 0, 'mode': 'in_pullup'},
        'b': {'pin': 3, 'mode': 'out'},
        'c': {'pin': 45, 'mode': 'out'},
        'd': {'pin': 46, 'mode': 'out'},
        'e': {'pin': 4, 'mode': 'out'},
      }, gpio: boardGpioOf(board: 'esp32s3'));
      expect(
        [
          for (final w in strappingPinWarnings(pins, {'board': 'esp32s3'}))
            w.split(':').first,
        ],
        ['a', 'b', 'c', 'd'],
      );
    });
  });

  group('a board that said it is an S3', () {
    late Directory home;
    late OmniEngine engine;

    setUp(() async {
      home = await Directory.systemTemp.createTemp('omni_board_gpio');
      engine = await OmniEngine.open(
        home: home,
        secrets: InMemorySecretStore(),
        mdns: MdnsDiscovery(client: () => FakeMdns(const [])),
      );
    });

    tearDown(() async {
      await engine.close();
      await home.delete(recursive: true);
    });

    Future<Map<String, Object?>> restore(String type, int pin) async {
      final backup = await engine.handle('config.export', const {});
      final b = Map<String, Object?>.from(backup['backup'] as Map);
      b['things'] = [
        {
          'id': 'desk',
          'name': 'Desk board',
          'driver': 'omniflow_board',
          'host': '127.0.0.1',
          'settings': {
            boardTypeSetting: type,
            'pins': {
              'led': {'pin': pin, 'mode': 'out'},
            },
          },
        },
      ];
      return engine.handle('config.import', {'backup': b});
    }

    test('keeps pins above 39, and an ESP32 still refuses them', () async {
      expect((await restore('esp32', 40))['ok'], isFalse);
      final r = await restore('esp32s3', 40);
      expect(r['ok'], isTrue, reason: '$r');
      final listed = await engine.handle('device.list', const {
        'withCapabilities': true,
      });
      final device = (listed['devices'] as List).cast<Map>().single;
      expect((device['settings'] as Map)[boardTypeSetting], 'esp32s3');
      expect(
        (device['capabilities'] as List).map((c) => (c as Map)['id']),
        contains('led'),
      );
    });

    test('a board keeps the type its describe names', () async {
      final b = await VirtualBoard.start(node: 'desk_board', pty: true);
      try {
        final added = await engine.handle('device.add', {
          'id': 'desk',
          'driver': 'omniflow_board',
          'host': b.tty,
        });
        expect(added['ok'], isTrue, reason: '$added');
        final described = await engine.handle('board.describe', {'id': 'desk'});
        expect(described['live'], isTrue, reason: '$described');
        final got = await engine.handle('device.get', const {'id': 'desk'});
        expect(
          ((got['device'] as Map)['settings'] as Map)[boardTypeSetting],
          (described['describe'] as Map)['board'],
        );
      } finally {
        await b.stop();
      }
    }, skip: noCompiler ? 'no C++ compiler for the virtual board' : null);

    test('a new pin is checked against the S3, with the reason', () async {
      expect((await restore('esp32s3', 40))['ok'], isTrue);
      final refused = await engine.handle('thing.configure', {
        'id': 'desk',
        'settings': {
          'pins': {
            'fan': {'pin': 35, 'mode': 'out'},
          },
        },
        'provision': false,
      });
      expect(refused['ok'], isFalse);
      expect('${refused['error']}', contains('wired to the PSRAM memory'));
      final kept = await engine.handle('thing.configure', {
        'id': 'desk',
        'settings': {
          'pins': {
            'fan': {'pin': 47, 'mode': 'out'},
          },
        },
        'provision': false,
      });
      expect(kept['ok'], isTrue, reason: '$kept');
    });
  });
}
