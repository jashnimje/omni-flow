import 'dart:io';

import '../api/api_error.dart';
import '../api/command_args.dart';
import '../api/engine_core.dart';
import '../storage/database.dart' show DriftDeviceStore;
import '../transports/udp_transport.dart' show TransportTimeoutException;
import 'media_backend.dart';

/// The longest a file is served for one cast, whatever the caller asks.
const castMaxTtl = Duration(hours: 4);

/// The `media.*` and `cast.*` commands: what is playing on a TV, speaker or
/// media player, its transport controls and volume, browsing a media
/// server, and casting a link or a file from this phone. Each device's
/// driver picks the [MediaBackend] that speaks to it.
class MediaCommands {
  MediaCommands(this._core, this._backends, {this.host});

  final EngineCore _core;
  final List<MediaBackend> _backends;

  /// Serves files from this machine to the device that plays them. Null
  /// where the engine cannot (a test, a hub without a LAN address).
  final MediaHost? host;

  /// The file served to each device, revoked when the cast stops or the
  /// next one starts.
  final _hosted = <String, HostedMedia>{};

  Map<String, CommandHandler> get commands => {
    'media.state': state,
    'media.control': control,
    'media.volume': volume,
    'media.browse': browse,
    'media.play': play,
    'media.players': players,
    'cast.targets': targets,
    'cast.play': cast,
    'cast.stop': stop,
  };

  /// The backend for a device, or null when none serves its driver.
  MediaBackend? backendFor(MediaTarget target) =>
      _backends.where((b) => b.serves(target.manifest)).firstOrNull;

  Future<(MediaTarget, MediaBackend)> _target(Map<String, Object?> args) async {
    final device = await _core.device(stringArg(args, 'id'));
    final manifest =
        _core.registry[device.driverId] ??
        (throw ApiError('not_found', 'no driver ${device.driverId}'));
    final target = MediaTarget(device, manifest, _core.secrets);
    final backend =
        backendFor(target) ??
        (throw ApiError(
          'invalid',
          '${target.name} does not play media OmniFlow can control',
        ));
    return (target, backend);
  }

  Future<T> _run<T>(MediaTarget target, Future<T> Function() work) async {
    try {
      return await work();
    } on MediaUnsupportedException catch (e) {
      throw ApiError('invalid', e.message);
    } on MediaFailedException catch (e) {
      throw ApiError('unavailable', e.message);
    } on TransportTimeoutException {
      throw ApiError('timeout', '${target.name} did not answer');
    } on SocketException catch (e) {
      throw ApiError(
        'timeout',
        '${target.name} could not be reached (${e.osError?.message ?? e.message})',
      );
    }
  }

  List<String> _features(MediaBackend b, MediaTarget t) => [
    for (final f in MediaFeature.values)
      if (b.features(t).contains(f)) f.name,
  ];

  /// `{id}`: `{id, backend, features, nowPlaying}`.
  Future<Map<String, Object?>> state(Map<String, Object?> args) async {
    final (target, backend) = await _target(args);
    final features = backend.features(target);
    final playing = features.contains(MediaFeature.nowPlaying)
        ? await _run(
            target,
            () => backend.nowPlaying(
              target,
              player: optStringArg(args, 'player'),
            ),
          )
        : NowPlaying.idle;
    return {
      'id': target.id,
      'backend': backend.name,
      'features': _features(backend, target),
      'nowPlaying': playing.toJson(),
    };
  }

  /// `{id, action, positionMs?}`: play, pause, toggle, stop, next,
  /// previous, or seek to `positionMs`.
  Future<Map<String, Object?>> control(Map<String, Object?> args) async {
    final (target, backend) = await _target(args);
    final action =
        MediaAction.parse(args['action']) ??
        (throw ApiError(
          'invalid',
          'action must be one of ${MediaAction.values.map((a) => a.name).join(', ')}',
        ));
    final position = optIntArg(args, 'positionMs');
    if (action == MediaAction.seek) {
      if (position == null || position < 0) {
        throw ApiError('invalid', 'seek needs positionMs, 0 or more');
      }
      if (!backend.features(target).contains(MediaFeature.seek)) {
        throw ApiError('invalid', '${target.name} cannot seek');
      }
    }
    await _run(
      target,
      () => backend.control(
        target,
        action,
        positionMs: position,
        player: optStringArg(args, 'player'),
      ),
    );
    if (action == MediaAction.stop) await _revoke(target.id);
    return {'id': target.id, 'action': action.name};
  }

