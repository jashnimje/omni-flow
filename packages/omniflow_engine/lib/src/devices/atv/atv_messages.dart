import 'dart:typed_data';

import '../../codecs/proto_wire.dart';

// The Android TV Remote protocol v2, as the open-source androidtvremote2
// library documents it (polo.proto for pairing, remotemessage.proto for the
// remote service, github.com/tronikos/androidtvremote2), and the protocol
// write-up it cites (github.com/Aymkdn/assistant-freebox-cloud/wiki/
// Google-TV-(aka-Android-TV)-Remote-Control-(v2)). Both services frame each
// protobuf message with its varint length.

// Pairing: polo.wire.protobuf.OuterMessage --------------------------------

const atvStatusOk = 200;
const atvStatusError = 400;
const atvStatusBadConfiguration = 401;
const atvStatusBadSecret = 402;

/// The pairing code is six hex digits: the first two check the secret, the
/// last four are its nonce.
const _encodingHexadecimal = 3;
const _codeLength = 6;
const _roleInput = 1;

/// The pairing messages this client sends and the ones it reads.
enum AtvPairingStep {
  requestAck(11),
  options(20),
  configurationAck(31),
  secretAck(41);

  const AtvPairingStep(this.field);

  final int field;
}

Uint8List _outer(void Function(ProtoWriter w) body) {
  final w = ProtoWriter()
    ..varint(1, 2)
    ..varint(2, atvStatusOk);
  body(w);
  return w.toBytes();
}

ProtoWriter _hexEncoding() => ProtoWriter()
  ..varint(1, _encodingHexadecimal)
  ..varint(2, _codeLength);

/// `pairing_request {service_name: atvremote, client_name}`. The TV shows
/// the client name beside the code.
Uint8List atvPairingRequest(String clientName) => _outer(
  (w) => w.message(
    10,
    ProtoWriter()
      ..string(1, 'atvremote')
      ..string(2, clientName),
  ),
);

/// `options`: this client types a six digit hex code the TV shows.
Uint8List atvPairingOptions() => _outer(
  (w) => w.message(
    20,
    ProtoWriter()
      ..message(1, _hexEncoding())
      ..varint(3, _roleInput),
  ),
);

/// `configuration`: the encoding both sides agreed on, with this client
/// typing the code.
Uint8List atvPairingConfiguration() => _outer(
  (w) => w.message(
    30,
    ProtoWriter()
      ..message(1, _hexEncoding())
      ..varint(2, _roleInput),
  ),
);

Uint8List atvPairingSecret(List<int> secret) =>
    _outer((w) => w.message(40, ProtoWriter()..bytes(1, secret)));

/// One pairing message from the TV: its status and which step it answers.
class AtvPairingReply {
  AtvPairingReply(this.status, this.step);

  factory AtvPairingReply.decode(List<int> data) {
    final m = ProtoMessage.decode(data);
    final step = AtvPairingStep.values.where((s) => m.has(s.field)).firstOrNull;
    return AtvPairingReply(m.integer(2) ?? 0, step);
  }

  final int status;
  final AtvPairingStep? step;

  bool get ok => status == atvStatusOk;
}

/// The pairing secret for [code]: SHA-256 over the client's RSA modulus and
/// exponent, the TV's, and the code's last four hex digits, each number as
/// its minimal big-endian bytes. Null when the code's first byte does not
/// match the hash, which means it was typed wrong, so nothing is sent.
Uint8List? atvPairingSecretFor({
  required String code,
  required BigInt clientModulus,
  required BigInt clientExponent,
  required BigInt serverModulus,
  required BigInt serverExponent,
  required Uint8List Function(List<int> data) sha256,
}) {
  final c = code.trim().toUpperCase();
  if (!atvPairingCodePattern.hasMatch(c)) return null;
  final data = <int>[
    ..._unsigned(clientModulus),
    ..._unsigned(clientExponent),
    ..._unsigned(serverModulus),
    ..._unsigned(serverExponent),
    ..._hex(c.substring(2)),
  ];
  final hash = sha256(data);
  return hash[0] == int.parse(c.substring(0, 2), radix: 16) ? hash : null;
}

/// Six hex digits, as the TV shows them.
final atvPairingCodePattern = RegExp(r'^[0-9A-Fa-f]{6}$');

List<int> _unsigned(BigInt value) {
  final out = <int>[];
  for (var v = value; v > BigInt.zero; v >>= 8) {
    out.insert(0, (v & BigInt.from(0xff)).toInt());
  }
  return out;
}

List<int> _hex(String hex) => [
  for (var i = 0; i < hex.length; i += 2)
    int.parse(hex.substring(i, i + 2), radix: 16),
];

// Remote service: remote.RemoteMessage -----------------------------------

/// What the remote service can do, as `remote_configure.code1` flags.
abstract final class AtvFeature {
  static const ping = 1;
  static const key = 2;
  static const ime = 4;
  static const voice = 8;
  static const power = 32;
  static const volume = 64;
  static const appLink = 512;

  /// Everything this client uses: no voice.
  static const wanted = ping | key | ime | power | volume | appLink;
}

