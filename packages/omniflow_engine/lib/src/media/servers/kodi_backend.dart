import 'dart:convert';

import '../../api/api_error.dart';
import '../../manifest/driver_manifest.dart';
import '../media_backend.dart';
import 'server_http.dart';

const kodiDriverId = 'kodi';
const kodiPort = 8080;

/// The plain setting and the secret of Kodi's web server sign-in, under
/// Settings, Services, Control.
const kodiUserSetting = 'username';
const kodiPasswordSecret = 'password';

/// Kodi's own default web server user.
const kodiDefaultUser = 'kodi';

final _whole = RegExp(r'^\d{1,9}$');
final _controlChar = RegExp(r'[\x00-\x1f\x7f]');

/// Kodi over JSON-RPC 2.0 (`POST /jsonrpc`, port 8080, optional basic
/// auth): what plays, transport, volume and mute, browsing the video and
/// music libraries and the file sources, starting an item, and playing a
/// link. Method names and shapes are those of the Kodi JSON-RPC API v12
/// and later (kodi.wiki/view/JSON-RPC_API/v12, v13).
///
/// Kodi is its own player, so [players] lists Kodi alone and the `player`
/// argument is not needed. Artwork goes through Kodi's `/image/` path,
/// which asks for the same sign-in, so a Kodi with a password gives no
/// `artUrl`, and one without gives the plain link.
class KodiBackend implements MediaBackend {
  KodiBackend({this.timeout = const Duration(seconds: 6)});

  final Duration timeout;
  var _rpcId = 0;

  @override
  String get name => 'kodi';

  @override
  bool serves(DriverManifest manifest) =>
      manifest.id == kodiDriverId ||
      manifest.transport.options['mediaServer'] == 'kodi';

  @override
  Set<MediaFeature> features(MediaTarget target) => const {
    MediaFeature.nowPlaying,
    MediaFeature.control,
    MediaFeature.seek,
    MediaFeature.volume,
    MediaFeature.playUrl,
    MediaFeature.browse,
    MediaFeature.playItem,
    MediaFeature.players,
  };

  @override
  Future<NowPlaying> nowPlaying(MediaTarget target, {String? player}) async {
    final app = asMap(
      await _rpc(target, 'Application.GetProperties', {
        'properties': ['volume', 'muted'],
      }),
    );
    final volume = whole(app['volume']);
    final muted = app['muted'] is bool ? app['muted'] as bool : null;
    final active = await _active(target);
    if (active == null) {
      return NowPlaying(state: 'idle', volume: volume, muted: muted);
    }
    final item = asMap(
      asMap(
        await _rpc(target, 'Player.GetItem', {
          'playerid': active,
          'properties': [
            'title',
            'artist',
            'album',
            'showtitle',
            'season',
            'episode',
            'thumbnail',
            'file',
          ],
        }),
      )['item'],
    );
    final props = asMap(
      await _rpc(target, 'Player.GetProperties', {
        'playerid': active,
        'properties': ['time', 'totaltime', 'speed', 'percentage'],
      }),
    );
    final artists = item['artist'];
    final season = whole(item['season']);
    return NowPlaying(
      state: whole(props['speed']) == 0 ? 'paused' : 'playing',
      title: textOf(item['title']) ?? textOf(item['label']),
      artist: artists is List && artists.isNotEmpty
          ? artists.join(', ')
          : textOf(item['showtitle']),
      album:
          textOf(item['album']) ??
          (season != null && season > 0 ? 'Season $season' : null),
      artUrl: await _imageUrl(target, item['thumbnail']),
      positionMs: _ms(props['time']),
      durationMs: _ms(props['totaltime']),
      volume: volume,
      muted: muted,
      source: textOf(item['file']),
    );
  }