  /// `{id, level?, muted?}`: level 0 to 100.
  Future<Map<String, Object?>> volume(Map<String, Object?> args) async {
    final (target, backend) = await _target(args);
    final level = optIntArg(args, 'level');
    final muted = args['muted'];
    if (level == null && muted == null) {
      throw ApiError('invalid', 'give a level, 0 to 100, or muted');
    }
    if (level != null && (level < 0 || level > 100)) {
      throw ApiError('invalid', 'level is 0 to 100');
    }
    if (muted != null && muted is! bool) {
      throw ApiError('invalid', 'muted is true or false');
    }
    await _run(
      target,
      () => backend.volume(
        target,
        level: level,
        muted: muted as bool?,
        player: optStringArg(args, 'player'),
      ),
    );
    return {'id': target.id, 'level': ?level, 'muted': ?muted};
  }

  /// `{id, parent?, query?}`: `{id, parent, items}`.
  Future<Map<String, Object?>> browse(Map<String, Object?> args) async {
    final (target, backend) = await _target(args);
    final parent = optStringArg(args, 'parent');
    final query = optStringArg(args, 'query');
    if (query != null && (query.isEmpty || query.length > 200)) {
      throw ApiError('invalid', 'a search is 1 to 200 characters');
    }
    final items = await _run(
      target,
      () => backend.browse(target, parent: parent, query: query),
    );
    return {
      'id': target.id,
      'parent': ?parent,
      'items': [for (final i in items) i.toJson()],
    };
  }

  /// `{id, item, player?}`: starts an item [browse] listed.
  Future<Map<String, Object?>> play(Map<String, Object?> args) async {
    final (target, backend) = await _target(args);
    final item = stringArg(args, 'item');
    final player = optStringArg(args, 'player');
    await _run(target, () => backend.playItem(target, item, player: player));
    return {'id': target.id, 'item': item, 'player': ?player};
  }

  /// `{id}`: `{id, players}`, the players a media server can start
  /// things on.
  Future<Map<String, Object?>> players(Map<String, Object?> args) async {
    final (target, backend) = await _target(args);
    final players = await _run(target, () => backend.players(target));
    return {
      'id': target.id,
      'players': [for (final p in players) p.toJson()],
    };
  }

  /// `{}`: `{targets: [{id, name, backend, photo, video, audio}]}`, every
  /// device a link or a file can be cast to.
  Future<Map<String, Object?>> targets(Map<String, Object?> args) async {
    final out = <Map<String, Object?>>[];
    for (final device in await DriftDeviceStore(_core.db).all()) {
      final manifest = _core.registry[device.driverId];
      if (manifest == null) continue;
      final target = MediaTarget(device, manifest, _core.secrets);
      final backend = backendFor(target);
      if (backend == null ||
          !backend.features(target).contains(MediaFeature.playUrl)) {
        continue;
      }
      out.add({
        'id': device.id,
        'name': target.name,
        'backend': backend.name,
        'room': ?device.room,
      });
    }
    return {'targets': out};
  }

