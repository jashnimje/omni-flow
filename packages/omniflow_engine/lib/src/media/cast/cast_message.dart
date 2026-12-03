import 'dart:convert';
import 'dart:typed_data';

import '../../codecs/proto_wire.dart';

/// Google Cast v2 messages, as the open-source senders implement them:
/// pychromecast (github.com/home-assistant-libs/pychromecast,
/// `pychromecast/socket_client.py` and `controllers/`) and node-castv2
/// (github.com/thibauts/node-castv2, `lib/proto/cast_channel.proto` and
/// its protocol notes). A message is a `CastMessage` protobuf with a 4-byte
/// big-endian length in front, over TLS to port 8009. Its payload is JSON
/// on every namespace used here.

/// Where a sender's messages come from, and the receiver's own platform.
const castSender = 'sender-0';
const castReceiver = 'receiver-0';

const castConnectionNs = 'urn:x-cast:com.google.cast.tp.connection';
const castHeartbeatNs = 'urn:x-cast:com.google.cast.tp.heartbeat';
const castReceiverNs = 'urn:x-cast:com.google.cast.receiver';
const castMediaNs = 'urn:x-cast:com.google.cast.media';

/// The Default Media Receiver, which plays a link with no app of its own.
const castDefaultMediaReceiver = 'CC1AD845';

/// The idle screen ("Backdrop"), which shows when nothing is cast.
const castBackdrop = 'E8C28D3C';

/// A frame longer than this is refused: Cast messages are at most 64 KiB.
const castMaxMessage = 65536;

/// One `CastMessage`: protocol_version 1 (always CASTV2_1_0, 0),
/// source_id 2, destination_id 3, namespace 4, payload_type 5 (0 for
/// text), payload_utf8 6, payload_binary 7.
class CastMessage {
  const CastMessage({
    required this.source,
    required this.destination,
    required this.namespace,
    this.payload,
    this.binary,
  });

  final String source;
  final String destination;
  final String namespace;
  final String? payload;
  final Uint8List? binary;

  /// [payload] as a JSON object, or null.
  Map<String, Object?>? get json {
    final text = payload;
    if (text == null) return null;
    try {
      final decoded = jsonDecode(text);
      return decoded is Map ? Map<String, Object?>.from(decoded) : null;
    } on FormatException {
      return null;
    }
  }

  static CastMessage ofJson(
    String namespace,
    Map<String, Object?> body, {
    String source = castSender,
    String destination = castReceiver,
  }) => CastMessage(
    source: source,
    destination: destination,
    namespace: namespace,
    payload: jsonEncode(body),
  );

  Uint8List encode() {
    final w = ProtoWriter()
      ..varint(1, 0)
      ..string(2, source)
      ..string(3, destination)
      ..string(4, namespace);
    if (binary != null) {
      w
        ..varint(5, 1)
        ..bytes(7, binary!);
    } else {
      w
        ..varint(5, 0)
        ..string(6, payload ?? '');
    }
    return w.toBytes();
  }

  /// The message with its length in front, ready to write.
  Uint8List frame() {
    final body = encode();
    final out = Uint8List(4 + body.length);
    ByteData.sublistView(out).setUint32(0, body.length);
    out.setRange(4, out.length, body);
    return out;
  }

  static CastMessage decode(List<int> data) {
    final m = ProtoMessage.decode(data);
    return CastMessage(
      source: m.string(2) ?? '',
      destination: m.string(3) ?? '',
      namespace: m.string(4) ?? '',
      payload: m.integer(5) == 1 ? null : m.string(6),
      binary: m.integer(5) == 1 ? m.bytes(7) : null,
    );
  }
}

/// Splits a TLS byte stream into Cast messages. Feed it bytes as they come.
class CastFramer {
  final _buffer = BytesBuilder();

  List<CastMessage> add(List<int> chunk) {
    _buffer.add(chunk);
    final data = _buffer.takeBytes();
    final out = <CastMessage>[];
    var i = 0;
    while (data.length - i >= 4) {
      final length = ByteData.sublistView(data, i, i + 4).getUint32(0);
      if (length > castMaxMessage) {
        throw ProtoFormatException('a Cast frame of $length bytes is too big');
      }
      if (data.length - i - 4 < length) break;
      out.add(
        CastMessage.decode(Uint8List.sublistView(data, i + 4, i + 4 + length)),
      );
      i += 4 + length;
    }
    if (i < data.length) _buffer.add(Uint8List.sublistView(data, i));
    return out;
  }
}
