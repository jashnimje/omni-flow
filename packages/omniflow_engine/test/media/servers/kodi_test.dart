import 'dart:convert';

import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:test/test.dart';

import 'server_harness.dart';

/// Kodi's JSON-RPC 2.0 web server on loopback. Requests and results follow
/// the Kodi JSON-RPC API v12 and v13 pages on kodi.wiki (`Player.*`,
/// `Application.*`, `VideoLibrary.*`, `AudioLibrary.*`, `Files.*`,
/// `Input.*`): every call is `POST /jsonrpc` with `{jsonrpc, id, method,
/// params}`, answered `{jsonrpc, id, result}` or `{jsonrpc, id, error:
/// {code, message}}`, and the web server takes HTTP basic auth.
class FakeKodi {
  FakeKodi(this.server);

  final FakeServer server;

  /// When set, every call needs `kodi:<password>` basic auth.
  String? password;
  var playing = true;
  final calls = <(String, Map<String, Object?>)>[];

  static Future<FakeKodi> start() async {
    late FakeKodi kodi;
    final server = await FakeServer.start((s) => kodi.answer(s));
    return kodi = FakeKodi(server);
  }

  (String, Map<String, Object?>) get last => calls.last;

  /// The last call as a list, which `expect` compares deeply.
  List<Object?> get lastCall => [calls.last.$1, calls.last.$2];

  Answer answer(Seen s) {
    if (password != null &&
        s.header('Authorization') !=
            'Basic ${base64Encode(utf8.encode('kodi:$password'))}') {
      return (401, null);
    }
    if (s.method != 'POST' || s.path != '/jsonrpc') return (404, null);
    final request = s.json as Map;
    expect(request['jsonrpc'], '2.0');
    final method = request['method'] as String;
    final params = Map<String, Object?>.from(request['params'] as Map? ?? {});
    calls.add((method, params));
    Answer ok(Object? result) =>
        (200, {'id': request['id'], 'jsonrpc': '2.0', 'result': result});
    return switch (method) {
      'Application.GetProperties' => ok({'volume': 80, 'muted': false}),
      'Player.GetActivePlayers' => ok([
        if (playing) {'playerid': 1, 'type': 'video', 'playertype': 'internal'},
      ]),
      'Player.GetItem' => ok({
        'item': {
          'id': 5,
          'type': 'episode',
          'label': 'Pilot',
          'title': 'Pilot',
          'showtitle': 'Space Show',
          'season': 1,
          'episode': 1,
          'artist': <String>[],
          'thumbnail': 'image://smb%3a%2f%2fnas%2ftv%2fpilot.jpg/',
          'file': 'smb://nas/tv/pilot.mkv',
        },
      }),
      'Player.GetProperties' => ok({
        'time': {'hours': 0, 'minutes': 1, 'seconds': 1, 'milliseconds': 500},
        'totaltime': {
          'hours': 1,
          'minutes': 2,
          'seconds': 3,
          'milliseconds': 0,
        },
        'speed': 1,
        'percentage': 1.6,
      }),
      'VideoLibrary.GetMovies' => ok({
        'limits': {'start': 0, 'end': 1, 'total': 1},
        'movies': [
          {
            'movieid': 12,
            'label': 'Big Buck Bunny',
            'title': 'Big Buck Bunny',
            'year': 2008,
            'runtime': 596,
            'thumbnail': 'image://bunny.jpg/',
          },
        ],
      }),
      'VideoLibrary.GetTVShows' => ok({
        'tvshows': [
          {'tvshowid': 3, 'label': 'Space Show', 'title': 'Space Show'},
        ],
      }),
      'VideoLibrary.GetSeasons' => ok({
        'seasons': [
          {
            'seasonid': 30,
            'label': 'Season 1',
            'season': 1,
            'showtitle': 'Space Show',
          },
        ],
      }),
      'VideoLibrary.GetEpisodes' => ok({
        'episodes': [
          {
            'episodeid': 5,
            'label': '1x01. Pilot',
            'title': 'Pilot',
            'season': 1,
            'episode': 1,
            'showtitle': 'Space Show',
            'runtime': 1800,
          },
        ],
      }),
      'AudioLibrary.GetAlbums' => ok({
        'albums': [
          {
            'albumid': 7,
            'label': 'First Album',
            'title': 'First Album',
            'artist': ['The Band'],
          },
        ],
      }),
      'AudioLibrary.GetSongs' => ok({
        'songs': [
          {
            'songid': 9,
            'label': 'Opening',
            'title': 'Opening',
            'artist': ['The Band'],
            'duration': 215,
          },
        ],
      }),
      'Files.GetSources' => ok({
        'sources': [
          {'file': 'smb://nas/films/', 'label': 'Films on the NAS'},
        ],
      }),
      'Files.GetDirectory' => ok({
        'files': [
          {
            'file': 'smb://nas/films/old/',
            'filetype': 'directory',
            'label': 'old',
            'type': 'unknown',
          },
          {
            'file': 'smb://nas/films/trip.mp4',
            'filetype': 'file',
            'label': 'trip.mp4',
            'type': 'unknown',
            'duration': 75,
          },
        ],
      }),
      'Player.Open' when (params['item'] as Map?)?['movieid'] == 404 => (
        200,
        {
          'id': request['id'],
          'jsonrpc': '2.0',
          'error': {'code': -32602, 'message': 'Invalid params.'},
        },
      ),
      'Player.PlayPause' => ok({'speed': 0}),
      _ => ok('OK'),
    };
  }
}

