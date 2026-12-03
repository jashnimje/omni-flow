import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

import '../../codecs/proto_wire.dart';
import '../../transports/udp_transport.dart' show TransportTimeoutException;
import '../adb/adb_tls.dart';
import '../channels.dart';
import '../tv/tv_socket.dart' show TvCertificateMismatchException;
import 'atv_identity.dart';
import 'atv_messages.dart';

/// Pairing with the code failed: [wrongCode] when the code did not match,
/// otherwise the TV refused or stopped answering.
class AtvPairingException extends CommandFailedException {
  AtvPairingException(super.message, {this.wrongCode = false});

  final bool wrongCode;
}

/// One TLS connection to an Android TV carrying varint-framed protobuf
/// messages, read in order.
class AtvSocket {
  AtvSocket._(this._socket) {
    _socket.listen(
      (chunk) {
        try {
          for (final m in _framer.add(chunk)) {
            _offer(m);
          }
        } on ProtoFormatException {
          close();
        }
      },
      onError: (_) => close(),
      onDone: close,
      cancelOnError: true,
    );
  }

  /// Opens TLS to [host]:[port] presenting [identity]. Any server
  /// certificate is accepted here and checked by the caller against its
  /// pin, since the TV's own is self-signed.
  static Future<AtvSocket> connect(
    String host,
    int port,
    AtvIdentity identity, {
    required Duration timeout,
  }) async {
    try {
      final socket = await SecureSocket.connect(
        host,
        port,
        context: identity.context,
        onBadCertificate: (_) => true,
        timeout: timeout,
      );
      return AtvSocket._(socket);
    } on HandshakeException catch (e) {
      throw AtvHandshakeException(
        '$host refused the TLS connection: ${e.message}',
      );
    } on TlsException catch (e) {
      throw AtvHandshakeException(
        '$host refused the TLS connection: ${e.message}',
      );
    } on SocketException catch (e) {
      if (e.message.contains('timed out') ||
          e.osError?.errorCode == 60 ||
          e.osError?.errorCode == 110) {
        throw TransportTimeoutException('no answer from $host:$port');
      }
      rethrow;
    }
  }

  final SecureSocket _socket;
  final _framer = VarintFramer(maxMessage: 256 * 1024);
  final _queue = Queue<Uint8List>();
  final _waiters = Queue<Completer<Uint8List?>>();
  final _listeners = <void Function(Uint8List)>[];
  var _closed = false;

  bool get isClosed => _closed;

  /// SHA-256 of the TV certificate's public key, lowercase hex: its
  /// identity, which survives the TV issuing itself a new certificate.
  String? get presentedIdentity {
    final der = _socket.peerCertificate?.der;
    return der == null ? null : adbIdentitySha256(der);
  }

  ({BigInt modulus, BigInt exponent})? get serverKey {
    final der = _socket.peerCertificate?.der;
    return der == null ? null : certificateRsaKey(der);
  }

  /// Every message from now on goes to [listener] instead of [next].
  void listen(void Function(Uint8List message) listener) {
    _listeners.add(listener);
    while (_queue.isNotEmpty) {
      listener(_queue.removeFirst());
    }
  }

  void _offer(Uint8List message) {
    if (_listeners.isNotEmpty) {
      for (final l in [..._listeners]) {
        l(message);
      }
      return;
    }
    if (_waiters.isNotEmpty) {
      _waiters.removeFirst().complete(message);
    } else {
      _queue.add(message);
    }
  }

  /// The next message, or null when the TV closed the connection.
  Future<Uint8List?> next(Duration timeout) {
    if (_queue.isNotEmpty) return Future.value(_queue.removeFirst());
    if (_closed) return Future.value(null);
    final c = Completer<Uint8List?>();
    _waiters.add(c);
    return c.future.timeout(
      timeout,
      onTimeout: () {
        _waiters.remove(c);
        throw TimeoutException('no answer', timeout);
      },
    );
  }

  void send(List<int> message) {
    if (_closed) throw const SocketException('the TV closed the connection');
    _socket.add(VarintFramer.frame(message));
  }

  final _done = Completer<void>();

  /// Completes once the connection is closed by either side.
  Future<void> get done => _done.future;

  void close() {
    if (_closed) return;
    _closed = true;
    _socket.destroy();
    while (_waiters.isNotEmpty) {
      _waiters.removeFirst().complete(null);
    }
    if (!_done.isCompleted) _done.complete();
  }
}

