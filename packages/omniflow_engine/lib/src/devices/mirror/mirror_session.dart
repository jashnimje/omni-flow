import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../adb/adb_connection.dart';
import '../channels.dart' show CommandFailedException;
import 'h264.dart';
import 'mirror_link.dart';
import 'mirror_packets.dart';
import 'mirror_socket.dart';
import 'scrcpy_server.dart';

/// How much video is kept while no decoder is connected yet: the first
/// pictures with their SPS and PPS, which the decoder needs to start.
const _maxPending = 8 * 1024 * 1024;

/// How much is handed to the decoder socket before waiting for it to
/// take it, so a slow decoder slows the copy instead of filling memory.
const _flushEvery = 1024 * 1024;

/// How much of the server's own output is kept for error messages.
const _maxLog = 4096;

/// Why a session ended, as `tv.mirror.ended` and `tv.mirror.stop` say it.
abstract final class MirrorEnd {
  static const stopped = 'stopped';
  static const decoderClosed = 'decoder_closed';
  static const noDecoder = 'no_decoder';
  static const tvClosed = 'tv_closed';
  static const connectionLost = 'connection_lost';
  static const decoderSlow = 'decoder_slow';
  static const shutdown = 'shutdown';
  static const badStream = 'bad_stream';
}

/// Timings a session waits for, short in tests.
class MirrorTimings {
  const MirrorTimings({
    this.serverStart = const Duration(seconds: 5),
    this.firstPicture = const Duration(seconds: 8),
    this.decoder = const Duration(seconds: 15),
    this.retry = const Duration(milliseconds: 100),
  });

  /// How long the server gets to start listening on its socket.
  final Duration serverStart;

  /// How long the first SPS may take once the video socket is open.
  final Duration firstPicture;

  /// How long a decoder gets to connect and send the token.
  final Duration decoder;
  final Duration retry;
}

/// One live mirror of a TV screen: the scrcpy server running on the TV,
/// its H.264 stream read over ADB, and the private socket the stream is
/// handed to the decoder on, one [encodeMirrorPacket] per encoder output.
/// The video bytes never go through the command channel.
class MirrorSession {
  MirrorSession._(
    this.session,
    this.deviceId,
    this.options,
    this._link,
    this._scid,
    this._onEnded,
  );

  /// Pushes the server when the TV does not have it, starts it, opens its
  /// video socket and waits for the first SPS, so a session that starts
  /// has a picture size. Then serves the stream on a new socket in
  /// [folder] for [MirrorTimings.decoder].
  static Future<MirrorSession> start({
    required String session,
    required String deviceId,
    required MirrorLink link,
    required File server,
    required Directory folder,
    MirrorOptions options = const MirrorOptions(),
    MirrorTimings timings = const MirrorTimings(),
    Random? random,
    void Function(MirrorSession session, String reason)? onEnded,
  }) async {
    final rng = random ?? Random.secure();
    final pushed = await _ensureServer(link, server);
    final s = MirrorSession._(
      session,
      deviceId,
      options,
      link,
      rng.nextInt(0x7fffffff),
      onEnded,
    );
    s.pushedServer = pushed;
    try {
      await s._run(folder, timings, rng);
    } catch (_) {
      await s.stop(MirrorEnd.stopped, quiet: true);
      rethrow;
    }
    return s;
  }

  final String session;
  final String deviceId;
  final MirrorOptions options;
  final MirrorLink _link;
  final int _scid;
  final void Function(MirrorSession session, String reason)? _onEnded;

  /// Whether the server file went to the TV for this session.
  var pushedServer = false;
  final startedAt = DateTime.now();
  DateTime? endedAt;
  String? endReason;

  late final scanner = H264Scanner(onSize: _sized);
  final _size = Completer<void>();

  AdbStream? _exec;
  AdbStream? _video;
  MirrorSocket? _socket;
  MirrorClient? _client;
  int? _pid;
  final _log = StringBuffer();
  final _pending = BytesBuilder(copy: false);
  var _unflushed = 0;
  Future<void>? _ending;

  /// The socket and token the decoder connects with, while it has not.
  String? get socketPath => _socket?.path;
  String? get token => _socket?.token;

  bool get isRunning => _ending == null;
  bool get decoderConnected => _client != null;

  /// The scrcpy server's process id on the TV, once it printed it.
  int? get serverPid => _pid;

  /// What the server printed last, for error messages.
  String get serverLog => _log.toString();