  @override
  Future<void> control(
    MediaTarget target,
    MediaAction action, {
    int? positionMs,
    String? player,
  }) async {
    final active =
        await _active(target) ??
        (throw MediaFailedException('nothing plays on ${target.name}'));
    final (method, params) = switch (action) {
      MediaAction.play => ('Player.PlayPause', {'play': true}),
      MediaAction.pause => ('Player.PlayPause', {'play': false}),
      MediaAction.toggle => ('Player.PlayPause', {'play': 'toggle'}),
      MediaAction.stop => ('Player.Stop', <String, Object?>{}),
      MediaAction.next => ('Player.GoTo', {'to': 'next'}),
      MediaAction.previous => ('Player.GoTo', {'to': 'previous'}),
      MediaAction.seek => (
        'Player.Seek',
        {
          'value': {'time': _time(positionMs ?? 0)},
        },
      ),
    };
    await _rpc(target, method, {'playerid': active, ...params});
  }

  @override
  Future<void> volume(
    MediaTarget target, {
    int? level,
    bool? muted,
    String? player,
  }) async {
    if (level != null) {
      await _rpc(target, 'Application.SetVolume', {'volume': level});
    }
    if (muted != null) {
      await _rpc(target, 'Application.SetMute', {'mute': muted});
    }
  }

  @override
  Future<void> playUrl(MediaTarget target, CastMedia media) =>
      _rpc(target, 'Player.Open', {
        'item': {'file': media.url.toString()},
      });

  @override
  Future<List<MediaItem>> browse(
    MediaTarget target, {
    String? parent,
    String? query,
  }) async {
    if (query != null) return _search(target, query);
    if (parent == null) {
      return const [
        MediaItem(
          id: 'movies',
          title: 'Films',
          kind: 'library',
          browsable: true,
        ),
        MediaItem(
          id: 'tvshows',
          title: 'TV shows',
          kind: 'library',
          browsable: true,
        ),
        MediaItem(
          id: 'albums',
          title: 'Music',
          kind: 'library',
          browsable: true,
        ),
        MediaItem(
          id: 'sources:video',
          title: 'Video files',
          kind: 'folder',
          browsable: true,
        ),
        MediaItem(
          id: 'sources:music',
          title: 'Music files',
          kind: 'folder',
          browsable: true,
        ),
      ];
    }
    final art = await _artBase(target);
    final parts = parent.split(':');
    switch (parts) {
      case ['movies']:
        return _movies(target, art);
      case ['tvshows']:
        return _shows(target, art);
      case ['albums']:
        return _albums(target, art);
      case ['tvshow', final show] when _whole.hasMatch(show):
        final reply = asMap(
          await _rpc(target, 'VideoLibrary.GetSeasons', {
            'tvshowid': int.parse(show),
            'properties': ['season', 'thumbnail', 'episode', 'showtitle'],
          }),
        );
        return [
          for (final s in asMaps(reply['seasons']))
            if (whole(s['season']) case final n?)
              MediaItem(
                id: 'season:$show:$n',
                title: textOf(s['label']) ?? 'Season $n',
                kind: 'season',
                subtitle: textOf(s['showtitle']),
                artUrl: art?.call(s['thumbnail']),
                browsable: true,
              ),
        ];
      case ['season', final show, final season]
          when _whole.hasMatch(show) && _whole.hasMatch(season):
        final reply = asMap(
          await _rpc(target, 'VideoLibrary.GetEpisodes', {
            'tvshowid': int.parse(show),
            'season': int.parse(season),
            'properties': [
              'title',
              'episode',
              'season',
              'showtitle',
              'thumbnail',
              'runtime',
            ],
          }),
        );
        return [
          for (final e in asMaps(reply['episodes']))
            if (whole(e['episodeid']) case final id?)
              MediaItem(
                id: 'episode:$id',
                title: textOf(e['title']) ?? textOf(e['label']) ?? '$id',
                kind: 'episode',
                subtitle: [
                  ?textOf(e['showtitle']),
                  'S${whole(e['season']) ?? season}E${whole(e['episode']) ?? 0}',
                ].join(' '),
                artUrl: art?.call(e['thumbnail']),
                playable: true,
                durationMs: _seconds(e['runtime']),
              ),
        ];
      case ['album', final album] when _whole.hasMatch(album):
        final reply = asMap(
          await _rpc(target, 'AudioLibrary.GetSongs', {
            'filter': {'albumid': int.parse(album)},
            'properties': ['title', 'artist', 'track', 'duration', 'thumbnail'],
            'sort': {'method': 'track'},
          }),
        );
        return [for (final s in asMaps(reply['songs'])) ?_song(s, art)];
      case ['sources', final media] when media == 'video' || media == 'music':
        final reply = asMap(
          await _rpc(target, 'Files.GetSources', {'media': media}),
        );
        return [
          for (final s in asMaps(reply['sources']))
            if (_path(s['file']) case final path?)
              MediaItem(
                id: 'dir:$media:$path',
                title: textOf(s['label']) ?? path,
                kind: 'folder',
                browsable: true,
              ),
        ];
      default:
        final dir = _dir(parent);
        if (dir == null) {
          throw MediaUnsupportedException('$parent is not a Kodi folder');
        }
        final (media, path) = dir;
        final reply = asMap(
          await _rpc(target, 'Files.GetDirectory', {
            'directory': path,
            'media': media,
            'properties': ['title', 'thumbnail', 'duration'],
            'sort': {'method': 'label'},
          }),
        );
        return [
          for (final f in asMaps(reply['files']))
            if (_path(f['file']) case final file?)
              f['filetype'] == 'directory'
                  ? MediaItem(
                      id: 'dir:$media:$file',
                      title: textOf(f['label']) ?? file,
                      kind: 'folder',
                      browsable: true,
                    )
                  : MediaItem(
                      id: 'file:$file',
                      title: textOf(f['title']) ?? textOf(f['label']) ?? file,
                      kind: media == 'music' ? 'track' : 'video',
                      artUrl: art?.call(f['thumbnail']),
                      playable: true,
                      durationMs: _seconds(f['duration']),
                    ),
        ];
    }
  }

