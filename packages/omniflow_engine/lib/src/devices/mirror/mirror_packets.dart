import 'dart:typed_data';

/// One encoder output: SPS and PPS ([config]), or one picture, as H.264
/// Annex B with its start codes.
class MirrorPacket {
  const MirrorPacket(
    this.payload, {
    this.config = false,
    this.keyFrame = false,
    this.ptsUs = 0,
  });

  final Uint8List payload;
  final bool config;
  final bool keyFrame;

  /// When the TV captured it, in microseconds of the server's clock.
  final int ptsUs;
}

/// The largest packet taken: a 4K key frame at a high bit rate is a few
/// megabytes.
const maxMirrorPacket = 16 * 1024 * 1024;

class MirrorPacketException implements Exception {
  MirrorPacketException(this.message);

  final String message;

  @override
  String toString() => 'MirrorPacketException: $message';
}

/// Reads the scrcpy video socket with `send_frame_meta=true`: each packet is
/// a 12-byte header, a big-endian u64 of flags and PTS and a u32 size, then
/// the packet (scrcpy `Streamer.writeFrameMeta`, 5.0.1: bit 62 config, bit
/// 61 key frame). The header is what tells where a picture ends, so it can
/// go to the decoder at once rather than when the next one starts.
class ScrcpyFrameReader extends _LengthPrefixed {
  ScrcpyFrameReader() : super(12);

  static const _config = 1 << 62;
  static const _key = 1 << 61;
  static const _ptsMask = (1 << 61) - 1;

  @override
  int _length(ByteData header) => header.getUint32(8);

  @override
  MirrorPacket _packet(ByteData header, Uint8List payload) {
    final flags = header.getUint64(0);
    return MirrorPacket(
      payload,
      config: flags & _config != 0,
      keyFrame: flags & _key != 0,
      ptsUs: flags & _ptsMask,
    );
  }
}

/// The decoder socket's packet header: a big-endian u32 payload length, a
/// flags byte (bit 0 config, bit 1 key frame) and a u64 PTS in
/// microseconds, then the Annex B payload. On a config packet the u64 is
/// the picture size instead, width in the high 32 bits and height in the
/// low ones. Its own format rather than
/// scrcpy's, so the decoder does not depend on the server version.
const mirrorPacketHeader = 13;

Uint8List encodeMirrorPacket(MirrorPacket packet) {
  final out = Uint8List(mirrorPacketHeader + packet.payload.length);
  ByteData.sublistView(out)
    ..setUint32(0, packet.payload.length)
    ..setUint8(4, (packet.config ? 1 : 0) | (packet.keyFrame ? 2 : 0))
    ..setUint64(5, packet.ptsUs);
  out.setRange(mirrorPacketHeader, out.length, packet.payload);
  return out;
}

/// Reads what [encodeMirrorPacket] writes, for a decoder in Dart (the CLI
/// and the tests).
class MirrorPacketReader extends _LengthPrefixed {
  MirrorPacketReader() : super(mirrorPacketHeader);

  @override
  int _length(ByteData header) => header.getUint32(0);

  @override
  MirrorPacket _packet(ByteData header, Uint8List payload) {
    final flags = header.getUint8(4);
    return MirrorPacket(
      payload,
      config: flags & 1 != 0,
      keyFrame: flags & 2 != 0,
      ptsUs: header.getUint64(5),
    );
  }
}

abstract class _LengthPrefixed {
  _LengthPrefixed(this._headerLength);

  final int _headerLength;
  final _buffer = BytesBuilder(copy: false);
  ByteData? _header;
  var _need = 0;

  int _length(ByteData header);
  MirrorPacket _packet(ByteData header, Uint8List payload);

  /// The packets [chunk] completes, in order.
  List<MirrorPacket> add(List<int> chunk) {
    final out = <MirrorPacket>[];
    _buffer.add(chunk);
    while (true) {
      final want = _header == null ? _headerLength : _need;
      if (_buffer.length < want) return out;
      final bytes = _buffer.takeBytes();
      final head = Uint8List.sublistView(bytes, 0, want);
      final rest = Uint8List.sublistView(bytes, want);
      if (rest.isNotEmpty) _buffer.add(rest);
      final header = _header;
      if (header == null) {
        final h = ByteData.sublistView(Uint8List.fromList(head));
        final length = _length(h);
        if (length > maxMirrorPacket) {
          throw MirrorPacketException('a $length-byte packet is too large');
        }
        _header = h;
        _need = length;
        if (length == 0) {
          _header = null;
          out.add(_packet(h, Uint8List(0)));
        }
      } else {
        _header = null;
        out.add(_packet(header, Uint8List.fromList(head)));
      }
    }
  }
}
