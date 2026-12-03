import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../../codecs/proto_wire.dart';
import '../../transports/udp_transport.dart' show TransportTimeoutException;
import '../channels.dart' show CommandFailedException, SecretNeededException;
import '../http_channel.dart' show SecretRejectedException;
import 'esphome_api.dart';
import 'esphome_frames.dart';
import 'noise.dart';

/// The device refused the API password, or wants one.
class EsphomePasswordException extends SecretNeededException {
  EsphomePasswordException(super.message) : super(secretKey: 'password');
}

/// One open native API connection to an ESPHome device (TCP 6053): the
/// Hello, the legacy password Connect, DeviceInfo, ListEntities, then
/// SubscribeStates, after which the device pushes every state change. It
/// answers the device's Ping and GetTime, and closes on Disconnect.
///
/// With [psk] (the 32-byte key from the device's base64 `encryption: key:`)
/// the connection runs Noise_NNpsk0_25519_ChaChaPoly_SHA256 first, the way
/// aioesphomeapi `_frame_helper/noise.py` does; without it, plaintext.
class EsphomeConnection {
  EsphomeConnection._(this._socket, this._timeout);

  final Socket _socket;
  final Duration _timeout;
  EsphomeFramer? _framer;
  NoiseFrames? _noiseFrames;
  final _incoming = StreamController<EsphomeMessage>.broadcast();
  final _handshake = StreamController<Uint8List>.broadcast();
  final _states = StreamController<({int key, Object? value})>.broadcast();
  final _closed = Completer<void>();
  Object? _failure;

  /// The device's name, from the Noise server hello or HelloResponse.
  var name = '';
  String? mac;
  var info = <String, Object?>{};
  var entities = <EsphomeEntity>[];

  /// The last value of each entity, by key.
  final values = <int, Object?>{};

  /// Every state the device pushes after [subscribe].
  Stream<({int key, Object? value})> get states => _states.stream;

  /// Completes when the socket closes, for any reason.
  Future<void> get done => _closed.future;
  bool get isOpen => !_closed.isCompleted;

  static Future<EsphomeConnection> open({
    required String host,
    int port = 6053,
    Uint8List? psk,
    String password = '',
    String clientInfo = 'OmniFlow',
    Duration timeout = const Duration(seconds: 5),
    DateTime Function()? clock,
  }) async {
    final Socket socket;
    try {
      socket = await Socket.connect(host, port, timeout: timeout);
    } on SocketException catch (e) {
      throw TransportTimeoutException(
        'no ESPHome API at $host:$port: ${e.osError?.message ?? e.message}',
      );
    }
    socket.setOption(SocketOption.tcpNoDelay, true);
    final c = EsphomeConnection._(socket, timeout).._clock = clock;
    c._listen(psk != null);
    try {
      if (psk != null) await c._noiseHandshake(psk);
      await c._login(clientInfo, password);
      return c;
    } on Object {
      await c.close();
      rethrow;
    }
  }

  DateTime Function()? _clock;

  void _listen(bool noise) {
    if (noise) {
      _noiseFrames = NoiseFrames();
    } else {
      _framer = PlainFramer();
    }
    _socket.listen(
      (chunk) {
        try {
          final framer = _framer;
          if (framer != null) {
            for (final m in framer.add(chunk)) {
              _onMessage(m);
            }
          } else {
            for (final f in _noiseFrames!.add(chunk)) {
              _handshake.add(f);
            }
          }
        } on Object catch (e) {
          _fail(e);
        }
      },
      onError: _fail,
      onDone: () => _fail(null),
      cancelOnError: true,
    );
  }

  Future<void> _noiseHandshake(Uint8List psk) async {
    final hs = NoiseHandshake(initiator: true, psk: psk);
    final frames = _handshake.stream.timeout(_timeout);
    final next = StreamIterator(frames);
    try {
      _socket.add(NoiseFrames.clientHello(hs.writeMessage()));
      final hello = await _nextFrame(next);
      final server = readServerHello(hello);
      name = server.name;
      mac = server.mac;
      final reply = await _nextFrame(next);
      if (reply.isEmpty || reply[0] != 0x00) {
        final why = String.fromCharCodes(reply.skip(1));
        if (why.contains('MAC')) {
          throw SecretRejectedException(
            'the device refused the encryption key: it is not the one in '
            'its configuration',
            secretKey: 'noiseKey',
          );
        }
        throw CommandFailedException(
          'the device refused the encrypted connection: $why',
        );
      }
      try {
        hs.readMessage(reply.sublist(1));
      } on NoiseDecryptException {
        throw SecretRejectedException(
          'the device answered with another encryption key',
          secretKey: 'noiseKey',
        );
      }
      final (send, receive) = hs.split();
      final framer = NoiseFramer(send, receive, _noiseFrames);
      _framer = framer;
    } finally {
      await next.cancel();
    }
  }

  Future<Uint8List> _nextFrame(StreamIterator<Uint8List> frames) async {
    try {
      if (await frames.moveNext()) return frames.current;
    } on TimeoutException {
      throw TransportTimeoutException('the ESPHome device did not answer');
    }
    throw _closedReason();
  }