  @override
  Future<void> playItem(
    MediaTarget target,
    String item, {
    String? player,
  }) async {
    final Map<String, Object?> what;
    final colon = item.indexOf(':');
    final kind = colon < 0 ? item : item.substring(0, colon);
    final rest = colon < 0 ? '' : item.substring(colon + 1);
    if (kind == 'file' && _path(rest) != null) {
      what = {'file': rest};
    } else if (_whole.hasMatch(rest)) {
      final key = switch (kind) {
        'movie' => 'movieid',
        'episode' => 'episodeid',
        'song' => 'songid',
        'album' => 'albumid',
        _ => throw MediaUnsupportedException('$item is not a Kodi item'),
      };
      what = {key: int.parse(rest)};
    } else {
      throw MediaUnsupportedException('$item is not a Kodi item');
    }
    await _rpc(target, 'Player.Open', {'item': what});
  }

  @override
  Future<List<MediaPlayer>> players(MediaTarget target) async {
    final active = await _active(target);
    final speed = active == null
        ? null
        : whole(
            asMap(
              await _rpc(target, 'Player.GetProperties', {
                'playerid': active,
                'properties': ['speed'],
              }),
            )['speed'],
          );
    return [
      MediaPlayer(
        id: kodiDriverId,
        name: target.name,
        product: 'Kodi',
        state: active == null
            ? 'idle'
            : speed == 0
            ? 'paused'
            : 'playing',
      ),
    ];
  }

  @override
  Future<void> close() async {}

  Future<List<MediaItem>> _movies(
    MediaTarget target,
    String? Function(Object?)? art, {
    Map<String, Object?>? filter,
    int end = 500,
  }) async {
    final reply = asMap(
      await _rpc(target, 'VideoLibrary.GetMovies', {
        'properties': ['title', 'year', 'thumbnail', 'runtime'],
        'sort': {'method': 'title'},
        'limits': {'start': 0, 'end': end},
        'filter': ?filter,
      }),
    );
    return [
      for (final m in asMaps(reply['movies']))
        if (whole(m['movieid']) case final id?)
          MediaItem(
            id: 'movie:$id',
            title: textOf(m['title']) ?? textOf(m['label']) ?? '$id',
            kind: 'movie',
            subtitle: textOf(m['year']),
            artUrl: art?.call(m['thumbnail']),
            playable: true,
            durationMs: _seconds(m['runtime']),
          ),
    ];
  }

