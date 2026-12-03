import '../../api/api_error.dart';
import '../../manifest/driver_manifest.dart';
import '../../version.dart';
import '../media_backend.dart';
import 'server_http.dart';

const plexDriverId = 'plex_server';

/// The device secret a Plex server's token is kept in.
const plexTokenSecret = 'token';
const plexPort = 32400;

/// A Plex player's machine identifier goes into a header, so only these.
final _playerId = RegExp(r'^[A-Za-z0-9._:-]{1,128}$');
final _ratingKey = RegExp(r'^\d{1,12}$');

/// Plex Media Server: browse and search its libraries, and start, pause,
/// seek and set the volume of a Plex player through it.
///
/// Every call goes to the server on 32400 with the device's `token` secret
/// in `X-Plex-Token`, and a player command adds
/// `X-Plex-Target-Client-Identifier`, which the server passes on to that
/// player (the remote control API of Plex Media Server, the same calls
/// python-plexapi's `PlexClient.proxyThroughServer` makes).
///
/// Plex serves artwork only with the token, so no `artUrl` is given: a link
/// the phone loads must not carry it.
class PlexBackend implements MediaBackend {
  PlexBackend({this.timeout = const Duration(seconds: 6)});

  final Duration timeout;

  /// Each server's machine identifier, which `playMedia` names.
  final _serverIds = <String, String>{};
  var _commandId = 0;

  @override
  String get name => 'plex';

