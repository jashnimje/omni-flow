import 'dart:convert';
import 'dart:typed_data';

/// The protobuf wire format, small enough to write by hand: varints (wire
/// type 0), 64-bit (1), length-delimited bytes (2) and 32-bit (5). Each
/// protocol that uses it (the Android TV remote, Cast, ESPHome) builds its
/// messages with [ProtoWriter] and reads them with [ProtoMessage], field by
/// number, so no generated code or protobuf package is needed.
class ProtoWriter {
  final _out = BytesBuilder(copy: false);

  /// A varint field. Negative numbers go as 64-bit two's complement, as
  /// protobuf's `int32` and `int64` do.
  void varint(int field, int value) {
    _key(field, 0);
    _varint(value);
  }

  void boolean(int field, bool value) => varint(field, value ? 1 : 0);

  void string(int field, String value) => bytes(field, utf8.encode(value));

  void bytes(int field, List<int> value) {
    _key(field, 2);
    _varint(value.length);
    _out.add(value);
  }

  /// An embedded message.
  void message(int field, ProtoWriter value) => bytes(field, value.toBytes());

  void fixed32(int field, int value) {
    _key(field, 5);
    _out.add(
      (ByteData(
        4,
      )..setUint32(0, value & 0xffffffff, Endian.little)).buffer.asUint8List(),
    );
  }

  void fixed64(int field, int value) {
    _key(field, 1);
    _out.add(
      (ByteData(8)..setInt64(0, value, Endian.little)).buffer.asUint8List(),
    );
  }

  void float32(int field, double value) {
    _key(field, 5);
    _out.add(
      (ByteData(4)..setFloat32(0, value, Endian.little)).buffer.asUint8List(),
    );
  }

  void _key(int field, int wireType) {
    if (field < 1 || field > 0x1fffffff) {
      throw ArgumentError('protobuf field $field is out of range');
    }
    _varint(field << 3 | wireType);
  }

  void _varint(int value) => _out.add(encodeVarint(value));

  Uint8List toBytes() => _out.toBytes();
}

/// [value] as a protobuf varint. A negative number takes ten bytes.
Uint8List encodeVarint(int value) {
  final out = <int>[];
  var v = value;
  if (v < 0) {
    // Two's complement over 64 bits, sent seven bits at a time.
    for (var i = 0; i < 9; i++) {
      out.add((v & 0x7f) | 0x80);
      v = v >> 7;
    }
    out.add(1);
    return Uint8List.fromList(out);
  }
  while (v >= 0x80) {
    out.add((v & 0x7f) | 0x80);
    v >>= 7;
  }
  out.add(v);
  return Uint8List.fromList(out);
}

/// The protobuf data could not be read: a varint ran past ten bytes or the
/// end, or a field claimed more bytes than there are.
class ProtoFormatException implements Exception {
  ProtoFormatException(this.message);

  final String message;

  @override
  String toString() => 'ProtoFormatException: $message';
}

/// A varint read from a buffer: its value and how many bytes it took.
({int value, int length})? readVarint(List<int> data, [int start = 0]) {
  var value = 0;
  var shift = 0;
  for (var i = start; i < data.length && i < start + 10; i++) {
    final b = data[i];
    value |= (b & 0x7f) << shift;
    if (b & 0x80 == 0) return (value: value, length: i - start + 1);
    shift += 7;
  }
  if (data.length - start >= 10) {
    throw ProtoFormatException('a varint is longer than ten bytes');
  }
  return null;
}

/// One decoded message: each field number with its values in order. A
/// varint, 32-bit or 64-bit field holds an [int], a length-delimited one a
/// [Uint8List] that [message], [string] or [bytes] reads.
class ProtoMessage {
  ProtoMessage._(this._fields);

