import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:omniflow_engine/src/media/servers/plex_link.dart';
import 'package:test/test.dart';

import 'server_harness.dart';

const _token = 'plex-token-1';
const _serverId = 'srv0123456789abcdef';

/// A Plex Media Server on loopback. The JSON shapes are the ones Plex Media
/// Server answers with `Accept: application/json`, as the Plex Media Server
/// API reference (developer.plex.tv/pms) and python-plexapi's parsers
/// (`plexapi/server.py`, `client.py`, `video.py`) read them: lists of
/// `Directory`, `Metadata`, `Hub` and, for `/clients`, `Server` inside a
/// `MediaContainer`. Without that header it answers XML, which the
/// driver's sensors read.
class FakePlex {
  FakePlex(this.server);

  final FakeServer server;
  var playing = true;
  var hasSession = true;
  var token = _token;

  static Future<FakePlex> start() async {
    late FakePlex plex;
    final server = await FakeServer.start((s) => plex.answer(s));
    return plex = FakePlex(server);
  }

  Map<String, Object?> get session => {
    'ratingKey': '31',
    'key': '/library/metadata/31',
    'type': 'episode',
    'title': 'Pilot',
    'grandparentTitle': 'Space Show',
    'parentTitle': 'Season 1',
    'parentIndex': 1,
    'index': 1,
    'duration': 1800000,
    'viewOffset': 61000,
    'thumb': '/library/metadata/31/thumb/1700000000',
    'Player': {
      'address': '192.168.1.20',
      'machineIdentifier': 'tv-1',
      'product': 'Plex for Android (TV)',
      'state': playing ? 'playing' : 'paused',
      'title': 'Living Room TV',
      'local': true,
    },
  };