  static Future<bool> _ensureServer(MirrorLink link, File server) async {
    final there = await link.stat(scrcpyServerRemotePath);
    if (there != null && there.size == scrcpyServerSize) {
      final sum = await link.shell(
        'sha256sum $scrcpyServerRemotePath',
        timeout: const Duration(seconds: 10),
      );
      if (sum.trim().split(RegExp(r'\s+')).first == scrcpyServerSha256) {
        return false;
      }
    }
    await link.push(server, scrcpyServerRemotePath);
    return true;
  }

  Future<void> _run(Directory folder, MirrorTimings timings, Random rng) async {
    final exec = _exec = await _link.open(
      'exec:${scrcpyStartLine(_scid, options)}',
    );
    unawaited(_readLog(exec));
    final video = _video = await _openVideo(exec, timings);
    unawaited(_pump(video));
    try {
      await Future.any([
        _size.future,
        exec.done.then((_) => throw StateError('')),
      ]).timeout(
        timings.firstPicture,
        onTimeout: () => throw CommandFailedException(
          _failed('sent no picture in ${timings.firstPicture.inSeconds} s'),
        ),
      );
    } on StateError {
      throw CommandFailedException(_failed('stopped before a picture'));
    }
    if (!isRunning) {
      throw CommandFailedException(_failed('stopped before a picture'));
    }
    final socket = _socket = await MirrorSocket.bind(folder, random: rng);
    unawaited(_serve(socket, timings.decoder));
  }

  /// The video socket, opened once the server listens on it. adbd refuses
  /// a `localabstract:` that nothing listens on yet, so it is tried again
  /// until the server is up or has ended.
  Future<AdbStream> _openVideo(AdbStream exec, MirrorTimings timings) async {
    final deadline = DateTime.now().add(timings.serverStart);
    while (true) {
      try {
        return await _link.open('localabstract:${scrcpySocketName(_scid)}');
      } on AdbStreamRefusedException {
        if (exec.isDone) {
          throw CommandFailedException(_failed('did not start'));
        }
        if (DateTime.now().isAfter(deadline)) {
          throw CommandFailedException(
            _failed(
              'did not open its video socket in '
              '${timings.serverStart.inSeconds} s',
            ),
          );
        }
        await Future<void>.delayed(timings.retry);
      }
    }
  }

  String _failed(String what) {
    final said = _lastLines(serverLog);
    return '$deviceId: the mirror server $what'
        '${said.isEmpty ? '' : ' ($said)'}';
  }

  Future<void> _readLog(AdbStream exec) async {
    var line = '';
    try {
      while (true) {
        final chunk = await exec.readChunk();
        if (chunk == null) break;
        final text = utf8.decode(chunk, allowMalformed: true);
        _log.write(text);
        if (_log.length > _maxLog) {
          final kept = _log.toString().substring(_log.length - _maxLog ~/ 2);
          _log
            ..clear()
            ..write(kept);
        }
        if (_pid == null) {
          line += text;
          final at = line.indexOf(scrcpyPidMarker);
          final end = at < 0 ? -1 : line.indexOf('\n', at);
          if (end > at && at >= 0) {
            _pid = int.tryParse(
              line.substring(at + scrcpyPidMarker.length, end).trim(),
            );
            line = '';
          } else if (line.length > 256) {
            line = line.substring(line.length - 64);
          }
        }
      }
    } on Object {
      // The stream ended with the connection; the video side says why.
    }
    if (isRunning && _size.isCompleted) {
      unawaited(
        stop(
          exec.error is AdbConnectionClosedException
              ? MirrorEnd.connectionLost
              : MirrorEnd.tvClosed,
        ),
      );
    }
  }

