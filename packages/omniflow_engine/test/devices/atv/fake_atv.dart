import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:omniflow_engine/src/codecs/proto_wire.dart';
import 'package:omniflow_engine/src/devices/adb/adb_key.dart';
import 'package:omniflow_engine/src/devices/adb/adb_tls.dart';
import 'package:pointycastle/export.dart';

/// A loopback Android TV running the Remote protocol v2: a pairing port
/// that shows a code and checks the secret, and a remote port that runs
/// the configure exchange, pings, reports its state and records what it
/// is sent. Message shapes follow androidtvremote2's polo.proto and
/// remotemessage.proto (github.com/tronikos/androidtvremote2), field by
/// field, so the client is checked against the wire format rather than
/// against itself.
class FakeAndroidTv {
  FakeAndroidTv._(this.key, this._pairingServer, this._remoteServer) {
    _pairingServer.listen(_servePairing);
    _remoteServer.listen(_serveRemote);
  }

  static Future<FakeAndroidTv> start({
    required AdbHostKey key,
    required String clientCertificatePem,
  }) async {
    final context = SecurityContext()
      ..useCertificateChainBytes(
        utf8.encode(adbCertificatePem(key, subject: const [('2.5.4.3', 'tv')])),
      )
      ..usePrivateKeyBytes(utf8.encode(key.toPem()))
      ..setTrustedCertificatesBytes(utf8.encode(clientCertificatePem));
    Future<SecureServerSocket> bind() => SecureServerSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
      context,
      requestClientCertificate: true,
    );
    return FakeAndroidTv._(key, await bind(), await bind());
  }

  final AdbHostKey key;
  final SecureServerSocket _pairingServer;
  final SecureServerSocket _remoteServer;

  int get pairingPort => _pairingServer.port;
  int get remotePort => _remoteServer.port;

  /// The code on screen once a pairing reached it.
  String? code;
  final codeShown = Completer<String>();

  /// Client identities (their public key hashes) that paired.
  final trusted = <String>{};

  /// Every pairing message the TV received, by its OuterMessage field.
  final pairingSteps = <int>[];
  var pairingVersion = 0;
  String? clientName;

  /// Remote service records.
  final keys = <(int, int)>[];
  final texts = <(String, int, int)>[];
  final links = <String>[];
  int? configuredFeatures;
  int? activeFeatures;
  final pongs = <int>[];
  final remoteSockets = <SecureSocket>[];

  /// What the TV reports when a remote connects.
  var on = true;
  var app = 'com.example.player';
  var volume = 8;
  var volumeMax = 15;
  var muted = false;
  var imeCounter = 7;
  var fieldCounter = 3;

  /// Features the TV says it supports, `remote_configure.code1`.
  var supported = 1 | 2 | 4 | 8 | 32 | 64 | 512;

  static Uint8List _outer(int field, [ProtoWriter? body, int status = 200]) {
    final w = ProtoWriter()
      ..varint(1, 2)
      ..varint(2, status);
    if (body != null) w.message(field, body);
    return w.toBytes();
  }

  void _send(Socket s, List<int> message) => s.add(VarintFramer.frame(message));

  Future<void> _servePairing(SecureSocket socket) async {
    unawaited(socket.done.catchError((_) {}));
    final framer = VarintFramer();
    final client = socket.peerCertificate;
    await for (final chunk in socket) {
      for (final raw in framer.add(chunk)) {
        final m = ProtoMessage.decode(raw);
        pairingVersion = m.integer(1) ?? 0;
        final step = [10, 20, 30, 40].where(m.has).firstOrNull;
        if (step != null) pairingSteps.add(step);
        switch (step) {
          case 10:
            clientName = m.message(10)?.string(2);
            _send(socket, _outer(11, ProtoWriter()..string(1, 'Fake TV')));
          case 20:
            final options = m.message(20)!;
            final enc = options.messages(1).first;
            if (enc.integer(1) != 3 || enc.integer(2) != 6) {
              _send(socket, _outer(0, null, 401));
              break;
            }
            _send(socket, _outer(20, ProtoWriter()..varint(3, 1)));
          case 30:
            _send(socket, _outer(31, ProtoWriter()));
            code = _makeCode(client!.der);
            if (!codeShown.isCompleted) codeShown.complete(code);
          case 40:
            final secret = m.message(40)!.bytes(1)!;
            final expected = _hash(client!.der, code!);
            if (_equal(secret, expected)) {
              trusted.add(adbIdentitySha256(client.der));
              _send(socket, _outer(41, ProtoWriter()..bytes(1, secret)));
            } else {
              _send(socket, _outer(0, null, 402));
            }
            await socket.flush();
            socket.destroy();
            return;
        }
      }
    }
  }

  final _random = Random();

  String _makeCode(Uint8List clientDer) {
    final nonce = [_random.nextInt(256), _random.nextInt(256)];
    final nonceHex = nonce
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join()
        .toUpperCase();
    final check = _hashFor(clientDer, nonce)[0];
    return '${check.toRadixString(16).padLeft(2, '0').toUpperCase()}$nonceHex';
  }

  Uint8List _hash(Uint8List clientDer, String code) => _hashFor(clientDer, [
    int.parse(code.substring(2, 4), radix: 16),
    int.parse(code.substring(4, 6), radix: 16),
  ]);

  Uint8List _hashFor(Uint8List clientDer, List<int> nonce) {
    final c = certificateRsaKey(clientDer)!;
    List<int> bytes(BigInt v) {
      final out = <int>[];
      for (var x = v; x > BigInt.zero; x >>= 8) {
        out.insert(0, (x & BigInt.from(255)).toInt());
      }
      return out;
    }

    return SHA256Digest().process(
      Uint8List.fromList([
        ...bytes(c.modulus),
        ...bytes(c.exponent),
        ...bytes(key.modulus),
        ...bytes(key.publicExponent),
        ...nonce,
      ]),
    );
  }

  static bool _equal(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  Future<void> _serveRemote(SecureSocket socket) async {
    final der = socket.peerCertificate?.der;
    if (der == null || !trusted.contains(adbIdentitySha256(der))) {
      socket.destroy();
      return;
    }
    remoteSockets.add(socket);
    // A client that closes at once (a pin mismatch) resets the socket.
    unawaited(socket.done.catchError((_) {}));
    final framer = VarintFramer();
    _send(
      socket,
      (ProtoWriter()..message(
            1,
            ProtoWriter()
              ..varint(1, supported)
              ..message(
                2,
                ProtoWriter()
                  ..string(1, 'Fake TV')
                  ..string(2, 'Fake'),
              ),
          ))
          .toBytes(),
    );
    try {
      await for (final chunk in socket) {
        for (final raw in framer.add(chunk)) {
          _remoteMessage(socket, ProtoMessage.decode(raw));
        }
      }
    } on SocketException {
      // The client went away.
    }
  }

  void _remoteMessage(SecureSocket socket, ProtoMessage m) {
    if (m.message(1) case final c?) {
      configuredFeatures = c.integer(1);
      _send(
        socket,
        (ProtoWriter()..message(2, ProtoWriter()..varint(1, 622))).toBytes(),
      );
      return;
    }
    if (m.message(2) case final a?) {
      activeFeatures = a.integer(1);
      _send(
        socket,
        (ProtoWriter()..message(8, ProtoWriter()..varint(1, 41))).toBytes(),
      );
      _send(
        socket,
        (ProtoWriter()..message(
              20,
              ProtoWriter()
                ..message(
                  1,
                  ProtoWriter()
                    ..varint(1, imeCounter)
                    ..string(12, app),
                )
                ..message(2, ProtoWriter()..varint(1, fieldCounter)),
            ))
            .toBytes(),
      );
      _send(
        socket,
        (ProtoWriter()..message(
              50,
              ProtoWriter()
                ..varint(6, volumeMax)
                ..varint(7, volume)
                ..boolean(8, muted),
            ))
            .toBytes(),
      );
      _send(
        socket,
        (ProtoWriter()..message(40, ProtoWriter()..boolean(1, on))).toBytes(),
      );
      return;
    }
    if (m.message(9) case final p?) {
      pongs.add(p.integer(1) ?? -1);
      return;
    }
    if (m.message(10) case final k?) {
      keys.add((k.integer(1) ?? -1, k.integer(2) ?? -1));
      return;
    }
    if (m.message(21) case final e?) {
      final info = e.messages(3).first.message(2)!;
      texts.add((info.string(3)!, e.int32(1) ?? -1, e.int32(2) ?? -1));
      return;
    }
    if (m.message(90) case final l?) {
      links.add(l.string(1)!);
    }
  }

  /// Sends an unprompted state change to every connected remote.
  void report({bool? on, String? app, int? volume}) {
    for (final s in remoteSockets) {
      if (app != null) {
        _send(
          s,
          (ProtoWriter()..message(
                20,
                ProtoWriter()..message(1, ProtoWriter()..string(12, app)),
              ))
              .toBytes(),
        );
      }
      if (volume != null) {
        _send(
          s,
          (ProtoWriter()..message(
                50,
                ProtoWriter()
                  ..varint(6, volumeMax)
                  ..varint(7, volume),
              ))
              .toBytes(),
        );
      }
      if (on != null) {
        _send(
          s,
          (ProtoWriter()..message(40, ProtoWriter()..boolean(1, on))).toBytes(),
        );
      }
    }
  }

  Future<void> close() async {
    for (final s in remoteSockets) {
      s.destroy();
    }
    await _pairingServer.close();
    await _remoteServer.close();
  }
}