/// Matches [FakeKodi.lastCall].
Matcher rpc(String method, [Object? params = const <String, Object?>{}]) =>
    equals([method, params]);

void main() {
  late ServerHarness h;
  late FakeKodi kodi;

  setUp(() async {
    h = await ServerHarness.open();
    kodi = await FakeKodi.start();
    await h.add('kodi', 'kodi', kodi.server);
  });

  tearDown(() async {
    await kodi.server.close();
    await h.close();
  });

  String base() => 'http://127.0.0.1:${kodi.server.port}';

  test('now playing: item, position, length, volume and artwork through '
      '/image/ when Kodi has no password', () async {
    final state = await h.call('media.state', {'id': 'kodi'});
    expect(state['backend'], 'kodi');
    expect(state['features'], contains('playUrl'));
    expect(state['nowPlaying'], {
      'state': 'playing',
      'title': 'Pilot',
      'artist': 'Space Show',
      'album': 'Season 1',
      'artUrl':
          '${base()}/image/${Uri.encodeComponent('image://smb%3a%2f%2fnas%2ftv%2fpilot.jpg/')}',
      'positionMs': 61500,
      'durationMs': 3723000,
      'volume': 80,
      'muted': false,
      'source': 'smb://nas/tv/pilot.mkv',
    });
    final asked = {for (final (m, p) in kodi.calls) m: p};
    expect(asked['Player.GetItem']!['playerid'], 1);
    expect(
      asked['Player.GetProperties']!['properties'],
      containsAll(['time', 'totaltime', 'speed']),
    );
  });

  test(
    'with a password: basic auth on every call, and no artwork link',
    () async {
      kodi.password = 'kodi-pass-3';
      await h.secret('kodi', 'password', 'kodi-pass-3');
      final state = await h.call('media.state', {'id': 'kodi'});
      expect(state['nowPlaying'], isNot(contains('artUrl')));
      expect(state['nowPlaying'], containsPair('title', 'Pilot'));
      await h.add('kodi', 'kodi', kodi.server, settings: {'username': 'kodi'});
      await h.call('media.control', {'id': 'kodi', 'action': 'pause'});
      expect(kodi.last.$1, 'Player.PlayPause');
    },
  );

  test('a Kodi that asks for a password, and a wrong one', () async {
    kodi.password = 'kodi-pass-3';
    await expectLater(
      h.call('media.state', {'id': 'kodi'}),
      throwsA(isA<ApiError>().having((e) => e.type, 'type', 'needs_user')),
    );
    await h.secret('kodi', 'password', 'not-it-4');
    await expectLater(
      h.call('media.state', {'id': 'kodi'}),
      throwsA(
        isA<ApiError>()
            .having((e) => e.type, 'type', 'unavailable')
            .having((e) => e.message, 'message', isNot(contains('not-it'))),
      ),
    );
  });

  test('nothing playing is idle, with the volume', () async {
    kodi.playing = false;
    final state = await h.call('media.state', {'id': 'kodi'});
    expect(state['nowPlaying'], {
      'state': 'idle',
      'volume': 80,
      'muted': false,
    });
    await expectLater(
      h.call('media.control', {'id': 'kodi', 'action': 'pause'}),
      throwsA(isA<ApiError>().having((e) => e.type, 'type', 'unavailable')),
    );
  });

  test('every transport action and seek go to the active player', () async {
    for (final (action, method, params) in [
      ('play', 'Player.PlayPause', {'playerid': 1, 'play': true}),
      ('pause', 'Player.PlayPause', {'playerid': 1, 'play': false}),
      ('toggle', 'Player.PlayPause', {'playerid': 1, 'play': 'toggle'}),
      ('stop', 'Player.Stop', {'playerid': 1}),
      ('next', 'Player.GoTo', {'playerid': 1, 'to': 'next'}),
      ('previous', 'Player.GoTo', {'playerid': 1, 'to': 'previous'}),
    ]) {
      await h.call('media.control', {'id': 'kodi', 'action': action});
      expect(kodi.lastCall, rpc(method, params), reason: action);
    }
    await h.call('media.control', {
      'id': 'kodi',
      'action': 'seek',
      'positionMs': 3725250,
    });
    expect(
      kodi.lastCall,
      rpc('Player.Seek', {
        'playerid': 1,
        'value': {
          'time': {'hours': 1, 'minutes': 2, 'seconds': 5, 'milliseconds': 250},
        },
      }),
    );
  });

  test('volume and mute', () async {
    await h.call('media.volume', {'id': 'kodi', 'level': 42, 'muted': true});
    expect(
      [
        for (final (m, p) in kodi.calls.sublist(kodi.calls.length - 2)) [m, p],
      ],
      [
        [
          'Application.SetVolume',
          {'volume': 42},
        ],
        [
          'Application.SetMute',
          {'mute': true},
        ],
      ],
    );
  });

  test('players: Kodi itself', () async {
    final result = await h.call('media.players', {'id': 'kodi'});
    expect(result['players'], [
      {'id': 'kodi', 'name': 'kodi', 'product': 'Kodi', 'state': 'playing'},
    ]);
  });

  test('browse: the top, films, shows to episodes, albums to songs, and '
      'files', () async {
    final top = await h.call('media.browse', {'id': 'kodi'});
    expect(
      [for (final i in top['items'] as List) i['id']],
      ['movies', 'tvshows', 'albums', 'sources:video', 'sources:music'],
    );
    expect(kodi.calls, isEmpty, reason: 'the top is fixed');

    Future<List<Map>> items(String parent) async => [
      for (final i
          in (await h.call('media.browse', {
                'id': 'kodi',
                'parent': parent,
              }))['items']
              as List)
        i as Map,
    ];

    expect(await items('movies'), [
      {
        'id': 'movie:12',
        'title': 'Big Buck Bunny',
        'kind': 'movie',
        'subtitle': '2008',
        'artUrl':
            '${base()}/image/${Uri.encodeComponent('image://bunny.jpg/')}',
        'playable': true,
        'browsable': false,
        'durationMs': 596000,
      },
    ]);
    expect(kodi.last.$1, 'VideoLibrary.GetMovies');
    expect((await items('tvshows')).single['id'], 'tvshow:3');
    expect((await items('tvshow:3')).single['id'], 'season:3:1');
    expect(kodi.last.$2['tvshowid'], 3);
    final episodes = await items('season:3:1');
    expect(episodes.single, containsPair('id', 'episode:5'));
    expect(episodes.single, containsPair('subtitle', 'Space Show S1E1'));
    expect(
      kodi.lastCall,
      rpc('VideoLibrary.GetEpisodes', {
        'tvshowid': 3,
        'season': 1,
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
    final albums = await items('albums');
    expect(albums.single, containsPair('playable', true));
    expect(albums.single, containsPair('browsable', true));
    expect(albums.single, containsPair('subtitle', 'The Band'));
    expect((await items('album:7')).single['id'], 'song:9');
    expect(kodi.last.$2['filter'], {'albumid': 7});
    final sources = await items('sources:video');
    expect(sources.single['id'], 'dir:video:smb://nas/films/');
    expect(kodi.lastCall, rpc('Files.GetSources', {'media': 'video'}));
    final files = await items('dir:video:smb://nas/films/');
    expect(kodi.last.$2['directory'], 'smb://nas/films/');
    expect(
      [for (final f in files) (f['id'], f['playable'], f['browsable'])],
      [
        ('dir:video:smb://nas/films/old/', false, true),
        ('file:smb://nas/films/trip.mp4', true, false),
      ],
    );
    await expectLater(
      h.call('media.browse', {'id': 'kodi', 'parent': 'tvshow:x'}),
      throwsA(isA<ApiError>().having((e) => e.type, 'type', 'invalid')),
    );
  });

  test(
    'search: films, shows, albums and songs whose names contain it',
    () async {
      final found = await h.call('media.browse', {
        'id': 'kodi',
        'query': 'bun',
      });
      expect(
        [for (final i in found['items'] as List) i['id']],
        ['movie:12', 'tvshow:3', 'album:7', 'song:9'],
      );
      final filters = {
        for (final (m, p) in kodi.calls) m: (p['filter'] as Map)['field'],
      };
      expect(filters, {
        'AudioLibrary.GetSongs': 'title',
        'VideoLibrary.GetMovies': 'title',
        'VideoLibrary.GetTVShows': 'title',
        'AudioLibrary.GetAlbums': 'album',
      });
      for (final (_, p) in kodi.calls) {
        expect((p['filter'] as Map)['operator'], 'contains');
        expect((p['filter'] as Map)['value'], 'bun');
      }
    },
  );

  test('play an item: Player.Open with its library id or file', () async {
    for (final (item, open) in [
      ('movie:12', {'movieid': 12}),
      ('episode:5', {'episodeid': 5}),
      ('song:9', {'songid': 9}),
      ('album:7', {'albumid': 7}),
      ('file:smb://nas/films/trip.mp4', {'file': 'smb://nas/films/trip.mp4'}),
    ]) {
      await h.call('media.play', {'id': 'kodi', 'item': item});
      expect(kodi.lastCall, rpc('Player.Open', {'item': open}), reason: item);
    }
    for (final bad in ['movie:x', 'tvshow:3', 'nothing', 'file:a\nb']) {
      await expectLater(
        h.call('media.play', {'id': 'kodi', 'item': bad}),
        throwsA(isA<ApiError>().having((e) => e.type, 'type', 'invalid')),
        reason: bad,
      );
    }
  });

  test('a JSON-RPC error fails the command with its message', () async {
    await expectLater(
      h.call('media.play', {'id': 'kodi', 'item': 'movie:404'}),
      throwsA(
        isA<ApiError>()
            .having((e) => e.type, 'type', 'unavailable')
            .having((e) => e.message, 'message', contains('Invalid params.')),
      ),
    );
  });

  test('cast a link: Player.Open with the file', () async {
    await h.call('cast.play', {
      'id': 'kodi',
      'url': 'https://example.org/clip.mp4',
      'mime': 'video/mp4',
    });
    expect(
      kodi.lastCall,
      rpc('Player.Open', {
        'item': {'file': 'https://example.org/clip.mp4'},
      }),
    );
  });

  group('the kodi driver as a plain HTTP manifest', () {
    Future<void> invoke(String capability, Map<String, Object?> params) =>
        h.core.devices.invoke('kodi', capability, params);

    test('the remote, keys, play and pause, stop, volume, mute and typed '
        'text', () async {
      await invoke('remote', {'value': 'Select'});
      expect(kodi.lastCall, rpc('Input.Select', <String, Object?>{}));
      await invoke('remote', {'value': 'Home'});
      expect(kodi.last.$1, 'Input.Home');
      await invoke('press_key', {'key': 'ContextMenu'});
      expect(kodi.last.$1, 'Input.ContextMenu');
      await invoke('back', {});
      expect(kodi.last.$1, 'Input.Back');
      await invoke('play_pause', {});
      expect(
        kodi.lastCall,
        rpc('Input.ExecuteAction', {'action': 'playpause'}),
      );
      await invoke('stop', {});
      expect(kodi.lastCall, rpc('Input.ExecuteAction', {'action': 'stop'}));
      await invoke('volume', {'value': 30});
      expect(kodi.lastCall, rpc('Application.SetVolume', {'volume': 30}));
      await invoke('volume_up', {});
      expect(
        kodi.lastCall,
        rpc('Application.SetVolume', {'volume': 'increment'}),
      );
      await invoke('mute', {'value': true});
      expect(kodi.lastCall, rpc('Application.SetMute', {'mute': true}));
      await invoke('type_text', {'text': 'नमस्ते Kodi'});
      expect(
        kodi.lastCall,
        rpc('Input.SendText', {'text': 'नमस्ते Kodi', 'done': true}),
      );
      await expectLater(
        invoke('remote', {'value': 'ok'}),
        throwsA(isA<ValidationException>()),
      );
    });

    test('the state poll reads volume and mute', () async {
      final device = await h.core.devices.refreshState('kodi');
      expect(device.state['volume'], 80);
      expect(device.state['muted'], false);
    });
  });
}
