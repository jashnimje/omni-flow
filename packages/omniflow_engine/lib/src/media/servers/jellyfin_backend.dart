import '../../api/api_error.dart';
import '../../manifest/driver_manifest.dart';
import '../../version.dart';
import '../media_backend.dart';
import 'server_http.dart';

const jellyfinDriverId = 'jellyfin_server';

/// The device secret a Jellyfin server's API key is kept in.
const jellyfinKeySecret = 'apiKey';
const jellyfinPort = 8096;

/// Jellyfin ticks are 100 nanoseconds, so 10,000 to a millisecond.
const _ticksPerMs = 10000;

final _id = RegExp(r'^[A-Za-z0-9-]{1,64}$');

/// Jellyfin: browse and search a user's libraries, and start, pause, seek
/// and set the volume of a Jellyfin session that takes remote control.
///
/// Calls go to the server on 8096 with the device's `apiKey` secret in the
/// `Authorization: MediaBrowser ... Token="<key>"` header, the shapes of the
/// Jellyfin REST API (api.jellyfin.org: `/Sessions`, `/Sessions/{id}/
/// Playing`, `/Sessions/{id}/Command`, `/Users/{id}/Views`, `/Items`).
///
/// Jellyfin serves item images without a key, so `artUrl` is the image
/// link with no key in it.
class JellyfinBackend implements MediaBackend {
  JellyfinBackend({this.timeout = const Duration(seconds: 6)});

  final Duration timeout;

  /// The user each server browses as, found once when not set.
  final _users = <String, String>{};

  @override
  String get name => 'jellyfin';

  @override
  bool serves(DriverManifest manifest) =>
      manifest.id == jellyfinDriverId ||
      manifest.transport.options['mediaServer'] == 'jellyfin';

  @override
  Set<MediaFeature> features(MediaTarget target) => const {
    MediaFeature.nowPlaying,
    MediaFeature.control,
    MediaFeature.seek,
    MediaFeature.volume,
    MediaFeature.browse,
    MediaFeature.playItem,
    MediaFeature.players,
  };

  @override
  Future<NowPlaying> nowPlaying(MediaTarget target, {String? player}) async {
    if (player != null) _check(player, 'session');
    final sessions = await _controllable(target);
    final session = player == null
        ? sessions.where((s) => s['NowPlayingItem'] is Map).firstOrNull
        : sessions.where((s) => s['Id'] == player).firstOrNull;
    final item = asMap(session?['NowPlayingItem']);
    if (session == null || item.isEmpty) {
      return NowPlaying(state: 'idle', player: player);
    }
    final play = asMap(session['PlayState']);
    final artists = item['Artists'];
    final ticks = whole(play['PositionTicks']);
    final runTicks = whole(item['RunTimeTicks']);
    final level = whole(play['VolumeLevel']);
    return NowPlaying(
      state: play['IsPaused'] == true ? 'paused' : 'playing',
      title: textOf(item['Name']),
      artist: artists is List && artists.isNotEmpty
          ? artists.join(', ')
          : textOf(item['SeriesName']),
      album: textOf(item['Album']) ?? textOf(item['SeasonName']),
      artUrl: _art(target, item),
      app: textOf(session['Client']),
      positionMs: ticks == null ? null : ticks ~/ _ticksPerMs,
      durationMs: runTicks == null ? null : runTicks ~/ _ticksPerMs,
      volume: level?.clamp(0, 100),
      muted: play['IsMuted'] is bool ? play['IsMuted'] as bool : null,
      player: textOf(session['Id']),
    );
  }

  @override
  Future<void> control(
    MediaTarget target,
    MediaAction action, {
    int? positionMs,
    String? player,
  }) async {
    final id = await _choose(target, player);
    final command = switch (action) {
      MediaAction.play => 'Unpause',
      MediaAction.pause => 'Pause',
      MediaAction.toggle => 'PlayPause',
      MediaAction.stop => 'Stop',
      MediaAction.next => 'NextTrack',
      MediaAction.previous => 'PreviousTrack',
      MediaAction.seek => 'Seek',
    };
    await _call(
      target,
      'POST',
      '/Sessions/$id/Playing/$command',
      query: action == MediaAction.seek
          ? {'seekPositionTicks': '${(positionMs ?? 0) * _ticksPerMs}'}
          : null,
    );
  }

