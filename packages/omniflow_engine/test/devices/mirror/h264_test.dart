import 'dart:typed_data';

import 'package:omniflow_engine/src/devices/mirror/h264.dart';
import 'package:test/test.dart';

import 'fake_mirror_adbd.dart';

Uint8List _hex(String s) => Uint8List.fromList([
  for (var i = 0; i < s.length; i += 2)
    int.parse(s.substring(i, i + 2), radix: 16),
]);

void main() {
  group('parseH264SpsSize', () {
    test('reads the cropped size of the emulator SPS', () {
      // From a real scrcpy 5.0.1 stream; ffprobe reads it as 286x640.
      expect(parseH264SpsSize(_hex('6742c0298d6812051eb9083008303c2211a8')), (
        286,
        640,
      ));
    });

    test('reads a High profile SPS with emulation prevention bytes', () {
      // x264 at 1920x1080: coded as 1088 lines with an 8-line crop, and the
      // SPS carries 00 00 03 escapes.
      expect(
        parseH264SpsSize(
          _hex('67640028acd940780227e5c044000003000400000300083c60c658'),
        ),
        (1920, 1080),
      );
    });

    test('reads an interlaced SPS', () {
      // x264 at 720x576 with interlaced=1: frame_mbs_only is 0, so the
      // height counts field pairs.
      expect(
        parseH264SpsSize(
          _hex('6764001eacd940b424d8088000000300800000190f8a14cb'),
        ),
        (720, 576),
      );
    });

    test('refuses what is no SPS or is cut short', () {
      expect(parseH264SpsSize(_hex('68ce01a835c8')), isNull);
      expect(parseH264SpsSize(_hex('6742c029')), isNull);
      expect(parseH264SpsSize(Uint8List(0)), isNull);
    });
  });

  group('H264Scanner', () {
    test('counts pictures and reads the size whatever the chunking', () {
      final stream = cannedH264(frames: 30);
      for (final size in [1, 3, 7, 1500, 65536, stream.length]) {
        final sizes = <(int, int)>[];
        final scanner = H264Scanner(onSize: (w, h) => sizes.add((w, h)));
        for (var i = 0; i < stream.length; i += size) {
          final end = i + size > stream.length ? stream.length : i + size;
          scanner.add(Uint8List.sublistView(stream, i, end));
        }
        expect(scanner.frames, 30, reason: 'chunks of $size');
        expect(scanner.keyFrames, 1, reason: 'chunks of $size');
        expect(scanner.bytes, stream.length);
        expect(sizes, [(286, 640)], reason: 'chunks of $size');
      }
    });

    test('a slice that is not the first of its picture is not a frame', () {
      final scanner = H264Scanner()
        ..add([0, 0, 1, 0x41, 0x9a, 0x11])
        // first_mb_in_slice 5 starts with the bits 00110.
        ..add([0, 0, 1, 0x41, 0x30, 0x11]);
      expect(scanner.frames, 1);
    });

    test('a new SPS with the same size does not call onSize again', () {
      final sizes = <(int, int)>[];
      final scanner = H264Scanner(onSize: (w, h) => sizes.add((w, h)));
      scanner
        ..add(cannedH264(frames: 2))
        ..add(cannedH264(frames: 2));
      expect(sizes, hasLength(1));
      expect(scanner.frames, 4);
    });
  });
}