  Future<void> _pump(AdbStream video) async {
    var reason = MirrorEnd.tvClosed;
    final reader = ScrcpyFrameReader();
    try {
      reading:
      while (true) {
        final chunk = await video.readChunk();
        if (chunk == null) {
          if (video.error is AdbConnectionClosedException) {
            reason = MirrorEnd.connectionLost;
          }
          break;
        }
        for (final packet in reader.add(chunk)) {
          scanner.add(packet.payload);
          final framed = encodeMirrorPacket(
            packet.config ? withPictureSize(packet, scanner) : packet,
          );
          final client = _client;
          if (client == null) {
            // A decoder starts from SPS and PPS, so what came before the
            // last ones is of no use to it.
            if (packet.config) _pending.clear();
            _pending.add(framed);
            if (_pending.length > _maxPending) {
              reason = MirrorEnd.noDecoder;
              break reading;
            }
            continue;
          }
          try {
            client.socket.add(framed);
            _unflushed += framed.length;
            if (_unflushed >= _flushEvery) {
              _unflushed = 0;
              await client.socket.flush();
            }
          } on Object {
            reason = MirrorEnd.decoderClosed;
            break reading;
          }
        }
      }
    } on MirrorPacketException {
      reason = MirrorEnd.badStream;
    } on Object {
      reason = MirrorEnd.connectionLost;
    }
    if (isRunning) unawaited(stop(reason));
  }

  void _sized(int width, int height) {
    if (!_size.isCompleted) _size.complete();
  }

  Future<void> _serve(MirrorSocket socket, Duration wait) async {
    final MirrorClient? client;
    try {
      client = await socket.accept(timeout: wait);
    } on Object {
      if (isRunning) unawaited(stop(MirrorEnd.noDecoder));
      return;
    }
    if (client == null) {
      if (isRunning) unawaited(stop(MirrorEnd.noDecoder));
      return;
    }
    if (!isRunning) {
      client.socket.destroy();
      return;
    }
    client.socket.done.then<void>((_) {}, onError: (Object _) {});
    // Nothing else writes until _client is set, and it is set in the same
    // turn, so the kept pictures go out before any live one.
    final kept = _pending.takeBytes();
    try {
      client.socket.add(kept);
    } on Object {
      unawaited(stop(MirrorEnd.decoderClosed));
      return;
    }
    _client = client;
    _unflushed = kept.length;
    unawaited(
      client.gone.then((_) {
        if (isRunning) unawaited(stop(MirrorEnd.decoderClosed));
      }),
    );
  }

  /// Ends the session: the decoder socket and its file, the video stream,
  /// and the server on the TV. Safe to call more than once.
  Future<void> stop(String reason, {bool quiet = false}) =>
      _ending ??= _end(reason, quiet);

  Future<void> _end(String reason, bool quiet) async {
    endReason = reason;
    endedAt = DateTime.now();
    _client?.socket.destroy();
    await _socket?.close();
    // Closing the video socket makes the server's next write fail, and it
    // exits. The guarded kill covers a server stuck before its first write.
    _video?.close();
    final pid = _pid;
    final exec = _exec;
    if (pid != null && exec != null && !exec.isDone) {
      try {
        await _link.shell(
          scrcpyStopLine(pid, _scid),
          timeout: const Duration(seconds: 3),
        );
      } on Object {
        // The connection is gone, and the server with it.
      }
    }
    exec?.close();
    if (!_size.isCompleted) {
      _size.future.ignore();
      _size.completeError(StateError('the session ended'));
    }
    if (!quiet) _onEnded?.call(this, reason);
  }

  double get seconds =>
      (endedAt ?? DateTime.now()).difference(startedAt).inMilliseconds / 1000;

  Map<String, Object?> toJson() => {
    'session': session,
    'id': deviceId,
    'running': isRunning,
    'codec': 'h264',
    'width': ?scanner.width,
    'height': ?scanner.height,
    ...options.toJson(),
    'decoderConnected': decoderConnected,
    'frames': scanner.frames,
    'keyFrames': scanner.keyFrames,
    'bytes': scanner.bytes,
    'seconds': double.parse(seconds.toStringAsFixed(2)),
    'fps': seconds <= 0
        ? 0
        : double.parse((scanner.frames / seconds).toStringAsFixed(1)),
    'reason': ?endReason,
  };
}

/// [config] with the picture size its SPS gives in place of the PTS, which
/// a config packet does not have: the width in the high 32 bits and the
/// height in the low ones. The decoder sizes its texture from it before the
/// key frame that follows.
MirrorPacket withPictureSize(MirrorPacket config, H264Scanner scanner) =>
    MirrorPacket(
      config.payload,
      config: true,
      ptsUs: ((scanner.width ?? 0) << 32) | (scanner.height ?? 0),
    );

String _lastLines(String text) {
  final lines = text
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty && !l.startsWith(scrcpyPidMarker))
      .toList();
  final tail = lines.skip(max(0, lines.length - 2)).join(' ');
  return tail.length > 300 ? tail.substring(tail.length - 300) : tail;
}
