import 'dart:async';
import 'dart:io';

import '../../devices/tv/tv_socket.dart'
    show TvCertificateMismatchException, certificateSha256;
import '../../transports/udp_transport.dart' show TransportTimeoutException;
import '../media_backend.dart';
import 'cast_message.dart';

/// One TLS connection to a Cast device: the virtual connections it has
/// opened (to the receiver, to an app's transport), the heartbeat, and
/// requests matched to their replies by `requestId`.
///
/// Cast devices present self-signed certificates, so the certificate is
/// pinned per device on first use like a TV's ([TvCertificateMismatchException]
/// when it changes). The heartbeat answers the device's PINGs and sends one
/// every [heartbeat]; when nothing at all arrives for three of them the
/// connection is closed, so the next command reconnects.
class CastConnection {
  CastConnection._(
    this._socket, {
    required this.presentedSha256,
    required Duration heartbeat,
  }) {
    _socket.listen(
      _read,
      onError: (Object _) => close(),
      onDone: close,
      cancelOnError: true,
    );
    // A write after the device hung up fails here, not at the add.
    _socket.done.catchError((Object _) => close());
    _lastHeard = DateTime.now();
    _ping = Timer.periodic(heartbeat, (_) {
      if (DateTime.now().difference(_lastHeard) > heartbeat * 3) {
        close();
        return;
      }
      _send(CastMessage.ofJson(castHeartbeatNs, {'type': 'PING'}));
    });
  }

  /// Opens TLS to [host]:[port]. [pinnedSha256] is the stored pin, null on
  /// first use; the fingerprint presented is [presentedSha256] for the
  /// caller to store. [deviceId] names the device in a mismatch.
  static Future<CastConnection> open({
    required String deviceId,
    required String host,
    required int port,
    String? pinnedSha256,
    Duration timeout = const Duration(seconds: 5),
    Duration heartbeat = const Duration(seconds: 5),
  }) async {
    final SecureSocket socket;
    try {
      socket = await SecureSocket.connect(
        host,
        port,
        context: SecurityContext(withTrustedRoots: false),
        onBadCertificate: (_) => true,
        timeout: timeout,
      );
    } on HandshakeException catch (e) {
      throw MediaFailedException('the TLS handshake failed (${e.message})');
    } on SocketException catch (e) {
      throw TransportTimeoutException(
        'cannot reach $host:$port (${e.osError?.message ?? e.message})',
      );
    }
    final cert = socket.peerCertificate;
    final presented = cert == null ? null : certificateSha256(cert.der);
    if (presented == null ||
        (pinnedSha256 != null && presented != pinnedSha256)) {
      socket.destroy();
      throw TvCertificateMismatchException(
        deviceId: deviceId,
        pinned: pinnedSha256 ?? 'a certificate',
        presented: presented ?? 'no certificate',
      );
    }
    return CastConnection._(
      socket,
      presentedSha256: presented,
      heartbeat: heartbeat,
    );
  }

  final SecureSocket _socket;

  /// The fingerprint of the certificate the device presented.
  final String presentedSha256;
  final _framer = CastFramer();
  final _connected = <String>{};
  final _waiters = <int, Completer<Map<String, Object?>>>{};
  final _closed = Completer<void>();
  late final Timer _ping;
  late DateTime _lastHeard;
  var _nextRequest = 0;

  /// The last status each namespace pushed (RECEIVER_STATUS, MEDIA_STATUS),
  /// answered or not.
  final latest = <String, Map<String, Object?>>{};

  bool get isClosed => _closed.isCompleted;

  Future<void> get done => _closed.future;

  void _read(List<int> chunk) {
    _lastHeard = DateTime.now();
    final List<CastMessage> messages;
    try {
      messages = _framer.add(chunk);
    } on Exception {
      close();
      return;
    }
    for (final m in messages) {
      final body = m.json;
      if (body == null) continue;
      if (m.namespace == castHeartbeatNs) {
        if (body['type'] == 'PING') {
          _send(
            CastMessage.ofJson(castHeartbeatNs, {
              'type': 'PONG',
            }, destination: m.source),
          );
        }
        continue;
      }
      if (m.namespace == castConnectionNs && body['type'] == 'CLOSE') {
        _connected.remove(m.source);
        if (m.source == castReceiver) close();
        continue;
      }
      if (body['type'] case 'RECEIVER_STATUS' || 'MEDIA_STATUS') {
        latest[m.namespace] = body;
      }
      final id = body['requestId'];
      if (id is int && id != 0) _waiters.remove(id)?.complete(body);
    }
  }

  void _send(CastMessage message) {
    if (isClosed) return;
    _socket.add(message.frame());
  }

  /// Opens the virtual connection to [destination] once.
  void connect(String destination) {
    if (isClosed) throw const SocketException('connection closed');
    if (!_connected.add(destination)) return;
    _send(
      CastMessage.ofJson(castConnectionNs, {
        'type': 'CONNECT',
        'origin': <String, Object?>{},
      }, destination: destination),
    );
  }

  /// Sends [body] on [namespace] to [destination] with a fresh request id
  /// and waits for the reply that carries it.
  Future<Map<String, Object?>> request(
    String namespace,
    Map<String, Object?> body, {
    String destination = castReceiver,
    Duration timeout = const Duration(seconds: 6),
  }) {
    if (isClosed) {
      return Future.error(const SocketException('connection closed'));
    }
    connect(destination);
    final id = ++_nextRequest;
    final waiter = Completer<Map<String, Object?>>();
    _waiters[id] = waiter;
    _send(
      CastMessage.ofJson(namespace, {
        ...body,
        'requestId': id,
      }, destination: destination),
    );
    return waiter.future.timeout(
      timeout,
      onTimeout: () {
        _waiters.remove(id);
        throw TransportTimeoutException(
          'no answer to ${body['type']} within ${timeout.inSeconds} s',
        );
      },
    );
  }

  void close() {
    if (isClosed) return;
    _closed.complete();
    _ping.cancel();
    if (_connected.contains(castReceiver)) {
      _send(CastMessage.ofJson(castConnectionNs, {'type': 'CLOSE'}));
    }
    _socket.destroy();
    final waiting = [..._waiters.values];
    _waiters.clear();
    for (final w in waiting) {
      w.completeError(const SocketException('connection closed'));
    }
  }
}