  @override
  Future<void> volume(
    MediaTarget target, {
    int? level,
    bool? muted,
    String? player,
  }) async {
    final id = await _choose(target, player);
    if (level != null) {
      await _call(
        target,
        'POST',
        '/Sessions/$id/Command',
        body: {
          'Name': 'SetVolume',
          'Arguments': {'Volume': '$level'},
        },
      );
    }
    if (muted != null) {
      await _call(
        target,
        'POST',
        '/Sessions/$id/Command',
        body: {'Name': muted ? 'Mute' : 'Unmute'},
      );
    }
  }

  @override
  Future<void> playUrl(MediaTarget target, CastMedia media) =>
      throw MediaUnsupportedException(
        'a Jellyfin server plays what its libraries hold, not a link',
      );

  @override
  Future<List<MediaItem>> browse(
    MediaTarget target, {
    String? parent,
    String? query,
  }) async {
    final user = await _user(target);
    final Map<String, Object?> reply;
    if (query != null) {
      reply = await _call(
        target,
        'GET',
        '/Items',
        query: {
          'searchTerm': query,
          'Recursive': 'true',
          'userId': user,
          'Limit': '50',
          'IncludeItemTypes':
              'Movie,Series,Episode,MusicAlbum,MusicArtist,Audio,MusicVideo',
        },
      );
    } else if (parent == null) {
      reply = await _call(target, 'GET', '/Users/$user/Views');
    } else {
      _check(parent, 'folder');
      reply = await _call(
        target,
        'GET',
        '/Items',
        query: {
          'ParentId': parent,
          'userId': user,
          'SortBy': 'SortName',
          'Limit': '500',
        },
      );
    }
    return [for (final i in asMaps(reply['Items'])) ?_item(target, i)];
  }

  @override
  Future<void> playItem(
    MediaTarget target,
    String item, {
    String? player,
  }) async {
    _check(item, 'item');
    final id = await _choose(target, player);
    await _call(
      target,
      'POST',
      '/Sessions/$id/Playing',
      query: {'playCommand': 'PlayNow', 'itemIds': item},
    );
  }

  @override
  Future<List<MediaPlayer>> players(MediaTarget target) async => [
    for (final s in await _controllable(target))
      if (textOf(s['Id']) case final id?)
        MediaPlayer(
          id: id,
          name: textOf(s['DeviceName']) ?? textOf(s['Client']) ?? id,
          product: textOf(s['Client']),
          state: s['NowPlayingItem'] is! Map
              ? 'idle'
              : asMap(s['PlayState'])['IsPaused'] == true
              ? 'paused'
              : 'playing',
        ),
  ];

  @override
  Future<void> close() async {}

  /// The sessions a remote can drive, leaving out OmniFlow's own.
  Future<List<Map<String, Object?>>> _controllable(MediaTarget target) async {
    final clientId = await mediaClientId(target.secrets);
    final reply = await _call(target, 'GET', '/Sessions', list: true);
    return [
      for (final s in asMaps(reply['list']))
        if (s['SupportsRemoteControl'] == true &&
            s['DeviceId'] != clientId &&
            s['Id'] is String &&
            _id.hasMatch(s['Id'] as String))
          s,
    ];
  }

  Future<String> _choose(MediaTarget target, String? player) async {
    if (player != null) return _check(player, 'session');
    final all = await players(target);
    if (all.length == 1) return all.single.id;
    final playing = all.where((p) => p.state != 'idle').toList();
    if (playing.length == 1) return playing.single.id;
    throw ApiError(
      'invalid',
      all.isEmpty
          ? 'no Jellyfin player is open. Open Jellyfin on a TV or phone'
          : 'choose a player: ${all.map((p) => p.name).join(', ')}',
    );
  }