/// The TV ended the TLS handshake. On the remote port that is what a TV
/// that does not trust this client does.
class AtvHandshakeException extends CommandFailedException {
  AtvHandshakeException(super.message);
}

Uint8List _sha256(List<int> data) =>
    SHA256Digest().process(Uint8List.fromList(data));

/// A pairing in progress: the TV shows a code, and [finish] answers it.
class AtvPairing {
  AtvPairing._(this._socket, this._identity, this.host);

  /// Connects to the pairing port and runs the handshake until the TV
  /// shows its code.
  static Future<AtvPairing> start({
    required String host,
    required int port,
    required AtvIdentity identity,
    required String clientName,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final socket = await AtvSocket.connect(
      host,
      port,
      identity,
      timeout: timeout,
    );
    final pairing = AtvPairing._(socket, identity, host);
    try {
      socket.send(atvPairingRequest(clientName));
      await pairing._expect(AtvPairingStep.requestAck, timeout);
      socket.send(atvPairingOptions());
      await pairing._expect(AtvPairingStep.options, timeout);
      socket.send(atvPairingConfiguration());
      await pairing._expect(AtvPairingStep.configurationAck, timeout);
    } catch (_) {
      socket.close();
      rethrow;
    }
    return pairing;
  }

  final AtvSocket _socket;
  final AtvIdentity _identity;
  final String host;

  bool get isClosed => _socket.isClosed;

  Future<void> _expect(AtvPairingStep step, Duration timeout) async {
    final Uint8List? raw;
    try {
      raw = await _socket.next(timeout);
    } on TimeoutException {
      throw AtvPairingException('$host stopped answering while pairing');
    }
    if (raw == null) {
      throw AtvPairingException('$host closed the connection while pairing');
    }
    final reply = AtvPairingReply.decode(raw);
    if (!reply.ok) {
      throw AtvPairingException(
        reply.status == atvStatusBadSecret
            ? 'the TV did not accept the code'
            : '$host refused pairing (status ${reply.status})',
        wrongCode: reply.status == atvStatusBadSecret,
      );
    }
    if (reply.step != step) {
      throw AtvPairingException('$host answered out of order while pairing');
    }
  }

  /// Sends the secret for [code]. Returns the TV's identity, which the
  /// caller pins. A code that does not match is refused here, before
  /// anything is sent, and the TV keeps showing it so it can be typed
  /// again.
  Future<String> finish(
    String code, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    if (!atvPairingCodePattern.hasMatch(code.trim())) {
      throw AtvPairingException(
        'the code is the six letters and digits the TV shows',
        wrongCode: true,
      );
    }
    final server = _socket.serverKey;
    final identity = _socket.presentedIdentity;
    if (server == null || identity == null) {
      _socket.close();
      throw AtvPairingException('$host presented no RSA certificate');
    }
    final secret = atvPairingSecretFor(
      code: code,
      clientModulus: _identity.key.modulus,
      clientExponent: _identity.key.publicExponent,
      serverModulus: server.modulus,
      serverExponent: server.exponent,
      sha256: _sha256,
    );
    if (secret == null) {
      throw AtvPairingException(
        'that is not the code the TV shows',
        wrongCode: true,
      );
    }
    try {
      _socket.send(atvPairingSecret(secret));
      await _expect(AtvPairingStep.secretAck, timeout);
    } finally {
      _socket.close();
    }
    return identity;
  }

  void close() => _socket.close();
}

/// What the remote service has said about the TV so far.
class AtvState {
  bool? on;
  String? app;
  int? volume;
  int? volumeMax;
  bool? muted;
  String? model;
  String? vendor;

  /// The volume as 0 to 100.
  int? get volumePercent {
    final v = volume;
    final max = volumeMax;
    if (v == null || max == null || max <= 0) return null;
    return (v * 100 / max).round();
  }

  Map<String, Object?> toJson() => {
    if (on != null) 'power': on! ? 'on' : 'off',
    'app': ?app,
    'volume': ?volumePercent,
    'muted': ?muted,
  };
}

/// A connected, configured remote: keys, text and app links go out, and
/// the TV's power, app and volume come back into [state].
class AtvRemote {
  AtvRemote._(this._socket, this.host, this.port);

