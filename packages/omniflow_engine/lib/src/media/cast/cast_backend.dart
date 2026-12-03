import 'dart:async';

import '../../devices/channels.dart';
import '../../devices/tv/tv_socket.dart' show normalizeFingerprint;
import '../../manifest/driver_manifest.dart';
import '../../storage/secret_store.dart';
import '../../template/template_renderer.dart';
import '../lan_media_server.dart' show redactHostedLinks;
import '../media_backend.dart';
import '../media_channel.dart';
import 'cast_connection.dart';
import 'cast_message.dart';

/// The device secret the Cast certificate is pinned under.
const castCertSecret = 'certSha256';

/// Opens the connection to one Cast device, so a test can point it at a
/// fake receiver.
typedef CastOpener = Future<CastConnection> Function(
  MediaTarget target, {
  String? pinnedSha256,
});

/// Chromecasts, Google TVs and Cast speakers over Cast v2: what plays,
/// play, pause, stop and seek of the media session, volume, and playing a
/// link in the Default Media Receiver. One connection per device is kept
/// while it is used and dropped after [idle] without a command.
class CastBackend implements MediaBackend {
  CastBackend({
    CastOpener? open,
    this.idle = const Duration(minutes: 2),
    this.launchTimeout = const Duration(seconds: 20),
    this.loadTimeout = const Duration(seconds: 25),
  }) : _open = open ?? _openTls;

  final CastOpener _open;
  final Duration idle;
  final Duration launchTimeout;
  final Duration loadTimeout;
  final _connections = <String, CastConnection>{};
  final _idleTimers = <String, Timer>{};

  static Future<CastConnection> _openTls(
    MediaTarget target, {
    String? pinnedSha256,
  }) => CastConnection.open(
    deviceId: target.id,
    host: target.host,
    port: target.port ?? 8009,
    pinnedSha256: pinnedSha256,
  );

  @override
  String get name => 'cast';

  @override
  bool serves(DriverManifest manifest) =>
      manifest.transport.type == TransportType.cast;

  @override
  Set<MediaFeature> features(MediaTarget target) => const {
    MediaFeature.nowPlaying,
    MediaFeature.control,
    MediaFeature.seek,
    MediaFeature.volume,
    MediaFeature.playUrl,
  };

  /// The open connection to [target], opening it (and pinning its
  /// certificate on first use) when there is none.
  Future<CastConnection> connection(MediaTarget target) async {
    _idleTimers.remove(target.id)?.cancel();
    _idleTimers[target.id] = Timer(idle, () => _drop(target.id));
    final open = _connections[target.id];
    if (open != null && !open.isClosed) return open;
    final pinned = normalizeFingerprint(await target.secret(castCertSecret));
    final c = await _open(target, pinnedSha256: pinned);
    if (pinned == null) {
      await target.storeSecret(castCertSecret, c.presentedSha256);
    }
    _connections[target.id] = c;
    c.done.then((_) {
      if (_connections[target.id] == c) _connections.remove(target.id);
    });
    return c;
  }

  void _drop(String id) {
    _idleTimers.remove(id)?.cancel();
    _connections.remove(id)?.close();
  }

  Future<_Receiver> _receiver(CastConnection c) async {
    final reply = await c.request(castReceiverNs, {'type': 'GET_STATUS'});
    return _Receiver.of(reply);
  }

  /// The media status of the app in front, when it plays media.
  Future<Map<String, Object?>?> _media(
    CastConnection c,
    _Receiver receiver,
  ) async {
    final app = receiver.app;
    if (app == null || !app.media) return null;
    final reply = await c.request(castMediaNs, {
      'type': 'GET_STATUS',
    }, destination: app.transportId);
    _failOnError(reply, 'reading what plays');
    final status = reply['status'];
    return status is List && status.isNotEmpty && status.first is Map
        ? Map<String, Object?>.from(status.first as Map)
        : null;
  }