  /// The `userId` setting, or the first user the key can list.
  Future<String> _user(MediaTarget target) async {
    final set = textOf(target.setting('userId'));
    if (set != null) return _check(set, 'user');
    final key = '${target.id}@${target.host}:${target.port}';
    final known = _users[key];
    if (known != null) return known;
    final reply = await _call(target, 'GET', '/Users', list: true);
    final first = asMaps(reply['list'])
        .map((u) => textOf(u['Id']))
        .whereType<String>()
        .where(_id.hasMatch)
        .firstOrNull;
    if (first == null) {
      throw ApiError(
        'needs_user',
        '${target.name} lists no users for this key. Set the userId setting',
      );
    }
    return _users[key] = first;
  }

  static String _check(String id, String what) {
    if (!_id.hasMatch(id)) {
      throw MediaUnsupportedException('$id is not a Jellyfin $what');
    }
    return id;
  }

  /// Sends one call. A list reply comes back under `list`.
  Future<Map<String, Object?>> _call(
    MediaTarget target,
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    bool list = false,
  }) async {
    final key =
        await target.secret(jellyfinKeySecret) ??
        (throw ApiError(
          'needs_user',
          '${target.name} has no Jellyfin API key yet. Make one in Jellyfin '
              'under Dashboard, API keys, and store it as apiKey',
        ));
    final clientId = await mediaClientId(target.secrets);
    final auth =
        'MediaBrowser Client="OmniFlow", Device="OmniFlow", '
        'DeviceId="$clientId", Version="$omniflowEngineVersion", '
        'Token="${headerSafe(key, 'Jellyfin API key')}"';
    final uri = serverBase(
      target,
      jellyfinPort,
    ).replace(path: path, queryParameters: query);
    final reply = await serverRequest(
      method,
      uri,
      who: target.name,
      headers: {'Authorization': auth, 'Accept': 'application/json'},
      jsonBody: body,
      secrets: [key],
      secretName: 'Jellyfin API key',
      timeout: timeout,
    );
    return list ? {'list': reply.json} : reply.object;
  }

  static const _kinds = {
    'Movie': 'movie',
    'Series': 'show',
    'Season': 'season',
    'Episode': 'episode',
    'MusicArtist': 'artist',
    'MusicAlbum': 'album',
    'Audio': 'track',
    'Playlist': 'playlist',
    'Photo': 'photo',
    'Video': 'video',
    'MusicVideo': 'video',
    'CollectionFolder': 'library',
    'UserView': 'library',
    'Folder': 'folder',
    'BoxSet': 'folder',
    'PhotoAlbum': 'folder',
    'TvChannel': 'radio',
  };

  MediaItem? _item(MediaTarget target, Map<String, Object?> i) {
    final id = textOf(i['Id']);
    if (id == null || !_id.hasMatch(id)) return null;
    final type = i['Type'];
    final folder = i['IsFolder'] == true;
    final season = whole(i['ParentIndexNumber']);
    final episode = whole(i['IndexNumber']);
    final subtitle = switch (type) {
      'Movie' || 'Series' => textOf(i['ProductionYear']),
      'Season' => textOf(i['SeriesName']),
      'Episode' => [
        ?textOf(i['SeriesName']),
        if (season != null && episode != null) 'S${season}E$episode',
      ].join(' '),
      'MusicAlbum' || 'Audio' => textOf(i['AlbumArtist']),
      _ => null,
    };
    final ticks = whole(i['RunTimeTicks']);
    return MediaItem(
      id: id,
      title: textOf(i['Name']) ?? id,
      kind: _kinds[type] ?? (folder ? 'folder' : 'item'),
      subtitle: subtitle == null || subtitle.isEmpty ? null : subtitle,
      artUrl: _art(target, i),
      playable: !folder,
      browsable: folder,
      durationMs: ticks == null ? null : ticks ~/ _ticksPerMs,
    );
  }

  /// The item's own picture, or its album's for a track without one.
  static String? _art(MediaTarget target, Map<String, Object?> item) {
    final tags = asMap(item['ImageTags']);
    var id = textOf(item['Id']);
    var tag = textOf(tags['Primary']);
    if (tag == null) {
      id = textOf(item['AlbumId']);
      tag = textOf(item['AlbumPrimaryImageTag']);
    }
    if (id == null || tag == null || !_id.hasMatch(id)) return null;
    return serverBase(target, jellyfinPort)
        .replace(
          path: '/Items/$id/Images/Primary',
          queryParameters: {'tag': tag, 'maxHeight': '400'},
        )
        .toString();
  }
}