  /// Connects to the remote port, checks the TV against [pinnedIdentity]
  /// and runs the configure exchange until the TV says the remote started.
  static Future<AtvRemote> connect({
    required String host,
    required int port,
    required AtvIdentity identity,
    required String deviceId,
    required String pinnedIdentity,
    Duration timeout = const Duration(seconds: 5),
    void Function(AtvState state)? onChange,
  }) async {
    final socket = await AtvSocket.connect(
      host,
      port,
      identity,
      timeout: timeout,
    );
    final presented = socket.presentedIdentity;
    if (presented == null || presented != pinnedIdentity) {
      socket.close();
      throw TvCertificateMismatchException(
        deviceId: deviceId,
        pinned: pinnedIdentity,
        presented: presented ?? 'none',
      );
    }
    final remote = AtvRemote._(socket, host, port).._onChange = onChange;
    socket.listen(remote._handle);
    try {
      await Future.any([
        remote._started.future,
        socket.done.then(
          (_) => throw AtvHandshakeException(
            '$host closed the remote connection before it started',
          ),
        ),
      ]).timeout(timeout);
    } on TimeoutException {
      socket.close();
      throw TransportTimeoutException('$host did not start its remote');
    }
    return remote;
  }

  final AtvSocket _socket;
  final String host;
  final int port;
  final state = AtvState();
  void Function(AtvState state)? _onChange;
  final _started = Completer<void>();
  var _features = AtvFeature.wanted;
  var _imeCounter = 0;
  var _fieldCounter = 0;
  var _counterFromInject = false;

  bool get isClosed => _socket.isClosed;

  Future<void> get done => _socket.done;

  /// The features both sides support.
  int get features => _features;

  void _handle(Uint8List raw) {
    final AtvRemoteEvent? event;
    try {
      event = AtvRemoteEvent.decode(raw);
    } on ProtoFormatException {
      return;
    }
    var changed = false;
    switch (event) {
      case AtvConfigureRequest(:final features, :final model, :final vendor):
        _features = AtvFeature.wanted & features;
        state
          ..model = model
          ..vendor = vendor;
        _send(atvConfigure(_features));
      case AtvSetActiveRequest():
        _send(atvSetActive(_features));
      case AtvPing(:final value):
        _send(atvPingResponse(value));
      case AtvImeInject(:final app, :final imeCounter, :final fieldCounter):
        if (app != null && app.isNotEmpty && app != state.app) {
          state.app = app;
          changed = true;
        }
        _imeCounter = imeCounter;
        _fieldCounter = fieldCounter;
        _counterFromInject = imeCounter != 0 || fieldCounter != 0;
      case AtvImeShow(:final fieldCounter):
        _fieldCounter = fieldCounter;
      case AtvImeBatchEdit(:final imeCounter, :final fieldCounter):
        if (!_counterFromInject) {
          _imeCounter = imeCounter;
          _fieldCounter = fieldCounter;
        }
      case AtvStarted(:final on):
        changed = state.on != on;
        state.on = on;
        if (!_started.isCompleted) _started.complete();
      case AtvVolume(:final level, :final max, :final muted):
        changed =
            state.volume != level ||
            state.volumeMax != max ||
            state.muted != muted;
        state
          ..volume = level
          ..volumeMax = max
          ..muted = muted;
      case AtvError() || null:
        break;
    }
    if (changed) _onChange?.call(state);
  }

  void _send(List<int> message) {
    if (!_socket.isClosed) _socket.send(message);
  }

  void _need(int feature, String what) {
    if (_features & feature == 0) {
      throw CommandFailedException('$host does not take $what over its remote');
    }
  }

  /// Presses [keycode] (an Android `KEYCODE_*` value), or holds it.
  void key(int keycode, {bool longPress = false}) {
    _need(AtvFeature.key, 'keys');
    if (longPress) {
      _socket.send(atvKey(keycode, AtvKeyDirection.startLong));
      _socket.send(atvKey(keycode, AtvKeyDirection.endLong));
    } else {
      _socket.send(atvKey(keycode));
    }
  }

  /// Types [text] into the field in focus. Any language works: the TV's
  /// keyboard takes the text as it is.
  void text(String text) {
    _need(AtvFeature.ime, 'typed text');
    _socket.send(
      atvText(text, imeCounter: _imeCounter, fieldCounter: _fieldCounter),
    );
  }

  /// Opens [link] on the TV: a web address an app handles, or
  /// `market://launch?id=<package>` for an app by its package.
  void link(String link) {
    _need(AtvFeature.appLink, 'app links');
    _socket.send(atvAppLink(link));
  }

  void close() => _socket.close();
}