/// `remote_key_inject` directions.
enum AtvKeyDirection {
  startLong(1),
  endLong(2),
  short(3);

  const AtvKeyDirection(this.wire);

  final int wire;
}

Uint8List _remote(int field, ProtoWriter body) =>
    (ProtoWriter()..message(field, body)).toBytes();

/// The answer to the TV's `remote_configure`: the features this client
/// keeps, and who it is.
Uint8List atvConfigure(int features, {String model = 'OmniFlow'}) => _remote(
  1,
  ProtoWriter()
    ..varint(1, features)
    ..message(
      2,
      ProtoWriter()
        ..string(1, model)
        ..string(2, 'OmniFlow')
        ..varint(3, 1)
        ..string(4, '1')
        ..string(5, 'atvremote')
        ..string(6, '1.0.0'),
    ),
);

Uint8List atvSetActive(int features) =>
    _remote(2, ProtoWriter()..varint(1, features));

Uint8List atvPingResponse(int value) =>
    _remote(9, ProtoWriter()..varint(1, value));

Uint8List atvKey(
  int keycode, [
  AtvKeyDirection direction = AtvKeyDirection.short,
]) => _remote(
  10,
  ProtoWriter()
    ..varint(1, keycode)
    ..varint(2, direction.wire),
);

/// `remote_ime_batch_edit`: [text] inserted in the focused field, the
/// cursor left after it. Any script works, since the value is UTF-8.
Uint8List atvText(
  String text, {
  required int imeCounter,
  required int fieldCounter,
}) {
  final length = text.runes.length;
  return _remote(
    21,
    ProtoWriter()
      ..varint(1, imeCounter)
      ..varint(2, fieldCounter)
      ..message(
        3,
        ProtoWriter()
          ..varint(1, 1)
          ..message(
            2,
            ProtoWriter()
              ..varint(1, length)
              ..varint(2, length)
              ..string(3, text),
          ),
      ),
  );
}

Uint8List atvAppLink(String link) =>
    _remote(90, ProtoWriter()..string(1, link));

/// What one message from the TV's remote service says, as far as this
/// client cares.
sealed class AtvRemoteEvent {
  const AtvRemoteEvent();

  /// Null for a message this client has no use for.
  static AtvRemoteEvent? decode(List<int> data) {
    final m = ProtoMessage.decode(data);
    if (m.message(1) case final c?) {
      final info = c.message(2);
      return AtvConfigureRequest(
        c.integer(1) ?? 0,
        model: info?.string(1),
        vendor: info?.string(2),
        version: info?.string(6),
      );
    }
    if (m.has(2)) return const AtvSetActiveRequest();
    if (m.message(3) != null) return const AtvError();
    if (m.message(8) case final p?) return AtvPing(p.int32(1) ?? 0);
    if (m.message(20) case final inject?) {
      final app = inject.message(1);
      final field = inject.message(2);
      return AtvImeInject(
        app: app?.string(12),
        imeCounter: app?.int32(1) ?? 0,
        fieldCounter: field?.int32(1) ?? 0,
      );
    }
    if (m.message(21) case final edit?) {
      return AtvImeBatchEdit(edit.int32(1) ?? 0, edit.int32(2) ?? 0);
    }
    if (m.message(22) case final show?) {
      return AtvImeShow(show.message(2)?.int32(1) ?? 0);
    }
    if (m.message(40) case final start?) {
      return AtvStarted(start.boolean(1) ?? false);
    }
    if (m.message(50) case final v?) {
      return AtvVolume(
        level: v.integer(7) ?? 0,
        max: v.integer(6) ?? 0,
        muted: v.boolean(8) ?? false,
      );
    }
    return null;
  }
}

class AtvConfigureRequest extends AtvRemoteEvent {
  const AtvConfigureRequest(
    this.features, {
    this.model,
    this.vendor,
    this.version,
  });

  final int features;
  final String? model;
  final String? vendor;
  final String? version;
}

class AtvSetActiveRequest extends AtvRemoteEvent {
  const AtvSetActiveRequest();
}

class AtvError extends AtvRemoteEvent {
  const AtvError();
}

class AtvPing extends AtvRemoteEvent {
  const AtvPing(this.value);

  final int value;
}

/// The focused text field and the app in front.
class AtvImeInject extends AtvRemoteEvent {
  const AtvImeInject({
    required this.app,
    required this.imeCounter,
    required this.fieldCounter,
  });

  final String? app;
  final int imeCounter;
  final int fieldCounter;
}

class AtvImeBatchEdit extends AtvRemoteEvent {
  const AtvImeBatchEdit(this.imeCounter, this.fieldCounter);

  final int imeCounter;
  final int fieldCounter;
}

class AtvImeShow extends AtvRemoteEvent {
  const AtvImeShow(this.fieldCounter);

  final int fieldCounter;
}

/// The remote is ready, and whether the TV is on.
class AtvStarted extends AtvRemoteEvent {
  const AtvStarted(this.on);

  final bool on;
}

class AtvVolume extends AtvRemoteEvent {
  const AtvVolume({
    required this.level,
    required this.max,
    required this.muted,
  });

  final int level;
  final int max;
  final bool muted;
}