  Future<List<MediaItem>> _shows(
    MediaTarget target,
    String? Function(Object?)? art, {
    Map<String, Object?>? filter,
    int end = 500,
  }) async {
    final reply = asMap(
      await _rpc(target, 'VideoLibrary.GetTVShows', {
        'properties': ['title', 'year', 'thumbnail'],
        'sort': {'method': 'title'},
        'limits': {'start': 0, 'end': end},
        'filter': ?filter,
      }),
    );
    return [
      for (final s in asMaps(reply['tvshows']))
        if (whole(s['tvshowid']) case final id?)
          MediaItem(
            id: 'tvshow:$id',
            title: textOf(s['title']) ?? textOf(s['label']) ?? '$id',
            kind: 'show',
            subtitle: textOf(s['year']),
            artUrl: art?.call(s['thumbnail']),
            browsable: true,
          ),
    ];
  }

  Future<List<MediaItem>> _albums(
    MediaTarget target,
    String? Function(Object?)? art, {
    Map<String, Object?>? filter,
    int end = 500,
  }) async {
    final reply = asMap(
      await _rpc(target, 'AudioLibrary.GetAlbums', {
        'properties': ['title', 'artist', 'year', 'thumbnail'],
        'sort': {'method': 'title'},
        'limits': {'start': 0, 'end': end},
        'filter': ?filter,
      }),
    );
    return [
      for (final a in asMaps(reply['albums']))
        if (whole(a['albumid']) case final id?)
          MediaItem(
            id: 'album:$id',
            title: textOf(a['title']) ?? textOf(a['label']) ?? '$id',
            kind: 'album',
            subtitle: a['artist'] is List
                ? (a['artist'] as List).join(', ')
                : null,
            artUrl: art?.call(a['thumbnail']),
            playable: true,
            browsable: true,
          ),
    ];
  }

  Future<List<MediaItem>> _search(MediaTarget target, String query) async {
    final art = await _artBase(target);
    Map<String, Object?> contains(String field) => {
      'field': field,
      'operator': 'contains',
      'value': query,
    };
    final songs = asMap(
      await _rpc(target, 'AudioLibrary.GetSongs', {
        'properties': ['title', 'artist', 'duration', 'thumbnail'],
        'limits': {'start': 0, 'end': 25},
        'filter': contains('title'),
      }),
    );
    return [
      ...await _movies(target, art, filter: contains('title'), end: 25),
      ...await _shows(target, art, filter: contains('title'), end: 25),
      ...await _albums(target, art, filter: contains('album'), end: 25),
      for (final s in asMaps(songs['songs'])) ?_song(s, art),
    ];
  }

  static MediaItem? _song(
    Map<String, Object?> s,
    String? Function(Object?)? art,
  ) {
    final id = whole(s['songid']);
    if (id == null) return null;
    final artists = s['artist'];
    return MediaItem(
      id: 'song:$id',
      title: textOf(s['title']) ?? textOf(s['label']) ?? '$id',
      kind: 'track',
      subtitle: artists is List && artists.isNotEmpty
          ? artists.join(', ')
          : null,
      artUrl: art?.call(s['thumbnail']),
      playable: true,
      durationMs: _seconds(s['duration']),
    );
  }

  /// The player that plays now: video before audio before pictures.
  Future<int?> _active(MediaTarget target) async {
    final players = asMaps(await _rpc(target, 'Player.GetActivePlayers'));
    for (final type in const ['video', 'audio', 'picture']) {
      final p = players.where((p) => p['type'] == type).firstOrNull;
      if (p != null) return whole(p['playerid']);
    }
    return players.isEmpty ? null : whole(players.first['playerid']);
  }