  @override
  Future<NowPlaying> nowPlaying(MediaTarget target, {String? player}) async {
    final c = await connection(target);
    final receiver = await _receiver(c);
    final app = receiver.app;
    if (app == null || app.idle) {
      return NowPlaying(
        state: 'idle',
        volume: receiver.volume,
        muted: receiver.muted,
      );
    }
    final status = await _media(c, receiver);
    final media = status?['media'] is Map ? status!['media'] as Map : null;
    final meta = media?['metadata'] is Map ? media!['metadata'] as Map : null;
    final images = meta?['images'];
    final art = images is List && images.isNotEmpty && images.first is Map
        ? (images.first as Map)['url']
        : null;
    final artUri = art is String ? Uri.tryParse(art) : null;
    final contentId = media?['contentId'];
    return NowPlaying(
      state: switch (status?['playerState']) {
        'PLAYING' => 'playing',
        'PAUSED' => 'paused',
        'BUFFERING' || 'LOADING' => 'buffering',
        null => 'idle',
        _ => 'stopped',
      },
      title: _text(meta?['title']) ?? (status == null ? app.status : null),
      artist: _text(meta?['artist']) ?? _text(meta?['subtitle']),
      album: _text(meta?['albumName']),
      artUrl:
          artUri != null &&
              (artUri.scheme == 'http' || artUri.scheme == 'https')
          ? redactHostedLinks(art as String)
          : null,
      app: app.name,
      positionMs: _ms(status?['currentTime']),
      durationMs: _ms(media?['duration']),
      volume: receiver.volume,
      muted: receiver.muted,
      source: contentId is String ? redactHostedLinks(contentId) : null,
    );
  }

  @override
  Future<void> control(
    MediaTarget target,
    MediaAction action, {
    int? positionMs,
    String? player,
  }) async {
    if (action == MediaAction.next || action == MediaAction.previous) {
      throw MediaUnsupportedException(
        '${target.name} skips tracks only from the app that cast them',
      );
    }
    final c = await connection(target);
    final receiver = await _receiver(c);
    final app = receiver.app;
    final status = app == null || app.idle ? null : await _media(c, receiver);
    final session = status?['mediaSessionId'];
    if (app == null || session is! int) {
      if (action == MediaAction.stop) return;
      throw MediaFailedException('nothing is playing on ${target.name}');
    }
    final type = switch (action) {
      MediaAction.play => 'PLAY',
      MediaAction.pause => 'PAUSE',
      MediaAction.stop => 'STOP',
      MediaAction.seek => 'SEEK',
      MediaAction.toggle =>
        status?['playerState'] == 'PLAYING' ? 'PAUSE' : 'PLAY',
      MediaAction.next || MediaAction.previous => throw StateError('unreached'),
    };
    final reply = await c.request(castMediaNs, {
      'type': type,
      'mediaSessionId': session,
      if (type == 'SEEK') 'currentTime': (positionMs ?? 0) / 1000,
    }, destination: app.transportId);
    _failOnError(reply, type.toLowerCase());
  }

  @override
  Future<void> volume(
    MediaTarget target, {
    int? level,
    bool? muted,
    String? player,
  }) async {
    final c = await connection(target);
    if (level != null) {
      _failOnError(
        await c.request(castReceiverNs, {
          'type': 'SET_VOLUME',
          'volume': {'level': level.clamp(0, 100) / 100},
        }),
        'volume',
      );
    }
    if (muted != null) {
      _failOnError(
        await c.request(castReceiverNs, {
          'type': 'SET_VOLUME',
          'volume': {'muted': muted},
        }),
        'mute',
      );
    }
  }

  @override
  Future<void> playUrl(MediaTarget target, CastMedia media) async {
    final c = await connection(target);
    var receiver = await _receiver(c);
    var app = receiver.app;
    if (app?.id != castDefaultMediaReceiver) {
      final launched = await c.request(castReceiverNs, {
        'type': 'LAUNCH',
        'appId': castDefaultMediaReceiver,
      }, timeout: launchTimeout);
      _failOnError(launched, 'starting the media player');
      receiver = _Receiver.of(launched);
      app = receiver.app;
      if (app?.id != castDefaultMediaReceiver) {
        throw MediaFailedException(
          '${target.name} did not start its media player',
        );
      }
    }
    final title = media.title;
    final reply = await c.request(
      castMediaNs,
      {
        'type': 'LOAD',
        'autoplay': true,
        'currentTime': 0,
        'media': {
          'contentId': media.url.toString(),
          'contentType': media.mime,
          'streamType': 'BUFFERED',
          'metadata': {
            'metadataType': media.isPhoto ? 4 : 0,
            'title': ?title,
            if (media.artUrl != null)
              'images': [
                {'url': media.artUrl},
              ],
          },
        },
      },
      destination: app!.transportId,
      timeout: loadTimeout,
    );
    _failOnError(reply, 'loading the link');
  }