  @override
  bool serves(DriverManifest manifest) =>
      manifest.id == plexDriverId ||
      manifest.transport.options['mediaServer'] == 'plex';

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
    if (player != null) _checkPlayer(player);
    final session = await _session(target, player);
    if (session == null) {
      return NowPlaying(state: 'idle', player: player);
    }
    final p = asMap(session['Player']);
    final type = session['type'];
    final (artist, album) = switch (type) {
      'episode' => (
        textOf(session['grandparentTitle']),
        textOf(session['parentTitle']),
      ),
      'track' => (
        textOf(session['grandparentTitle']) ?? textOf(session['originalTitle']),
        textOf(session['parentTitle']),
      ),
      _ => (null, null),
    };
    return NowPlaying(
      state: switch (p['state']) {
        'playing' => 'playing',
        'paused' => 'paused',
        'buffering' => 'buffering',
        _ => 'playing',
      },
      title: textOf(session['title']),
      artist: artist,
      album: album,
      app: textOf(p['product']),
      positionMs: whole(session['viewOffset']),
      durationMs: whole(session['duration']),
      player: textOf(p['machineIdentifier']) ?? player,
    );
  }

  @override
  Future<void> control(
    MediaTarget target,
    MediaAction action, {
    int? positionMs,
    String? player,
  }) async {
    final id = await _choosePlayer(target, player);
    final session = await _session(target, id);
    final type = _playerType(session?['type']);
    final command = switch (action) {
      MediaAction.play => 'play',
      MediaAction.pause => 'pause',
      MediaAction.toggle =>
        asMap(session?['Player'])['state'] == 'playing' ? 'pause' : 'play',
      MediaAction.stop => 'stop',
      MediaAction.next => 'skipNext',
      MediaAction.previous => 'skipPrevious',
      MediaAction.seek => 'seekTo',
    };
    await _player(target, id, command, {
      'type': type,
      if (action == MediaAction.seek) 'offset': '${positionMs ?? 0}',
    });
  }

  @override
  Future<void> volume(
    MediaTarget target, {
    int? level,
    bool? muted,
    String? player,
  }) async {
    if (level == null) {
      throw MediaUnsupportedException(
        'a Plex player takes a volume level, 0 to 100, not mute',
      );
    }
    final id = await _choosePlayer(target, player);
    final session = await _session(target, id);
    await _player(target, id, 'setParameters', {
      'volume': '$level',
      'type': _playerType(session?['type']),
    });
  }

  @override
  Future<void> playUrl(MediaTarget target, CastMedia media) =>
      throw MediaUnsupportedException(
        'a Plex server plays what its libraries hold, not a link',
      );

  @override
  Future<List<MediaItem>> browse(
    MediaTarget target, {
    String? parent,
    String? query,
  }) async {
    if (query != null) {
      final reply = await _get(target, '/hubs/search', {
        'query': query,
        'limit': '20',
      });
      return [
        for (final hub in asMaps(asMap(reply['MediaContainer'])['Hub']))
          for (final m in [
            ...asMaps(hub['Metadata']),
            ...asMaps(hub['Directory']),
          ])
            ?_item(m),
      ];
    }
    if (parent == null) {
      final reply = await _get(target, '/library/sections');
      return [
        for (final d in asMaps(asMap(reply['MediaContainer'])['Directory']))
          if (textOf(d['key']) case final key? when _ratingKey.hasMatch(key))
            MediaItem(
              id: 'section/$key',
              title: textOf(d['title']) ?? 'Library $key',
              kind: 'library',
              subtitle: _sectionWords[d['type']],
              browsable: true,
            ),
      ];
    }
    final String path;
    if (parent.startsWith('section/') &&
        _ratingKey.hasMatch(parent.substring(8))) {
      path = '/library/sections/${parent.substring(8)}/all';
    } else if (_ratingKey.hasMatch(parent)) {
      path = '/library/metadata/$parent/children';
    } else {
      throw MediaUnsupportedException('$parent is not a Plex folder');
    }
    final reply = await _get(target, path);
    final container = asMap(reply['MediaContainer']);
    return [
      for (final m in [
        ...asMaps(container['Metadata']),
        ...asMaps(container['Directory']),
      ])
        ?_item(m),
    ];
  }

  @override
  Future<void> playItem(
    MediaTarget target,
    String item, {
    String? player,
  }) async {
    if (!_ratingKey.hasMatch(item)) {
      throw MediaUnsupportedException('$item is not a Plex item');
    }
    final id = await _choosePlayer(target, player);
    final meta = asMaps(
      asMap(
        (await _get(target, '/library/metadata/$item'))['MediaContainer'],
      )['Metadata'],
    ).firstOrNull;
    if (meta == null) {
      throw MediaFailedException('${target.name} has no item $item');
    }
    final base = serverBase(target, plexPort);
    await _player(target, id, 'playMedia', {
      'key': '/library/metadata/$item',
      'machineIdentifier': await _serverId(target),
      'address': base.host,
      'port': '${base.port}',
      'protocol': 'http',
      'offset': '0',
      'type': _playerType(meta['type']),
    });
  }

  @override
  Future<List<MediaPlayer>> players(MediaTarget target) async {
    final clients = await _get(target, '/clients');
    final sessions = await _sessions(target);
    final out = <String, MediaPlayer>{};
    for (final c in asMaps(asMap(clients['MediaContainer'])['Server'])) {
      final id = textOf(c['machineIdentifier']);
      if (id == null || !_playerId.hasMatch(id)) continue;
      out[id] = MediaPlayer(
        id: id,
        name: textOf(c['name']) ?? id,
        product: textOf(c['product']),
      );
    }
    for (final s in sessions) {
      final p = asMap(s['Player']);
      final id = textOf(p['machineIdentifier']);
      if (id == null || !_playerId.hasMatch(id)) continue;
      final known = out[id];
      out[id] = MediaPlayer(
        id: id,
        name: known?.name ?? textOf(p['title']) ?? id,
        product: known?.product ?? textOf(p['product']),
        state: textOf(p['state']),
      );
    }
    return out.values.toList();
  }

  @override
  Future<void> close() async {}

  Future<Map<String, String>> _headers(MediaTarget target) async {
    final token =
        await target.secret(plexTokenSecret) ??
        (throw ApiError(
          'needs_user',
          '${target.name} has no Plex token yet. Link it to your Plex '
              'account first (omni plex link ${target.id})',
        ));
    return {
      'X-Plex-Token': headerSafe(token, 'Plex token'),
      'X-Plex-Client-Identifier': await mediaClientId(target.secrets),
      'X-Plex-Product': 'OmniFlow',
      'X-Plex-Version': omniflowEngineVersion,
      'X-Plex-Device-Name': 'OmniFlow',
      'Accept': 'application/json',
    };
  }

  Future<Map<String, Object?>> _get(
    MediaTarget target,
    String path, [
    Map<String, String>? query,
    Map<String, String> extra = const {},
  ]) async {
    final headers = await _headers(target);
    final uri = serverBase(
      target,
      plexPort,
    ).replace(path: path, queryParameters: query);
    final reply = await serverRequest(
      'GET',
      uri,
      who: target.name,
      headers: {...headers, ...extra},
      secrets: [headers['X-Plex-Token']!],
      secretName: 'Plex token',
      timeout: timeout,
    );
    return reply.object;
  }

  /// A remote control command for one player, through the server.
  Future<void> _player(
    MediaTarget target,
    String player,
    String command,
    Map<String, String> query,
  ) => _get(
    target,
    '/player/playback/$command',
    {...query, 'commandID': '${++_commandId}'},
    {'X-Plex-Target-Client-Identifier': player},
  );

  Future<List<Map<String, Object?>>> _sessions(MediaTarget target) async =>
      asMaps(
        asMap(
          (await _get(target, '/status/sessions'))['MediaContainer'],
        )['Metadata'],
      );

  /// What plays on [player], or on any player when it is null.
  Future<Map<String, Object?>?> _session(
    MediaTarget target,
    String? player,
  ) async {
    final sessions = await _sessions(target);
    if (player == null) return sessions.firstOrNull;
    return sessions
        .where((s) => asMap(s['Player'])['machineIdentifier'] == player)
        .firstOrNull;
  }

  /// [player], or the only player there is, or the only one playing.
  Future<String> _choosePlayer(MediaTarget target, String? player) async {
    if (player != null) return _checkPlayer(player);
    final all = await players(target);
    if (all.length == 1) return all.single.id;
    final playing = all.where((p) => p.state == 'playing').toList();
    if (playing.length == 1) return playing.single.id;
    throw ApiError(
      'invalid',
      all.isEmpty
          ? 'no Plex player is open. Open Plex on a TV or phone and turn on '
                'its remote control'
          : 'choose a player: ${all.map((p) => p.name).join(', ')}',
    );
  }

  static String _checkPlayer(String player) {
    if (!_playerId.hasMatch(player)) {
      throw MediaUnsupportedException('$player is not a Plex player');
    }
    return player;
  }

  Future<String> _serverId(MediaTarget target) async {
    final key = '${target.id}@${target.host}:${target.port}';
    final known = _serverIds[key];
    if (known != null) return known;
    final reply = await _get(target, '/identity');
    final id =
        textOf(asMap(reply['MediaContainer'])['machineIdentifier']) ??
        (throw MediaFailedException(
          '${target.name} did not say which Plex server it is',
        ));
    return _serverIds[key] = id;
  }

  static String _playerType(Object? itemType) => switch (itemType) {
    'track' || 'album' || 'artist' => 'music',
    'photo' => 'photo',
    _ => 'video',
  };

  static const _sectionWords = {
    'movie': 'Films',
    'show': 'TV shows',
    'artist': 'Music',
    'photo': 'Photos',
  };

  static MediaItem? _item(Map<String, Object?> m) {
    final key = textOf(m['ratingKey']);
    if (key == null || !_ratingKey.hasMatch(key)) return null;
    final type = m['type'];
    final kind = switch (type) {
      'movie' => 'movie',
      'show' => 'show',
      'season' => 'season',
      'episode' => 'episode',
      'artist' => 'artist',
      'album' => 'album',
      'track' => 'track',
      'photo' => 'photo',
      'clip' => 'video',
      'collection' => 'folder',
      'playlist' => 'playlist',
      _ => 'item',
    };
    final season = whole(m['parentIndex']);
    final episode = whole(m['index']);
    final subtitle = switch (type) {
      'movie' || 'show' => textOf(m['year']),
      'season' || 'album' => textOf(m['parentTitle']),
      'episode' => [
        ?textOf(m['grandparentTitle']),
        if (season != null && episode != null) 'S${season}E$episode',
      ].join(' ').trim(),
      'track' => textOf(m['grandparentTitle']) ?? textOf(m['originalTitle']),
      _ => null,
    };
    return MediaItem(
      id: key,
      title: textOf(m['title']) ?? key,
      kind: kind,
      subtitle: subtitle == null || subtitle.isEmpty ? null : subtitle,
      playable: const {
        'movie',
        'episode',
        'track',
        'clip',
        'photo',
      }.contains(type),
      browsable: const {
        'show',
        'season',
        'artist',
        'album',
        'collection',
      }.contains(type),
      durationMs: whole(m['duration']),
    );
  }
}
