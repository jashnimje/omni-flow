import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:omniflow_engine/src/codecs/proto_wire.dart';

/// A Cast v2 receiver on loopback TLS, built from the message shapes the
/// open-source senders use (pychromecast `socket_client.py` and
/// `controllers/media.py`, node-castv2 `cast_channel.proto`): 4-byte
/// big-endian frames of `CastMessage` protobufs, CONNECT and CLOSE,
/// PING and PONG, RECEIVER_STATUS with its applications and volume, LAUNCH
/// of the Default Media Receiver, and the media session's LOAD, PLAY,
/// PAUSE, SEEK, STOP and MEDIA_STATUS. Its framing and field numbers are
/// written here apart from the engine's `CastMessage`, so a mistake there
/// would not pass.
class FakeCastReceiver {
  FakeCastReceiver._(this.server) {
    server.listen(_serve);
  }

  static Future<FakeCastReceiver> start(SecurityContext tls) async =>
      FakeCastReceiver._(
        await SecureServerSocket.bind(InternetAddress.loopbackIPv4, 0, tls),
      );

  final SecureServerSocket server;
  int get port => server.port;

  /// Every JSON message received, with its namespace and destination.
  final received = <(String ns, String to, Map<String, Object?> body)>[];

  /// PONGs the sender sent back to the fake's own PINGs.
  var pongs = 0;
  var connections = 0;

  String? appId;
  final transportId = 'web-7';
  double level = 0.5;
  bool muted = false;

  String? playerState;
  Map<String, Object?>? media;
  double currentTime = 0;
  final mediaSessionId = 3;

  /// LOAD answers LOAD_FAILED instead.
  bool failLoad = false;

  /// The fake pings the sender this often, as a real receiver does.
  Duration? pingEvery;

  Future<void> close() => server.close();

  void _serve(SecureSocket socket) {
    connections++;
    var buffer = <int>[];
    Timer? pinger;
    socket.done.catchError((Object _) => pinger?.cancel());
    if (pingEvery case final every?) {
      pinger = Timer.periodic(every, (_) {
        _send(socket, 'urn:x-cast:com.google.cast.tp.heartbeat', 'sender-0', {
          'type': 'PING',
        }, from: 'receiver-0');
      });
    }
    socket.listen(
      (chunk) {
        buffer = [...buffer, ...chunk];
        while (buffer.length >= 4) {
          final n = ByteData.sublistView(
            Uint8List.fromList(buffer.sublist(0, 4)),
          ).getUint32(0);
          if (buffer.length < 4 + n) break;
          final m = ProtoMessage.decode(buffer.sublist(4, 4 + n));
          buffer = buffer.sublist(4 + n);
          _handle(
            socket,
            m.string(2)!,
            m.string(3)!,
            m.string(4)!,
            jsonDecode(m.string(6)!) as Map<String, Object?>,
          );
        }
      },
      onDone: () => pinger?.cancel(),
      onError: (Object _) => pinger?.cancel(),
    );
  }

  void _handle(
    SecureSocket socket,
    String from,
    String to,
    String ns,
    Map<String, Object?> body,
  ) {
    received.add((ns, to, body));
    final id = body['requestId'];
    void answer(String namespace, Map<String, Object?> reply) =>
        _send(socket, namespace, from, {...reply, 'requestId': ?id}, from: to);
    switch ((ns.split('.').last, body['type'])) {
      case ('heartbeat', 'PING'):
        _send(socket, ns, from, {'type': 'PONG'}, from: to);
      case ('heartbeat', 'PONG'):
        pongs++;
      case ('connection', _):
        break;
      case ('receiver', 'GET_STATUS'):
        answer(ns, receiverStatus());
      case ('receiver', 'LAUNCH'):
        appId = body['appId'] as String;
        playerState = null;
        media = null;
        answer(ns, receiverStatus());
      case ('receiver', 'SET_VOLUME'):
        final v = body['volume'] as Map;
        if (v['level'] case final num l) level = l.toDouble();
        if (v['muted'] case final bool m) muted = m;
        answer(ns, receiverStatus());
      case ('media', 'GET_STATUS'):
        answer(ns, mediaStatus());
      case ('media', 'LOAD'):
        if (failLoad) {
          answer(ns, {'type': 'LOAD_FAILED'});
          return;
        }
        media = Map<String, Object?>.from(body['media'] as Map);
        currentTime = (body['currentTime'] as num? ?? 0).toDouble();
        playerState = 'PLAYING';
        answer(ns, mediaStatus());
      case ('media', 'PLAY'):
        playerState = 'PLAYING';
        answer(ns, mediaStatus());
      case ('media', 'PAUSE'):
        playerState = 'PAUSED';
        answer(ns, mediaStatus());
      case ('media', 'SEEK'):
        currentTime = (body['currentTime'] as num).toDouble();
        answer(ns, mediaStatus());
      case ('media', 'STOP'):
        playerState = 'IDLE';
        media = null;
        answer(ns, mediaStatus());
      default:
        answer(ns, {'type': 'INVALID_REQUEST', 'reason': 'INVALID_COMMAND'});
    }
  }

  Map<String, Object?> receiverStatus() => {
    'type': 'RECEIVER_STATUS',
    'status': {
      'applications': [
        if (appId != null)
          {
            'appId': appId,
            'displayName': appId == 'CC1AD845'
                ? 'Default Media Receiver'
                : 'Other app',
            'isIdleScreen': false,
            'namespaces': [
              {'name': 'urn:x-cast:com.google.cast.media'},
            ],
            'sessionId': 'session-1',
            'statusText': 'Ready To Cast',
            'transportId': transportId,
          },
      ],
      'volume': {
        'controlType': 'attenuation',
        'level': level,
        'muted': muted,
        'stepInterval': 0.05,
      },
    },
  };

  Map<String, Object?> mediaStatus() => {
    'type': 'MEDIA_STATUS',
    'status': [
      if (playerState != null && media != null)
        {
          'mediaSessionId': mediaSessionId,
          'playbackRate': 1,
          'playerState': playerState,
          'currentTime': currentTime,
          'supportedMediaCommands': 15,
          'media': {...media!, 'duration': 120.5},
          'volume': {'level': 1, 'muted': false},
        },
    ],
  };

  void _send(
    SecureSocket socket,
    String ns,
    String to,
    Map<String, Object?> body, {
    required String from,
  }) {
    final w = ProtoWriter()
      ..varint(1, 0)
      ..string(2, from)
      ..string(3, to)
      ..string(4, ns)
      ..varint(5, 0)
      ..string(6, jsonEncode(body));
    final bytes = w.toBytes();
    final head = ByteData(4)..setUint32(0, bytes.length);
    socket
      ..add(head.buffer.asUint8List())
      ..add(bytes);
  }
}
