import 'dart:io';

import '../devices/device.dart';
import '../manifest/driver_manifest.dart';
import '../storage/secret_store.dart';

/// One device a media command reaches: a TV, a speaker, a media renderer or
/// a media server, with its driver and its secrets.
class MediaTarget {
  MediaTarget(this.device, this.manifest, this._secrets);

  final Device device;
  final DriverManifest manifest;
  final SecretStore _secrets;

  String get id => device.id;

  /// The device's name, or its id when it has none: people know a TV by
  /// its name.
  String get name => device.name.isEmpty ? device.id : device.name;

  String get host => device.host;

  int? get port => device.port ?? manifest.transport.port;

  /// A plain (non-secret) device setting.
  Object? setting(String key) => device.settings[key];

  /// The device secret setting [key], never shown to templates.
  Future<String?> secret(String key) =>
      _secrets.read(deviceSecretKey(device.id, key));

  Future<void> storeSecret(String key, String value) =>
      _secrets.write(deviceSecretKey(device.id, key), value);

  SecretStore get secrets => _secrets;
}

/// What a media command asks a player to do.
enum MediaAction {
  play,
  pause,
  toggle,
  stop,
  next,
  previous,

  /// To `positionMs` from the start.
  seek;

  static MediaAction? parse(Object? name) =>
      values.where((a) => a.name == name).firstOrNull;
}

/// What a backend can do for one target, so the app shows only the
/// controls that work.
enum MediaFeature {
  nowPlaying,
  control,
  seek,
  volume,

  /// Play a link the phone hands it (a photo, a video, a stream).
  playUrl,

  /// List what a media server or speaker holds.
  browse,

  /// Start an item from [MediaFeature.browse] on a player.
  playItem,

  /// The players a media server can start things on.
  players,
}

/// What is playing on a TV or speaker, as far as its protocol says. Every
/// field but [state] may be missing.
class NowPlaying {
  const NowPlaying({
    required this.state,
    this.title,
    this.artist,
    this.album,
    this.artUrl,
    this.app,
    this.positionMs,
    this.durationMs,
    this.volume,
    this.muted,
    this.source,
    this.player,
  });

  static const idle = NowPlaying(state: 'idle');

  /// `playing`, `paused`, `stopped`, `buffering`, `idle` (nothing loaded)
  /// or `off`.
  final String state;
  final String? title;
  final String? artist;
  final String? album;

  /// Artwork the phone can load: an `http` or `https` URL, never one that
  /// carries a secret.
  final String? artUrl;

  /// The app in front on a TV.
  final String? app;
  final int? positionMs;
  final int? durationMs;

  /// 0 to 100.
  final int? volume;
  final bool? muted;

  /// What is loaded, as the player names it (a URL, a queue, a stream).
  final String? source;

  /// The player it is about, for a media server.
  final String? player;

  Map<String, Object?> toJson() => {
    'state': state,
    'title': ?title,
    'artist': ?artist,
    'album': ?album,
    'artUrl': ?artUrl,
    'app': ?app,
    'positionMs': ?positionMs,
    'durationMs': ?durationMs,
    'volume': ?volume,
    'muted': ?muted,
    'source': ?source,
    'player': ?player,
  };
}

/// One entry of what a media server or speaker holds.
class MediaItem {
  const MediaItem({
    required this.id,
    required this.title,
    required this.kind,
    this.subtitle,
    this.artUrl,
    this.playable = false,
    this.browsable = false,
    this.durationMs,
  });

  /// What [MediaBackend.browse] and [MediaBackend.playItem] take back.
  final String id;
  final String title;

  /// `folder`, `library`, `movie`, `show`, `season`, `episode`, `album`,
  /// `artist`, `track`, `playlist`, `favourite`, `radio`, `photo`,
  /// `video` or `item`.
  final String kind;
  final String? subtitle;
  final String? artUrl;
  final bool playable;
  final bool browsable;
  final int? durationMs;

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'kind': kind,
    'subtitle': ?subtitle,
    'artUrl': ?artUrl,
    'playable': playable,
    'browsable': browsable,
    'durationMs': ?durationMs,
  };
}