  /// Why the connection ended, as the exception a command fails with: a
  /// device that encrypts asks for its `noiseKey`.
  Exception _closedReason() => switch (_failure) {
    EsphomeFrameException(wantsKey: true, :final message) =>
      SecretNeededException(message, secretKey: 'noiseKey'),
    EsphomeFrameException(:final message) => CommandFailedException(message),
    _ => CommandFailedException('the ESPHome device closed the connection'),
  };

  Future<void> _login(String clientInfo, String password) async {
    final hello = await request(
      EsphomeCommand.hello(clientInfo),
      EsphomeMsg.helloResponse,
    );
    final h = ProtoMessage.decode(hello);
    if ((h.string(4) ?? '').isNotEmpty) name = h.string(4)!;
    final connect = await request(
      EsphomeCommand.connect(password),
      EsphomeMsg.connectResponse,
    );
    if (ProtoMessage.decode(connect).boolean(1) == true) {
      throw EsphomePasswordException(
        password.isEmpty
            ? 'the device wants its API password. Store it as the password '
                  'secret'
            : 'the device refused the API password',
      );
    }
  }

  /// DeviceInfoResponse, by field name (api.proto field numbers).
  Future<Map<String, Object?>> deviceInfo() async {
    final m = ProtoMessage.decode(
      await request(
        EsphomeCommand.empty(EsphomeMsg.deviceInfoRequest),
        EsphomeMsg.deviceInfoResponse,
      ),
    );
    String? s(int f) => (m.string(f)?.isEmpty ?? true) ? null : m.string(f);
    info = {
      'name': ?s(2),
      'mac': ?s(3),
      'esphomeVersion': ?s(4),
      'compiled': ?s(5),
      'model': ?s(6),
      'project': ?s(8),
      'projectVersion': ?s(9),
      'manufacturer': ?s(12),
      'friendlyName': ?s(13),
      'usesPassword': m.boolean(1) == true,
    };
    mac ??= s(3);
    return info;
  }

  /// Every entity, until ListEntitiesDone.
  Future<List<EsphomeEntity>> listEntities() async {
    final found = <EsphomeEntity>[];
    final done = Completer<void>();
    final sub = _incoming.stream.listen((m) {
      if (m.$1 == EsphomeMsg.listEntitiesDone) {
        if (!done.isCompleted) done.complete();
        return;
      }
      final e = EsphomeEntity.decode(m.$1, m.$2);
      if (e != null) found.add(e);
    });
    try {
      send(EsphomeCommand.empty(EsphomeMsg.listEntitiesRequest));
      await Future.any([done.future, _closedError()]).timeout(_timeout);
    } on TimeoutException {
      throw TransportTimeoutException(
        'the ESPHome device did not list its '
        'entities in time',
      );
    } finally {
      await sub.cancel();
    }
    entities = found;
    return found;
  }

  /// Asks for every state now and every change after.
  void subscribe() =>
      send(EsphomeCommand.empty(EsphomeMsg.subscribeStatesRequest));

  void send((int, Uint8List) message) {
    if (!isOpen) {
      throw CommandFailedException('the ESPHome connection is closed');
    }
    _socket.add(_framer!.encode(message.$1, message.$2));
  }

  /// Sends [message] and waits for the first reply of type [reply].
  Future<Uint8List> request((int, Uint8List) message, int reply) async {
    final answer = _incoming.stream.firstWhere((m) => m.$1 == reply);
    send(message);
    try {
      final m = await Future.any([answer, _closedError()]).timeout(_timeout);
      return m.$2;
    } on TimeoutException {
      throw TransportTimeoutException('the ESPHome device did not answer');
    } on StateError {
      // The message stream ended: the socket closed before the reply.
      return (await _closedError()).$2;
    }
  }

  /// Fails with why the connection closed, when it does.
  Future<EsphomeMessage> _closedError() =>
      _closed.future.then((_) => throw _closedReason());

  void _onMessage(EsphomeMessage m) {
    switch (m.$1) {
      case EsphomeMsg.pingRequest:
        send(EsphomeCommand.empty(EsphomeMsg.pingResponse));
        return;
      case EsphomeMsg.getTimeRequest:
        send(EsphomeCommand.getTime((_clock ?? DateTime.now)()));
        return;
      case EsphomeMsg.disconnectRequest:
        send(EsphomeCommand.empty(EsphomeMsg.disconnectResponse));
        unawaited(close());
        return;
    }
    final state = decodeEsphomeState(m.$1, m.$2);
    if (state != null) {
      values[state.key] = state.value;
      if (!_states.isClosed) _states.add(state);
    }
    if (!_incoming.isClosed) _incoming.add(m);
  }

  void _fail(Object? error) {
    _failure ??= error;
    if (!_closed.isCompleted) _closed.complete();
    _socket.destroy();
    _incoming.close();
    _handshake.close();
    _states.close();
  }

  /// Says goodbye when it can, then closes.
  Future<void> close() async {
    if (!isOpen) return;
    try {
      if (_framer != null) {
        send(EsphomeCommand.empty(EsphomeMsg.disconnectRequest));
        await _socket.flush().timeout(const Duration(milliseconds: 300));
      }
    } on Object {
      // Closing anyway.
    }
    _fail(null);
  }
}