  /// Reads [data] as one message. Unknown wire types fail, since nothing
  /// after them can be read.
  factory ProtoMessage.decode(List<int> data) {
    final fields = <int, List<Object>>{};
    var i = 0;
    while (i < data.length) {
      final key = readVarint(data, i);
      if (key == null) throw ProtoFormatException('a field key is cut off');
      i += key.length;
      final field = key.value >> 3;
      final type = key.value & 7;
      final Object value;
      switch (type) {
        case 0:
          final v = readVarint(data, i);
          if (v == null) throw ProtoFormatException('a varint is cut off');
          i += v.length;
          value = v.value;
        case 1:
          if (i + 8 > data.length) {
            throw ProtoFormatException('a 64-bit field is cut off');
          }
          value = ByteData.sublistView(
            Uint8List.fromList(data.sublist(i, i + 8)),
          ).getInt64(0, Endian.little);
          i += 8;
        case 2:
          final n = readVarint(data, i);
          if (n == null) throw ProtoFormatException('a length is cut off');
          i += n.length;
          if (n.value < 0 || i + n.value > data.length) {
            throw ProtoFormatException(
              'field $field claims ${n.value} bytes, ${data.length - i} left',
            );
          }
          value = Uint8List.fromList(data.sublist(i, i + n.value));
          i += n.value;
        case 5:
          if (i + 4 > data.length) {
            throw ProtoFormatException('a 32-bit field is cut off');
          }
          value = ByteData.sublistView(
            Uint8List.fromList(data.sublist(i, i + 4)),
          ).getUint32(0, Endian.little);
          i += 4;
        default:
          throw ProtoFormatException('wire type $type is not supported');
      }
      (fields[field] ??= []).add(value);
    }
    return ProtoMessage._(fields);
  }

  final Map<int, List<Object>> _fields;

  bool has(int field) => _fields.containsKey(field);

  Iterable<int> get fieldNumbers => _fields.keys;

  /// The last varint in [field], as protobuf takes the last of repeats.
  int? integer(int field) {
    final v = _fields[field]?.lastOrNull;
    return v is int ? v : null;
  }

  /// [integer] read as a signed 32-bit value (`int32` sent as ten bytes).
  int? int32(int field) {
    final v = integer(field);
    if (v == null) return null;
    final low = v & 0xffffffff;
    return low >= 0x80000000 ? low - 0x100000000 : low;
  }

  bool? boolean(int field) {
    final v = integer(field);
    return v == null ? null : v != 0;
  }

  Uint8List? bytes(int field) {
    final v = _fields[field]?.lastOrNull;
    return v is Uint8List ? v : null;
  }

  String? string(int field) {
    final v = bytes(field);
    return v == null ? null : utf8.decode(v, allowMalformed: true);
  }

  ProtoMessage? message(int field) {
    final v = bytes(field);
    return v == null ? null : ProtoMessage.decode(v);
  }

  /// Every embedded message in a repeated [field].
  List<ProtoMessage> messages(int field) => [
    for (final v in _fields[field] ?? const <Object>[])
      if (v is Uint8List) ProtoMessage.decode(v),
  ];

  /// Every varint in a repeated [field], packed or not.
  List<int> integers(int field) {
    final out = <int>[];
    for (final v in _fields[field] ?? const <Object>[]) {
      if (v is int) {
        out.add(v);
      } else if (v is Uint8List) {
        var i = 0;
        while (i < v.length) {
          final r = readVarint(v, i);
          if (r == null) throw ProtoFormatException('a packed varint is cut');
          out.add(r.value);
          i += r.length;
        }
      }
    }
    return out;
  }

  /// A 32-bit [field] as a float.
  double? float32(int field) {
    final v = integer(field);
    if (v == null) return null;
    return (ByteData(
      4,
    )..setUint32(0, v, Endian.little)).getFloat32(0, Endian.little);
  }
}

/// Splits a stream of varint-length-prefixed messages (the Android TV
/// remote framing) into whole messages. Feed it bytes as they arrive.
class VarintFramer {
  VarintFramer({this.maxMessage = 1 << 20});

  /// A frame longer than this fails, so a bad length cannot make the
  /// reader buffer without end.
  final int maxMessage;
  final _buffer = BytesBuilder();

  /// The whole messages now available after [chunk].
  List<Uint8List> add(List<int> chunk) {
    _buffer.add(chunk);
    var data = _buffer.takeBytes();
    final out = <Uint8List>[];
    var i = 0;
    while (i < data.length) {
      final n = readVarint(data, i);
      if (n == null) break;
      if (n.value > maxMessage) {
        throw ProtoFormatException('a frame of ${n.value} bytes is too big');
      }
      if (i + n.length + n.value > data.length) break;
      out.add(
        Uint8List.sublistView(data, i + n.length, i + n.length + n.value),
      );
      i += n.length + n.value;
    }
    if (i < data.length) _buffer.add(Uint8List.sublistView(data, i));
    data = Uint8List(0);
    return out;
  }

  /// [message] with its varint length in front.
  static Uint8List frame(List<int> message) {
    final b = BytesBuilder(copy: false)
      ..add(encodeVarint(message.length))
      ..add(message);
    return b.toBytes();
  }
}