/// A player a media server can start things on (a Plex player, a Jellyfin
/// session, a Kodi instance).
class MediaPlayer {
  const MediaPlayer({
    required this.id,
    required this.name,
    this.product,
    this.state,
  });

  final String id;
  final String name;
  final String? product;
  final String? state;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'product': ?product,
    'state': ?state,
  };
}

/// What to play from a link: what it is and what to call it.
class CastMedia {
  const CastMedia({
    required this.url,
    required this.mime,
    this.title,
    this.artUrl,
  });

  final Uri url;

  /// `image/jpeg`, `video/mp4`, `audio/mpeg`, `application/x-mpegURL` ...
  final String mime;
  final String? title;
  final String? artUrl;

  bool get isPhoto => mime.startsWith('image/');
  bool get isAudio => mime.startsWith('audio/');
}

/// A backend cannot do what was asked. The command answers `invalid` with
/// the message.
class MediaUnsupportedException implements Exception {
  MediaUnsupportedException(this.message);

  final String message;

  @override
  String toString() => 'MediaUnsupportedException: $message';
}

/// The device answered with a failure. The command answers `unavailable`.
class MediaFailedException implements Exception {
  MediaFailedException(this.message);

  final String message;

  @override
  String toString() => 'MediaFailedException: $message';
}

/// One family of players: Cast, DLNA, Sonos, Plex, Jellyfin, Kodi, or a TV
/// family. A backend that cannot do something throws
/// [MediaUnsupportedException], and [features] says up front what it can.
abstract interface class MediaBackend {
  /// A short name for messages and tests: `cast`, `dlna`, `sonos` ...
  String get name;

  /// Whether this backend drives devices of [manifest].
  bool serves(DriverManifest manifest);

  Set<MediaFeature> features(MediaTarget target);

  /// What plays on the target, or on [player] (one of [players]) for a
  /// media server.
  Future<NowPlaying> nowPlaying(MediaTarget target, {String? player});

  /// [positionMs] is the seek target for [MediaAction.seek]. A media server
  /// acts on [player].
  Future<void> control(
    MediaTarget target,
    MediaAction action, {
    int? positionMs,
    String? player,
  });

  /// Sets the level 0 to 100, or mute, or both.
  Future<void> volume(
    MediaTarget target, {
    int? level,
    bool? muted,
    String? player,
  });

  /// Plays [media] now. A link to a file the phone holds is served by the
  /// engine's [MediaHost] and reachable only by this target.
  Future<void> playUrl(MediaTarget target, CastMedia media);

  /// The items under [parent] (the top when null), or those matching
  /// [query].
  Future<List<MediaItem>> browse(
    MediaTarget target, {
    String? parent,
    String? query,
  });

  /// Starts [item] on [player], or on the target itself when it plays.
  Future<void> playItem(MediaTarget target, String item, {String? player});

  Future<List<MediaPlayer>> players(MediaTarget target);

  /// Drops any connection kept open.
  Future<void> close();
}

/// A file the engine serves to one device while it plays.
class HostedMedia {
  const HostedMedia({
    required this.id,
    required this.url,
    required this.client,
    required this.expires,
  });

  final String id;

  /// The address to hand the device, with its token.
  final Uri url;

  /// The only address that may fetch it.
  final InternetAddress client;
  final DateTime expires;
}

/// Serves a file from this phone or computer to one device on the home
/// network while it is cast, and nothing else. See `LanMediaServer` for
/// the exposure it adds.
abstract interface class MediaHost {
  /// Serves [file] (or [bytes]) as [mime] to [client] only, until
  /// [revoke] or the time to live runs out.
  Future<HostedMedia> serve({
    File? file,
    List<int>? bytes,
    required String mime,
    required InternetAddress client,
    Duration? ttl,
  });

  Future<void> revoke(String id);

  /// Every file served to [client] stops being served.
  Future<void> revokeFor(InternetAddress client);

  Future<void> close();
}
