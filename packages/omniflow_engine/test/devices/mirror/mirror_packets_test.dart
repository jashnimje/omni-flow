import 'dart:typed_data';

import 'package:omniflow_engine/src/devices/mirror/mirror_packets.dart';
import 'package:test/test.dart';

import 'fake_mirror_adbd.dart';

void main() {
  test('reads scrcpy frame headers however the bytes are cut', () {
    final packets = cannedPackets(frames: 5);
    final wire = scrcpyFramed(packets);
    for (final size in [1, 5, 12, 13, 4096, wire.length]) {
      final reader = ScrcpyFrameReader();
      final got = <MirrorPacket>[];
      for (var i = 0; i < wire.length; i += size) {
        final end = i + size > wire.length ? wire.length : i + size;
        got.addAll(reader.add(Uint8List.sublistView(wire, i, end)));
      }
      expect(got, hasLength(6), reason: 'chunks of $size');
      for (var i = 0; i < 6; i++) {
        expect(got[i].payload, packets[i].payload);
        expect(got[i].config, packets[i].config);
        expect(got[i].keyFrame, packets[i].keyFrame);
        expect(got[i].ptsUs, packets[i].ptsUs);
      }
    }
  });

  test('the config flag is bit 62 and the key frame bit 61', () {
    final header = ByteData(12)
      ..setUint64(0, (1 << 61) | 123456)
      ..setUint32(8, 1);
    final got = ScrcpyFrameReader().add([...header.buffer.asUint8List(), 7]);
    expect(
      (got.single.config, got.single.keyFrame, got.single.ptsUs),
      (false, true, 123456),
    );
  });

  test('the decoder format reads back what it wrote', () {
    final packets = cannedPackets(frames: 3);
    final wire = [for (final p in packets) ...encodeMirrorPacket(p)];
    final got = MirrorPacketReader().add(wire);
    expect(
      [for (final p in got) p.payload],
      [for (final p in packets) p.payload],
    );
    expect(
      [for (final p in got) (p.config, p.keyFrame)],
      [(true, false), (false, true), (false, false), (false, false)],
    );
    expect(encodeMirrorPacket(packets[1]).sublist(0, 5), [0, 0, 0x23, 0x2e, 2]);
  });

  test('a packet larger than any picture is refused', () {
    final header = ByteData(12)..setUint32(8, maxMirrorPacket + 1);
    expect(
      () => ScrcpyFrameReader().add(header.buffer.asUint8List()),
      throwsA(isA<MirrorPacketException>()),
    );
  });
}