  @override
  Future<List<MediaItem>> browse(
    MediaTarget target, {
    String? parent,
    String? query,
  }) async => throw MediaUnsupportedException(
    '${target.name} plays what it is sent and holds no library',
  );

  @override
  Future<void> playItem(
    MediaTarget target,
    String item, {
    String? player,
  }) async => throw MediaUnsupportedException(
    '${target.name} plays what it is sent and holds no library',
  );

  @override
  Future<List<MediaPlayer>> players(MediaTarget target) async =>
      throw MediaUnsupportedException('${target.name} is a player itself');

  @override
  Future<void> close() async {
    for (final id in [..._connections.keys, ..._idleTimers.keys]) {
      _drop(id);
    }
  }

  static void _failOnError(Map<String, Object?> reply, String doing) {
    final type = reply['type'];
    if (type
        case 'LOAD_FAILED' ||
            'LOAD_CANCELLED' ||
            'INVALID_REQUEST' ||
            'INVALID_PLAYER_STATE' ||
            'LAUNCH_ERROR' ||
            'ERROR') {
      final reason = reply['reason'] ?? reply['detailedErrorCode'];
      throw MediaFailedException(
        'the Cast device refused $doing ($type'
        '${reason == null ? '' : ', $reason'})',
      );
    }
  }

  static String? _text(Object? v) => v is String && v.isNotEmpty ? v : null;

  static int? _ms(Object? seconds) =>
      seconds is num && seconds >= 0 ? (seconds * 1000).round() : null;
}

/// What RECEIVER_STATUS says: the app in front and the volume.
class _Receiver {
  const _Receiver({this.app, this.volume, this.muted});

  factory _Receiver.of(Map<String, Object?> reply) {
    final status = reply['status'] is Map ? reply['status'] as Map : const {};
    final volume = status['volume'] is Map ? status['volume'] as Map : const {};
    final apps = status['applications'];
    final first = apps is List && apps.isNotEmpty && apps.first is Map
        ? apps.first as Map
        : null;
    final level = volume['level'];
    return _Receiver(
      app: first == null ? null : _App.of(first),
      volume: level is num ? (level * 100).round().clamp(0, 100) : null,
      muted: volume['muted'] is bool ? volume['muted'] as bool : null,
    );
  }

  final _App? app;
  final int? volume;
  final bool? muted;
}

class _App {
  const _App({
    required this.id,
    required this.transportId,
    required this.media,
    required this.idle,
    this.name,
    this.status,
  });

  factory _App.of(Map app) {
    final namespaces = app['namespaces'];
    final id = '${app['appId'] ?? ''}';
    return _App(
      id: id,
      transportId: '${app['transportId'] ?? app['sessionId'] ?? ''}',
      name: app['displayName'] as String?,
      status: app['statusText'] as String?,
      media:
          namespaces is List &&
          namespaces.any((n) => n is Map && n['name'] == castMediaNs),
      idle: app['isIdleScreen'] == true || id == castBackdrop,
    );
  }

  final String id;
  final String transportId;
  final String? name;
  final String? status;
  final bool media;
  final bool idle;
}

/// The channel for `cast` drivers, so rules can drive a Cast device with
/// the same `{op, level?, value?}` commands as a DLNA renderer.
class CastChannel implements DriverChannel {
  CastChannel(
    this._backend,
    this._secrets, {
    this._renderer = const TemplateRenderer(),
  });

  final CastBackend _backend;
  final SecretStore _secrets;
  final TemplateRenderer _renderer;

  @override
  Future<ChannelReply> send(ChannelRequest request) => mediaChannelSend(
    _backend,
    MediaTarget(request.device, request.manifest, _secrets),
    _renderer.render(request.command, request.context),
  );
}