  /// Builds artwork links, or null when Kodi has a password, since its
  /// `/image/` path needs the same sign-in and a link with it must not reach
  /// the phone.
  Future<String? Function(Object?)?> _artBase(MediaTarget target) async {
    final password = await target.secret(kodiPasswordSecret);
    if (password != null && password.isNotEmpty) return null;
    final base = serverBase(target, kodiPort);
    return (Object? thumb) {
      final t = textOf(thumb);
      if (t == null || !t.startsWith('image://')) return null;
      return '$base/image/${Uri.encodeComponent(t)}';
    };
  }

  Future<String?> _imageUrl(MediaTarget target, Object? thumb) async =>
      (await _artBase(target))?.call(thumb);

  /// One JSON-RPC call, answering its `result`.
  Future<Object?> _rpc(
    MediaTarget target,
    String method, [
    Map<String, Object?>? params,
  ]) async {
    final password = await target.secret(kodiPasswordSecret);
    final headers = {'Accept': 'application/json'};
    final secrets = <String>[];
    if (password != null && password.isNotEmpty) {
      final user = textOf(target.setting(kodiUserSetting)) ?? kodiDefaultUser;
      if (user.contains(':') || _controlChar.hasMatch(user)) {
        throw MediaFailedException(
          'the Kodi user name cannot hold a colon or a control character',
        );
      }
      final basic = base64Encode(utf8.encode('$user:$password'));
      headers['Authorization'] = 'Basic $basic';
      secrets.addAll([password, basic]);
    }
    final reply = await serverRequest(
      'POST',
      serverBase(target, kodiPort).replace(path: '/jsonrpc'),
      who: target.name,
      headers: headers,
      jsonBody: {
        'jsonrpc': '2.0',
        'id': ++_rpcId,
        'method': method,
        'params': ?params,
      },
      secrets: secrets,
      secretName: 'user name and password',
      timeout: timeout,
      okOnly: false,
    );
    if (reply.status == 401 && secrets.isEmpty) {
      throw ApiError(
        'needs_user',
        '${target.name} asks for its web server password. Store it as the '
            'password secret',
      );
    }
    checkStatus(
      reply.status,
      reply.text,
      who: target.name,
      secretName: secrets.isEmpty ? null : 'user name and password',
    );
    final body = reply.object;
    final error = asMap(body['error']);
    if (error.isNotEmpty) {
      throw MediaFailedException(
        '${target.name} refused $method: '
        '${textOf(error['message']) ?? 'error'} (${error['code']})',
      );
    }
    return body['result'];
  }

  static int? _ms(Object? time) {
    final t = asMap(time);
    if (t.isEmpty) return null;
    return (whole(t['hours']) ?? 0) * 3600000 +
        (whole(t['minutes']) ?? 0) * 60000 +
        (whole(t['seconds']) ?? 0) * 1000 +
        (whole(t['milliseconds']) ?? 0);
  }

  static Map<String, int> _time(int ms) => {
    'hours': ms ~/ 3600000,
    'minutes': ms ~/ 60000 % 60,
    'seconds': ms ~/ 1000 % 60,
    'milliseconds': ms % 1000,
  };

  static int? _seconds(Object? value) {
    final s = whole(value);
    return s == null || s <= 0 ? null : s * 1000;
  }

  /// A path Kodi gave, kept as long as it has no control characters.
  static String? _path(Object? value) {
    final p = textOf(value);
    if (p == null || p.length > 2048 || _controlChar.hasMatch(p)) return null;
    return p;
  }

  static (String, String)? _dir(String id) {
    for (final media in const ['video', 'music']) {
      final prefix = 'dir:$media:';
      if (id.startsWith(prefix)) {
        final path = _path(id.substring(prefix.length));
        return path == null ? null : (media, path);
      }
    }
    return null;
  }
}