  Answer answer(Seen s) {
    if (s.header('X-Plex-Token') != token) return (401, null);
    final json = s.header('Accept') == 'application/json';
    if (!json) {
      // The XML the driver's sensors poll.
      return switch (s.path) {
        '/status/sessions' => (
          200,
          '<?xml version="1.0" encoding="UTF-8"?>\n<MediaContainer size="1">'
              '<Video title="Pilot" type="episode"><Player state="playing" '
              'title="Living Room TV"/></Video></MediaContainer>',
        ),
        '/identity' => (
          200,
          '<?xml version="1.0" encoding="UTF-8"?>\n<MediaContainer size="0" '
              'claimed="1" machineIdentifier="$_serverId" '
              'version="1.40.1.8227-c0dd5a73e"/>',
        ),
        _ => (404, null),
      };
    }
    if (s.path.startsWith('/player/playback/')) return (200, null);
    return switch (s.path) {
      '/identity' => (
        200,
        {
          'MediaContainer': {
            'size': 0,
            'claimed': true,
            'machineIdentifier': _serverId,
            'version': '1.40.1.8227-c0dd5a73e',
          },
        },
      ),
      '/library/sections' => (
        200,
        {
          'MediaContainer': {
            'size': 2,
            'Directory': [
              {'key': '1', 'title': 'Films', 'type': 'movie'},
              {'key': '2', 'title': 'Series', 'type': 'show'},
            ],
          },
        },
      ),
      '/library/sections/1/all' => (
        200,
        {
          'MediaContainer': {
            'size': 1,
            'Metadata': [
              {
                'ratingKey': '10',
                'key': '/library/metadata/10',
                'type': 'movie',
                'title': 'Big Buck Bunny',
                'year': 2008,
                'duration': 596000,
                'thumb': '/library/metadata/10/thumb/1600000000',
              },
            ],
          },
        },
      ),
      '/library/sections/2/all' => (
        200,
        {
          'MediaContainer': {
            'Metadata': [
              {
                'ratingKey': '20',
                'key': '/library/metadata/20/children',
                'type': 'show',
                'title': 'Space Show',
                'year': 2020,
              },
            ],
          },
        },
      ),
      '/library/metadata/20/children' => (
        200,
        {
          'MediaContainer': {
            'Metadata': [
              {
                'ratingKey': '30',
                'type': 'season',
                'title': 'Season 1',
                'parentTitle': 'Space Show',
              },
            ],
          },
        },
      ),
      '/library/metadata/30/children' => (
        200,
        {
          'MediaContainer': {
            'Metadata': [
              {
                'ratingKey': '31',
                'type': 'episode',
                'title': 'Pilot',
                'grandparentTitle': 'Space Show',
                'parentIndex': 1,
                'index': 1,
                'duration': 1800000,
              },
            ],
          },
        },
      ),
      '/library/metadata/10' => (
        200,
        {
          'MediaContainer': {
            'Metadata': [
              {'ratingKey': '10', 'type': 'movie', 'title': 'Big Buck Bunny'},
            ],
          },
        },
      ),
      '/library/metadata/40' => (
        200,
        {
          'MediaContainer': {
            'Metadata': [
              {'ratingKey': '40', 'type': 'track', 'title': 'Song'},
            ],
          },
        },
      ),
      '/hubs/search' => (
        200,
        {
          'MediaContainer': {
            'size': 2,
            'Hub': [
              {
                'title': 'Movies',
                'type': 'movie',
                'Metadata': [
                  {
                    'ratingKey': '10',
                    'type': 'movie',
                    'title': 'Big Buck Bunny',
                  },
                ],
              },
              {
                'title': 'Tracks',
                'type': 'track',
                'Metadata': [
                  {
                    'ratingKey': '40',
                    'type': 'track',
                    'title': 'Bunny Song',
                    'grandparentTitle': 'The Band',
                  },
                ],
              },
              {'title': 'Albums', 'type': 'album', 'size': 0},
            ],
          },
        },
      ),
      '/clients' => (
        200,
        {
          'MediaContainer': {
            'size': 2,
            'Server': [
              {
                'name': 'Living Room TV',
                'host': '192.168.1.20',
                'address': '192.168.1.20',
                'port': 32500,
                'machineIdentifier': 'tv-1',
                'version': '10.0',
                'protocol': 'plex',
                'product': 'Plex for Android (TV)',
                'deviceClass': 'stb',
                'protocolCapabilities': 'timeline,playback,navigation,mirror',
              },
              {
                'name': 'Kitchen Phone',
                'host': '192.168.1.30',
                'machineIdentifier': 'phone-2',
                'product': 'Plex for Android (Mobile)',
                'protocolCapabilities': 'timeline,playback,navigation',
              },
            ],
          },
        },
      ),
      '/status/sessions' => (
        200,
        {
          'MediaContainer': {
            'size': hasSession ? 1 : 0,
            'Metadata': [if (hasSession) session],
          },
        },
      ),
      _ => (404, null),
    };
  }
}

