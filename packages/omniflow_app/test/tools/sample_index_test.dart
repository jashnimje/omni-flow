import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omniflow_app/service/app_update.dart' show UpdateFailure;
import 'package:omniflow_app/service/sample_images.dart';
import 'package:omniflow_app/tools/samples/sample_index.dart';
import 'package:omniflow_app/ui/boards/board_maps.dart';
import 'package:omniflow_app/ui/tools/samples_page.dart' show wirePlace;

final _index = File('assets/samples/index.json').readAsStringSync();

void main() {
  final samples = parseSampleIndex(_index);

  group('the sample library', () {
    test('has the 30 samples, each with its source on disk', () {
      expect(samples, hasLength(30));
      expect(samples.map((s) => s.id).toSet(), hasLength(30));
      for (final s in samples) {
        expect(File(s.asset).existsSync(), isTrue, reason: s.asset);
        expect(s.title, isNotEmpty);
        expect(s.summary, isNotEmpty);
        expect(s.boards, isNotEmpty, reason: s.id);
      }
    });

    test('every sample folder is an asset the app carries', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('- assets/samples/\n'));
      for (final s in samples) {
        expect(pubspec, contains('- assets/samples/${s.id}/\n'), reason: s.id);
      }
    });

    test('every wire goes to a pin on that board\'s drawing', () {
      for (final s in samples) {
        for (final board in s.boards) {
          final map = boardMapFor(board);
          expect(map, isNotNull, reason: board);
          final wires = s.wiring[board];
          expect(wires, isNotNull, reason: '${s.id} on $board');
          for (final w in wires!) {
            if (w.gpio case final gpio?) {
              expect(
                map!.pinForGpio(gpio),
                isNotNull,
                reason: '${s.id} on $board: GPIO $gpio',
              );
            } else {
              expect(['gnd', '3v3', '5v'], contains(w.power));
            }
            expect(
              wirePlace(map, w),
              isNot(contains('GPIO')),
              reason: '${s.id} $board',
            );
          }
        }
      }
    });

    test('Wi-Fi samples are not offered for the Uno', () {
      for (final s in samples.where((s) => s.wifi)) {
        expect(s.boards, isNot(contains('uno')), reason: s.id);
      }
    });

    test('a board\'s arduino-cli id carries the sample\'s options', () {
      final beacon = samples.singleWhere((s) => s.id == 'ble_beacon');
      expect(beacon.fqbn('pico_w'), startsWith('rp2040:rp2040:rpipicow:'));
      expect(beacon.fqbn('esp32'), 'esp32:esp32:esp32');
      expect(beacon.imageName('pico_w'), 'ble_beacon/pico_w.uf2');
      final blink = samples.first;
      expect(blink.imageName('uno'), 'blink/uno.hex');
    });

    test('search finds by any word, parts and libraries too', () {
      expect(samples.where((s) => s.matches('relay')), isNotEmpty);
      expect(samples.where((s) => s.matches('dht22')).map((s) => s.id), [
        'dht22',
      ]);
      expect(samples.where((s) => s.matches('')), hasLength(30));
      expect(samples.where((s) => s.matches('no such thing')), isEmpty);
      expect(
        samples.where((s) => s.matches('neopixel')).map((s) => s.id),
        contains('neopixel'),
      );
    });

    test('wiring reads in the board\'s own words', () {
      expect(
        wirePlace(esp32DevKitC, const SampleWire('x', gpio: 27)),
        'left pin 11 (IO27)',
      );
      expect(
        wirePlace(picoW, const SampleWire('x', power: '3v3')),
        'pin 36 (3V3)',
      );
      expect(wirePlace(arduinoUno, const SampleWire('x', power: 'gnd')), 'GND');
      expect(wirePlace(null, const SampleWire('x', gpio: 4)), 'GPIO 4');
    });
  });

  group('the ready-built images', () {
    late Directory dir;

    setUp(() => dir = Directory.systemTemp.createTempSync('omni_sample_img'));
    tearDown(() => dir.deleteSync(recursive: true));

    /// A real tar.gz made by this computer's tar, as the release makes it.
    Future<Uint8List> bundle(Map<String, List<int>> files) async {
      final src = Directory('${dir.path}/src')..createSync();
      for (final MapEntry(:key, :value) in files.entries) {
        File('${src.path}/$key')
          ..createSync(recursive: true)
          ..writeAsBytesSync(value);
      }
      final out = '${dir.path}/samples.tar.gz';
      final r = await Process.run('tar', [
        '--format=ustar',
        '-C',
        src.path,
        '-czf',
        out,
        '.',
      ]);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      return File(out).readAsBytesSync();
    }

    Map<String, Object?> release(String asset) => {
      'assets': [
        {
          'name': 'omniflow-1.0.0-samples.tar.gz',
          'size': 100,
          'browser_download_url':
              'https://github.com/jashnimje/omni-flow/releases/download/v1/$asset',
        },
        {
          'name': 'SHA256SUMS',
          'browser_download_url': 'https://github.com/jashnimje/omni-flow/releases/download/v1/SHA256SUMS',
        },
      ],
    };

    test('downloads once, checks both checksums, and reads an image', () async {
      final image = List<int>.generate(300, (i) => i & 0xFF);
      final manifest = jsonEncode({
        'images': {
          'blink/esp32.bin': {'sha256': sha256.convert(image).toString()},
        },
      });
      final tar = await bundle({
        'samples.json': utf8.encode(manifest),
        'blink/esp32.bin': image,
      });
      var downloads = 0;
      final images = ReleaseSampleImages(
        Directory('${dir.path}/cache'),
        fetchRelease: () async => release('omniflow-1.0.0-samples.tar.gz'),
        open: (url) async {
          if (url.path.endsWith('SHA256SUMS')) {
            return Stream.value(
              utf8.encode(
                '${sha256.convert(tar)}  omniflow-1.0.0-samples.tar.gz\n',
              ),
            );
          }
          downloads++;
          return Stream.value(tar);
        },
      );
      expect(await images.image('blink/esp32.bin'), image);
      expect(await images.image('blink/esp32.bin'), image);
      expect(downloads, 1);
      await expectLater(
        images.image('blink/uno.hex'),
        throwsA(isA<UpdateFailure>()),
      );
    });

    test('a download that does not match SHA256SUMS is not used', () async {
      final tar = await bundle({'samples.json': utf8.encode('{"images":{}}')});
      final images = ReleaseSampleImages(
        Directory('${dir.path}/cache'),
        fetchRelease: () async => release('omniflow-1.0.0-samples.tar.gz'),
        open: (url) async => url.path.endsWith('SHA256SUMS')
            ? Stream.value(
                utf8.encode('${'0' * 64}  omniflow-1.0.0-samples.tar.gz\n'),
              )
            : Stream.value(tar),
      );
      await expectLater(
        images.image('blink/esp32.bin'),
        throwsA(
          isA<UpdateFailure>().having(
            (e) => e.message,
            'message',
            contains('checksum'),
          ),
        ),
      );
      expect(Directory('${dir.path}/cache').existsSync(), isFalse);
    });

    test('an image changed on disk is refused and deleted', () async {
      final cache = Directory('${dir.path}/cache')..createSync();
      File('${cache.path}/samples.json').writeAsStringSync(
        jsonEncode({
          'images': {
            'blink/esp32.bin': {
              'sha256': sha256.convert([1, 2]).toString(),
            },
          },
        }),
      );
      final file = File('${cache.path}/blink/esp32.bin')
        ..createSync(recursive: true)
        ..writeAsBytesSync([9, 9]);
      final images = ReleaseSampleImages(
        cache,
        fetchRelease: () async => null,
        open: (_) async => const Stream.empty(),
      );
      await expectLater(
        images.image('blink/esp32.bin'),
        throwsA(isA<UpdateFailure>()),
      );
      expect(file.existsSync(), isFalse);
    });

    test('a download from anywhere but the releases is refused', () async {
      final images = ReleaseSampleImages(
        Directory('${dir.path}/cache'),
        fetchRelease: () async => {
          'assets': [
            {
              'name': 'omniflow-1.0.0-samples.tar.gz',
              'browser_download_url': 'https://example.com/x.tar.gz',
            },
            {
              'name': 'SHA256SUMS',
              'browser_download_url': 'https://example.com/SHA256SUMS',
            },
          ],
        },
        open: (_) async => const Stream.empty(),
      );
      await expectLater(
        images.image('blink/esp32.bin'),
        throwsA(
          isA<UpdateFailure>().having(
            (e) => e.message,
            'm',
            contains('refused'),
          ),
        ),
      );
    });

    test('a tar with a path out of its folder is refused', () {
      final header = Uint8List(512);
      header.setAll(0, ascii.encode('../evil'));
      header.setAll(124, ascii.encode('00000000001'));
      header[156] = 0x30;
      final tar = Uint8List.fromList([
        ...header,
        ...Uint8List(512),
        ...Uint8List(1024),
      ]);
      expect(() => readTar(tar), throwsFormatException);
    });
  });
}
