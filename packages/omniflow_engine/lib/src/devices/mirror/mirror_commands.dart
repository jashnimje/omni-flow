import 'dart:async';
import 'dart:io';
import 'dart:math';

import '../../api/android_names.dart';
import '../../api/api_error.dart';
import '../../api/command_args.dart';
import '../../api/engine_core.dart';
import '../../manifest/driver_manifest.dart';
import '../board.dart' show manifestFor;
import 'mirror_link.dart';
import 'mirror_session.dart';
import 'mirror_socket.dart';
import 'scrcpy_server.dart';

/// The link to the TV [id] names, or an [ApiError] when it is no ADB
/// device. [offerKey] lets the TV ask "Allow USB debugging?".
typedef MirrorLinkLookup = Future<MirrorLink> Function(
  String id, {
  required bool offerKey,
});

/// The server file to push, from the path a caller offered or the copy
/// kept in [folder].
typedef MirrorServerLookup = Future<File> Function(
  Directory folder,
  String? offered,
);

/// How many TVs may be mirrored at once. Each session is a decoder on the
/// phone and a video encoder on the TV.
const maxMirrorSessions = 4;

/// The event a session sends when it ends by itself or is stopped.
const mirrorEndedEvent = 'tv.mirror.ended';

/// `tv.mirror.*`: a live mirror of a TV or phone screen over ADB, at video
/// frame rates, through the scrcpy server.
///
/// `tv.mirror.start` answers with the session and the private socket the
/// decoder reads the H.264 stream from, plus the token it sends first. The
/// video never goes through the command channel. A session ends on
/// `tv.mirror.stop`, when its decoder disconnects or never connects, when
/// the TV ends the stream or the ADB connection drops, and when the engine
/// shuts down. Each end stops the server on the TV and removes the socket.
class MirrorCommands {
  MirrorCommands({
    required this._link,
    required this._home,
    MirrorServerLookup? server,
    this._emit,
    this._timings = const MirrorTimings(),
    Random? random,
  }) : _server =
           server ??
           ((folder, offered) => scrcpyServerIn(folder, offered: offered)),
       _random = random ?? Random.secure();

  /// The commands over the engine's devices and ADB channel. [home] is the
  /// engine's home folder: the sockets and the kept server file go in its
  /// `mirror` folder.
  factory MirrorCommands.forEngine(
    EngineCore core, {
    required Directory home,
  }) => MirrorCommands(
    home: home,
    emit: core.emit,
    link: (id, {required offerKey}) async {
      final device = await core.device(id);
      final manifest = manifestFor(core.registry, device);
      if (manifest == null || manifest.transport.type != TransportType.adb) {
        throw ApiError(
          'invalid',
          '${device.id} is not an Android TV or phone over ADB',
        );
      }
      return AdbMirrorLink(core.adb, device, manifest, offerKey: offerKey);
    },
  );

  final MirrorLinkLookup _link;
  final Directory _home;
  final MirrorServerLookup _server;
  final void Function(Map<String, Object?> event)? _emit;
  final MirrorTimings _timings;
  final Random _random;
  final _sessions = <String, MirrorSession>{};

  /// Ended sessions, so a stop or status after the end still reports.
  final _ended = <String, MirrorSession>{};
  final _starting = <String>{};
  var _closed = false;

  Map<String, CommandHandler> get commands => withAndroidNames({
    'tv.mirror.start': start,
    'tv.mirror.stop': stop,
    'tv.mirror.status': status,
  });

  /// `tv.mirror.start {id, maxSize?, maxFps?, bitRate?, server?,
  /// allowPairing?}`.
  Future<Map<String, Object?>> start(Map<String, Object?> args) async {
    final id = stringArg(args, 'id');
    final options = MirrorOptions.parse(args);
    final offered = optStringArg(args, 'server');
    if (_closed) throw ApiError('unavailable', 'the engine is shutting down');
    if (_starting.contains(id) ||
        _sessions.values.any((s) => s.deviceId == id)) {
      throw ApiError(
        'conflict',
        '$id is already being mirrored. Stop that mirror first',
      );
    }
    if (_sessions.length + _starting.length >= maxMirrorSessions) {
      throw ApiError(
        'conflict',
        '$maxMirrorSessions screens are mirrored already. Stop one first',
      );
    }
    _starting.add(id);
    try {
      final link = await _link(id, offerKey: args['allowPairing'] != false);
      final folder = await mirrorFolder(_home);
      final server = await _server(folder, offered);
      final session = await MirrorSession.start(
        session: _newId(),
        deviceId: id,
        link: link,
        server: server,
        folder: folder,
        options: options,
        timings: _timings,
        random: _random,
        onEnded: _onEnded,
      );
      if (_closed) {
        await session.stop(MirrorEnd.shutdown);
        throw ApiError('unavailable', 'the engine is shutting down');
      }
      if (session.isRunning) _sessions[session.session] = session;
      return {
        ...session.toJson(),
        'socket': session.socketPath,
        'token': session.token,
        'pushedServer': session.pushedServer,
      };
    } on MirrorSocketException catch (e) {
      throw ApiError('unavailable', e.message);
    } finally {
      _starting.remove(id);
    }
  }

  /// `tv.mirror.stop {session}`: what the session moved, and why it ended.
  Future<Map<String, Object?>> stop(Map<String, Object?> args) async {
    final session = _find(stringArg(args, 'session'));
    await session.stop(MirrorEnd.stopped);
    return session.toJson();
  }

  /// `tv.mirror.status {session}`: pictures and bytes so far.
  Future<Map<String, Object?>> status(Map<String, Object?> args) async =>
      _find(stringArg(args, 'session')).toJson();

  MirrorSession _find(String id) {
    final session = _sessions[id] ?? _ended[id];
    if (session == null) {
      throw ApiError('not_found', 'there is no mirror session $id');
    }
    return session;
  }

  void _onEnded(MirrorSession session, String reason) {
    _sessions.remove(session.session);
    _ended[session.session] = session;
    while (_ended.length > 8) {
      _ended.remove(_ended.keys.first);
    }
    _emit?.call({
      'event': mirrorEndedEvent,
      'session': session.session,
      'deviceId': session.deviceId,
      'reason': reason,
      'frames': session.scanner.frames,
    });
  }

  String _newId() =>
      'mirror-${[for (var i = 0; i < 6; i++) _random.nextInt(256).toRadixString(16).padLeft(2, '0')].join()}';

  /// Ends every session, for the engine shutting down.
  Future<void> close() async {
    _closed = true;
    await Future.wait([
      for (final s in [..._sessions.values]) s.stop(MirrorEnd.shutdown),
    ]);
  }
}