  /// `{id, url?, path?, mime, title?}`: plays a link, or a file on this
  /// phone or computer at `path`, served to that device alone until the
  /// cast stops or `ttlMinutes` (default 120, at most 240) pass.
  Future<Map<String, Object?>> cast(Map<String, Object?> args) async {
    final (target, backend) = await _target(args);
    if (!backend.features(target).contains(MediaFeature.playUrl)) {
      throw ApiError('invalid', '${target.name} cannot play a link');
    }
    final mime = stringArg(args, 'mime');
    if (!RegExp(r'^[a-z]+/[A-Za-z0-9.+-]{1,64}$').hasMatch(mime)) {
      throw ApiError('invalid', 'mime is a media type, like video/mp4');
    }
    final url = optStringArg(args, 'url');
    final path = optStringArg(args, 'path');
    if ((url == null) == (path == null)) {
      throw ApiError('invalid', 'give a url or a path, not both');
    }
    final title = optStringArg(args, 'title');
    final Uri link;
    HostedMedia? hosted;
    if (url != null) {
      final parsed = Uri.tryParse(url);
      if (parsed == null ||
          !(parsed.scheme == 'http' || parsed.scheme == 'https') ||
          parsed.host.isEmpty) {
        throw ApiError('invalid', 'url must be an http or https link');
      }
      link = parsed;
    } else {
      final server =
          host ??
          (throw ApiError(
            'unavailable',
            'this engine cannot serve files to a TV',
          ));
      final file = File(path!);
      if (!await file.exists()) {
        throw ApiError('not_found', 'no file at $path');
      }
      final ttlMinutes = optIntArg(args, 'ttlMinutes') ?? 120;
      if (ttlMinutes < 1) throw ApiError('invalid', 'ttlMinutes is 1 or more');
      final ttl = Duration(minutes: ttlMinutes);
      final client = await _clientAddress(target);
      await _revoke(target.id);
      hosted = await server.serve(
        file: file,
        mime: mime,
        client: client,
        ttl: ttl > castMaxTtl ? castMaxTtl : ttl,
      );
      _hosted[target.id] = hosted;
      link = hosted.url;
    }
    try {
      await _run(
        target,
        () => backend.playUrl(
          target,
          CastMedia(url: link, mime: mime, title: title),
        ),
      );
    } catch (_) {
      if (hosted != null) await _revoke(target.id);
      rethrow;
    }
    return {
      'id': target.id,
      'serving': hosted != null,
      if (hosted != null) 'expires': hosted.expires.toUtc().toIso8601String(),
    };
  }

  /// `{id}`: stops what plays and stops serving its file.
  Future<Map<String, Object?>> stop(Map<String, Object?> args) async {
    final (target, backend) = await _target(args);
    try {
      await _run(target, () => backend.control(target, MediaAction.stop));
    } finally {
      await _revoke(target.id);
    }
    return {'id': target.id, 'stopped': true};
  }

  Future<void> _revoke(String deviceId) async {
    final hosted = _hosted.remove(deviceId);
    if (hosted != null) await host?.revoke(hosted.id);
  }

  /// The device's address. A name is looked up once, and only an address
  /// on a private network is served to.
  static Future<InternetAddress> _clientAddress(MediaTarget target) async {
    final parsed = InternetAddress.tryParse(target.host);
    final address =
        parsed ??
        (await InternetAddress.lookup(target.host)
                .timeout(const Duration(seconds: 3)))
            .firstOrNull;
    if (address == null || !isPrivateAddress(address)) {
      throw ApiError(
        'invalid',
        '${target.name} is not on the home network, so no file is served '
            'to it',
      );
    }
    return address;
  }

  Future<void> close() async {
    for (final id in [..._hosted.keys]) {
      await _revoke(id);
    }
    for (final b in _backends) {
      await b.close();
    }
    await host?.close();
  }
}

/// 10/8, 172.16/12, 192.168/16, 169.254/16, IPv6 fc00::/7 and fe80::/10.
/// Loopback counts too, for tests.
bool isPrivateAddress(InternetAddress a) {
  if (a.isLoopback) return true;
  final b = a.rawAddress;
  if (a.type == InternetAddressType.IPv4) {
    return b[0] == 10 ||
        (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
        (b[0] == 192 && b[1] == 168) ||
        (b[0] == 169 && b[1] == 254);
  }
  if (a.type == InternetAddressType.IPv6) {
    return (b[0] & 0xfe) == 0xfc || (b[0] == 0xfe && (b[1] & 0xc0) == 0x80);
  }
  return false;
}