void main() {
  late ServerHarness h;
  late FakePlex plex;

  setUp(() async {
    h = await ServerHarness.open();
    plex = await FakePlex.start();
    await h.add('plex', 'plex_server', plex.server);
    await h.secret('plex', 'token', _token);
  });

  tearDown(() async {
    await plex.server.close();
    await h.close();
  });

  test('every call carries the token, a client id and asks for JSON', () async {
    await h.call('media.browse', {'id': 'plex'});
    final sent = plex.server.seen.single;
    expect(sent.header('X-Plex-Token'), _token);
    expect(sent.header('Accept'), 'application/json');
    expect(sent.header('X-Plex-Product'), 'OmniFlow');
    final clientId = sent.header('X-Plex-Client-Identifier');
    expect(clientId, matches(RegExp(r'^[0-9a-f]{32}$')));
    await h.call('media.browse', {'id': 'plex'});
    expect(plex.server.seen.last.header('X-Plex-Client-Identifier'), clientId);
  });

  test('browse: libraries, then films, shows, seasons and episodes', () async {
    final top = await h.call('media.browse', {'id': 'plex'});
    expect(top['items'], [
      {
        'id': 'section/1',
        'title': 'Films',
        'kind': 'library',
        'subtitle': 'Films',
        'playable': false,
        'browsable': true,
      },
      {
        'id': 'section/2',
        'title': 'Series',
        'kind': 'library',
        'subtitle': 'TV shows',
        'playable': false,
        'browsable': true,
      },
    ]);
    final films = await h.call('media.browse', {
      'id': 'plex',
      'parent': 'section/1',
    });
    expect(films['items'], [
      {
        'id': '10',
        'title': 'Big Buck Bunny',
        'kind': 'movie',
        'subtitle': '2008',
        'playable': true,
        'browsable': false,
        'durationMs': 596000,
      },
    ]);
    expect(
      (films['items'] as List).single,
      isNot(contains('artUrl')),
      reason: 'Plex artwork needs the token, which no link may carry',
    );
    final shows = await h.call('media.browse', {
      'id': 'plex',
      'parent': 'section/2',
    });
    expect((shows['items'] as List).single, containsPair('browsable', true));
    final seasons = await h.call('media.browse', {
      'id': 'plex',
      'parent': '20',
    });
    expect((seasons['items'] as List).single, containsPair('kind', 'season'));
    final episodes = await h.call('media.browse', {
      'id': 'plex',
      'parent': '30',
    });
    expect((episodes['items'] as List).single, {
      'id': '31',
      'title': 'Pilot',
      'kind': 'episode',
      'subtitle': 'Space Show S1E1',
      'playable': true,
      'browsable': false,
      'durationMs': 1800000,
    });
    expect(plex.server.to('/library/metadata/30/children'), hasLength(1));
  });

  test('a parent that is not a Plex key is refused before any call', () async {
    await expectLater(
      h.call('media.browse', {'id': 'plex', 'parent': '../../status'}),
      throwsA(isA<ApiError>().having((e) => e.type, 'type', 'invalid')),
    );
    expect(plex.server.seen, isEmpty);
  });

  test('search goes to /hubs/search and lists every hub', () async {
    final found = await h.call('media.browse', {
      'id': 'plex',
      'query': 'bunny',
    });
    expect(plex.server.to('/hubs/search').single.query['query'], 'bunny');
    expect([for (final i in found['items'] as List) i['id']], ['10', '40']);
    expect((found['items'] as List).last, containsPair('subtitle', 'The Band'));
  });

  test('players: the clients, with the state of the one playing', () async {
    final result = await h.call('media.players', {'id': 'plex'});
    expect(result['players'], [
      {
        'id': 'tv-1',
        'name': 'Living Room TV',
        'product': 'Plex for Android (TV)',
        'state': 'playing',
      },
      {
        'id': 'phone-2',
        'name': 'Kitchen Phone',
        'product': 'Plex for Android (Mobile)',
      },
    ]);
  });

  test('play on a player: playMedia through the server, aimed at it', () async {
    await h.call('media.play', {'id': 'plex', 'item': '10', 'player': 'tv-1'});
    final play = plex.server.to('/player/playback/playMedia').single;
    expect(play.header('X-Plex-Target-Client-Identifier'), 'tv-1');
    expect(play.header('X-Plex-Token'), _token);
    expect(play.query, {
      'key': '/library/metadata/10',
      'machineIdentifier': _serverId,
      'address': '127.0.0.1',
      'port': '${plex.server.port}',
      'protocol': 'http',
      'offset': '0',
      'type': 'video',
      'commandID': isNotEmpty,
    });
    await h.call('media.play', {'id': 'plex', 'item': '40', 'player': 'tv-1'});
    final song = plex.server.to('/player/playback/playMedia').last;
    expect(song.query['type'], 'music');
    expect(
      int.parse(song.query['commandID']!),
      greaterThan(int.parse(play.query['commandID']!)),
    );
    expect(plex.server.to('/identity'), hasLength(1), reason: 'kept');
  });

  test('every transport action, seek and volume', () async {
    for (final (action, path) in [
      ('play', 'play'),
      ('pause', 'pause'),
      ('stop', 'stop'),
      ('next', 'skipNext'),
      ('previous', 'skipPrevious'),
    ]) {
      await h.call('media.control', {
        'id': 'plex',
        'action': action,
        'player': 'tv-1',
      });
      final sent = plex.server.seen.last;
      expect(sent.path, '/player/playback/$path', reason: action);
      expect(sent.header('X-Plex-Target-Client-Identifier'), 'tv-1');
      expect(sent.query['type'], 'video');
    }
    await h.call('media.control', {
      'id': 'plex',
      'action': 'toggle',
      'player': 'tv-1',
    });
    expect(plex.server.seen.last.path, '/player/playback/pause');
    plex.playing = false;
    await h.call('media.control', {
      'id': 'plex',
      'action': 'toggle',
      'player': 'tv-1',
    });
    expect(plex.server.seen.last.path, '/player/playback/play');
    await h.call('media.control', {
      'id': 'plex',
      'action': 'seek',
      'positionMs': 125000,
      'player': 'tv-1',
    });
    expect(plex.server.seen.last.path, '/player/playback/seekTo');
    expect(plex.server.seen.last.query['offset'], '125000');
    await h.call('media.volume', {'id': 'plex', 'level': 40, 'player': 'tv-1'});
    expect(plex.server.seen.last.path, '/player/playback/setParameters');
    expect(plex.server.seen.last.query['volume'], '40');
    await expectLater(
      h.call('media.volume', {'id': 'plex', 'muted': true, 'player': 'tv-1'}),
      throwsA(isA<ApiError>().having((e) => e.type, 'type', 'invalid')),
    );
  });

  test('with no player named, the one playing is used, and two idle ones '
      'ask the user to choose', () async {
    await h.call('media.control', {'id': 'plex', 'action': 'pause'});
    expect(
      plex.server.seen.last.header('X-Plex-Target-Client-Identifier'),
      'tv-1',
    );
    plex.hasSession = false;
    await expectLater(
      h.call('media.control', {'id': 'plex', 'action': 'pause'}),
      throwsA(
        isA<ApiError>().having(
          (e) => e.message,
          'message',
          'choose a player: Living Room TV, Kitchen Phone',
        ),
      ),
    );
  });

  test('now playing on a player: title, show, season, position, length, and '
      'no artwork link', () async {
    final state = await h.call('media.state', {'id': 'plex', 'player': 'tv-1'});
    expect(state['backend'], 'plex');
    expect(state['features'], [
      'nowPlaying',
      'control',
      'seek',
      'volume',
      'browse',
      'playItem',
      'players',
    ]);
    expect(state['nowPlaying'], {
      'state': 'playing',
      'title': 'Pilot',
      'artist': 'Space Show',
      'album': 'Season 1',
      'app': 'Plex for Android (TV)',
      'positionMs': 61000,
      'durationMs': 1800000,
      'player': 'tv-1',
    });
    final idle = await h.call('media.state', {
      'id': 'plex',
      'player': 'phone-2',
    });
    expect(idle['nowPlaying'], {'state': 'idle', 'player': 'phone-2'});
  });

  test('no token asks the user to link, and a refused one never shows the '
      'token', () async {
    await h.secrets.delete(deviceSecretKey('plex', 'token'));
    await expectLater(
      h.call('media.players', {'id': 'plex'}),
      throwsA(isA<ApiError>().having((e) => e.type, 'type', 'needs_user')),
    );
    await h.secret('plex', 'token', 'stale-token-9');
    await expectLater(
      h.call('media.players', {'id': 'plex'}),
      throwsA(
        isA<ApiError>()
            .having((e) => e.type, 'type', 'unavailable')
            .having((e) => e.message, 'message', contains('Plex token'))
            .having((e) => e.message, 'message', isNot(contains('stale'))),
      ),
    );
  });

  test('a player id that could break a header is refused', () async {
    await expectLater(
      h.call('media.control', {
        'id': 'plex',
        'action': 'play',
        'player': 'tv\r\nX-Evil: 1',
      }),
      throwsA(isA<ApiError>().having((e) => e.type, 'type', 'invalid')),
    );
  });

  test('the driver sensors read the XML sessions and identity', () async {
    final device = await h.core.devices.refreshState('plex');
    expect(device.state['MediaContainer_size'], 1);
    expect(device.state['MediaContainer_version'], '1.40.1.8227-c0dd5a73e');
    expect(
      plex.server.to('/status/sessions').single.header('X-Plex-Token'),
      _token,
    );
  });

  group('plex.link', () {
    late FakeServer plexTv;
    late PlexLinkCommands link;
    var approved = false;
    final clientIds = <String?>[];

    setUp(() async {
      approved = false;
      clientIds.clear();
      // The plex.tv PIN API as "Authenticating with Plex" documents it:
      // POST /api/v2/pins (strong=true) answers 201 with id, code and
      // expiresAt, and GET /api/v2/pins/{id} answers authToken null until
      // the user approves, then the token.
      plexTv = await FakeServer.start((s) {
        clientIds.add(s.header('X-Plex-Client-Identifier'));
        if (s.method == 'POST' && s.path == '/api/v2/pins') {
          if (s.query['strong'] != 'true') return (400, null);
          return (
            201,
            {
              'id': 4242,
              'code': 'pincode0123456789abcdefgh',
              'product': 'OmniFlow',
              'trusted': false,
              'clientIdentifier': s.header('X-Plex-Client-Identifier'),
              'expiresIn': 1800,
              'createdAt': '2026-12-03T10:00:00Z',
              'expiresAt': DateTime.now()
                  .toUtc()
                  .add(const Duration(minutes: 30))
                  .toIso8601String(),
              'authToken': null,
            },
          );
        }
        if (s.method == 'GET' && s.path == '/api/v2/pins/4242') {
          if (s.query['code'] != 'pincode0123456789abcdefgh') {
            return (404, null);
          }
          return (
            200,
            {'id': 4242, 'authToken': approved ? 'linked-token-7' : null},
          );
        }
        return (404, null);
      });
      link = PlexLinkCommands(h.core, plexTv: plexTv.base);
      await h.secrets.delete(deviceSecretKey('plex', 'token'));
    });

    tearDown(() => plexTv.close());

    test('start gives a code and a sign-in link, finish stores the token '
        'and returns none', () async {
      final started = await link.start({'id': 'plex'});
      expect(started['code'], 'pincode0123456789abcdefgh');
      final url = started['linkUrl'] as String;
      expect(url, startsWith('https://app.plex.tv/auth#?clientID='));
      expect(url, contains('code=pincode0123456789abcdefgh'));
      expect(
        DateTime.parse(started['expires'] as String).isAfter(DateTime.now()),
        isTrue,
      );
      await expectLater(
        link.finish({'id': 'plex'}),
        throwsA(isA<ApiError>().having((e) => e.type, 'type', 'needs_user')),
      );
      approved = true;
      final finished = await link.finish({'id': 'plex'});
      expect(finished, {'id': 'plex', 'linked': true});
      expect(finished.toString(), isNot(contains('linked-token-7')));
      expect(
        await h.secrets.read(deviceSecretKey('plex', 'token')),
        'linked-token-7',
      );
      expect(clientIds.toSet(), hasLength(1), reason: 'one client id');
      expect(url, contains('clientID=${clientIds.first}'));
      // The linked token now reaches the server.
      plex.token = 'linked-token-7';
      final top = await h.call('media.browse', {'id': 'plex'});
      expect(top['items'], hasLength(2));
      await expectLater(
        link.finish({'id': 'plex'}),
        throwsA(isA<ApiError>().having((e) => e.type, 'type', 'invalid')),
        reason: 'the link is used up',
      );
    });

    test('finish with no link started, and an expired code', () async {
      await expectLater(
        link.finish({'id': 'plex'}),
        throwsA(isA<ApiError>().having((e) => e.type, 'type', 'invalid')),
      );
      await link.start({'id': 'plex'});
      plexTv.route = (s) => (404, null);
      await expectLater(
        link.finish({'id': 'plex'}),
        throwsA(isA<ApiError>().having((e) => e.type, 'type', 'timeout')),
      );
    });

    test('only a Plex server links', () async {
      final other = await FakeServer.start((s) => (200, null));
      addTearDown(other.close);
      await h.add('kodi', 'kodi', other);
      await expectLater(
        link.start({'id': 'kodi'}),
        throwsA(isA<ApiError>().having((e) => e.type, 'type', 'invalid')),
      );
    });
  });
}
