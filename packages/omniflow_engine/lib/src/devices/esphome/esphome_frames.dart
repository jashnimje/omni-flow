import 'dart:convert';
import 'dart:typed_data';

import '../../codecs/proto_wire.dart';
import 'noise.dart';

/// The device and OmniFlow disagree on encryption, or a frame is broken.
class EsphomeFrameException implements Exception {
  EsphomeFrameException(
    this.message, {
    this.wantsKey = false,
    this.noKey = false,
  });

  final String message;

  /// The device encrypts and OmniFlow has no `noiseKey` for it.
  final bool wantsKey;

  /// OmniFlow has a key but the device does not encrypt.
  final bool noKey;

  @override
  String toString() => 'EsphomeFrameException: $message';
}

/// One API message: its type id and protobuf payload.
typedef EsphomeMessage = (int type, Uint8List data);

/// Turns bytes from the socket into messages and messages into bytes, in
/// one of the two framings aioesphomeapi documents (`_frame_helper/`).
abstract class EsphomeFramer {
  List<EsphomeMessage> add(List<int> chunk);
  Uint8List encode(int type, List<int> data);

  /// The largest frame either side takes, so a bad length cannot make the
  /// reader buffer without end.
  static const maxFrame = 1 << 20;
}

/// Plaintext: `0x00`, varint payload length, varint type, payload.
class PlainFramer implements EsphomeFramer {
  final _buffer = BytesBuilder();

  @override
  List<EsphomeMessage> add(List<int> chunk) {
    _buffer.add(chunk);
    final data = _buffer.takeBytes();
    final out = <EsphomeMessage>[];
    var i = 0;
    while (i < data.length) {
      if (data[i] != 0x00) {
        throw data[i] == 0x01
            ? EsphomeFrameException(
                'the device encrypts its API. Store its encryption key as '
                'the noiseKey secret',
                wantsKey: true,
              )
            : EsphomeFrameException('the device sent a bad frame marker');
      }
      final length = readVarint(data, i + 1);
      if (length == null) break;
      if (length.value > EsphomeFramer.maxFrame) {
        throw EsphomeFrameException('a frame of ${length.value} bytes');
      }
      final type = readVarint(data, i + 1 + length.length);
      if (type == null) break;
      final start = i + 1 + length.length + type.length;
      if (start + length.value > data.length) break;
      out.add((
        type.value,
        Uint8List.fromList(data.sublist(start, start + length.value)),
      ));
      i = start + length.value;
    }
    if (i < data.length) _buffer.add(Uint8List.sublistView(data, i));
    return out;
  }

  @override
  Uint8List encode(int type, List<int> data) =>
      (BytesBuilder(copy: false)
            ..addByte(0x00)
            ..add(encodeVarint(data.length))
            ..add(encodeVarint(type))
            ..add(data))
          .toBytes();
}

/// Noise: `0x01`, a two-byte big-endian length, then the frame. Before the
/// handshake ends frames are handshake messages, after it each is one
/// encrypted `type (2 bytes) + length (2 bytes) + payload`.
class NoiseFrames {
  final _buffer = BytesBuilder();

  /// Whole frames in [chunk] and what came before it.
  List<Uint8List> add(List<int> chunk) {
    _buffer.add(chunk);
    final data = _buffer.takeBytes();
    final out = <Uint8List>[];
    var i = 0;
    while (i < data.length) {
      if (data[i] != 0x01) {
        throw data[i] == 0x00
            ? EsphomeFrameException(
                'the device does not encrypt its API. Remove its noiseKey '
                'secret',
                noKey: true,
              )
            : EsphomeFrameException('the device sent a bad frame marker');
      }
      if (i + 3 > data.length) break;
      final length = data[i + 1] << 8 | data[i + 2];
      if (i + 3 + length > data.length) break;
      out.add(Uint8List.fromList(data.sublist(i + 3, i + 3 + length)));
      i += 3 + length;
    }
    if (i < data.length) _buffer.add(Uint8List.sublistView(data, i));
    return out;
  }

  static Uint8List frame(List<int> payload) {
    if (payload.length > 0xffff) {
      throw EsphomeFrameException('a Noise frame holds at most 65535 bytes');
    }
    return Uint8List.fromList([
      0x01,
      payload.length >> 8,
      payload.length & 0xff,
      ...payload,
    ]);
  }

  /// The client's opening bytes: an empty frame (the Noise hello), then the
  /// first handshake message after a zero byte.
  static Uint8List clientHello(List<int> handshake) => Uint8List.fromList([
    ...frame(const []),
    ...frame([0x00, ...handshake]),
  ]);
}

/// The encrypted framing once the handshake is done.
class NoiseFramer implements EsphomeFramer {
  NoiseFramer(this._send, this._receive, [NoiseFrames? frames])
    : _frames = frames ?? NoiseFrames();

  final NoiseCipher _send;
  final NoiseCipher _receive;
  final NoiseFrames _frames;

  @override
  List<EsphomeMessage> add(List<int> chunk) => [
    for (final f in _frames.add(chunk)) _open(_receive.decrypt(f)),
  ];

  @override
  Uint8List encode(int type, List<int> data) {
    if (data.length > 0xffff - 4 - 16) {
      throw EsphomeFrameException('a message is too big for one frame');
    }
    final plain = Uint8List.fromList([
      type >> 8,
      type & 0xff,
      data.length >> 8,
      data.length & 0xff,
      ...data,
    ]);
    return NoiseFrames.frame(_send.encrypt(plain));
  }

  static EsphomeMessage _open(Uint8List plain) {
    if (plain.length < 4) throw EsphomeFrameException('a frame is cut short');
    final type = plain[0] << 8 | plain[1];
    final length = plain[2] << 8 | plain[3];
    if (4 + length > plain.length) {
      throw EsphomeFrameException('a frame claims more than it holds');
    }
    return (type, Uint8List.fromList(plain.sublist(4, 4 + length)));
  }
}

/// The device's name and MAC from its Noise server hello: a byte for the
/// chosen protocol (1), then null-terminated name and MAC.
({String name, String? mac}) readServerHello(Uint8List payload) {
  if (payload.isEmpty || payload[0] != 0x01) {
    throw EsphomeFrameException('the device chose an unknown Noise protocol');
  }
  final parts = payload.sublist(1).toList();
  final texts = <String>[];
  var start = 0;
  for (var i = 0; i < parts.length; i++) {
    if (parts[i] == 0) {
      texts.add(utf8.decode(parts.sublist(start, i), allowMalformed: true));
      start = i + 1;
    }
  }
  if (start < parts.length) {
    texts.add(utf8.decode(parts.sublist(start), allowMalformed: true));
  }
  return (
    name: texts.firstOrNull ?? '',
    mac: texts.length > 1 && texts[1].isNotEmpty ? texts[1] : null,
  );
}
