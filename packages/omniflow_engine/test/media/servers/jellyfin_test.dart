import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:omniflow_engine/src/media/servers/server_http.dart';
import 'package:test/test.dart';

import 'server_harness.dart';

const _key = 'jf-key-1';

/// A Jellyfin server on loopback, with the shapes of the Jellyfin OpenAPI
/// document (api.jellyfin.org): `SessionInfoDto` from `/Sessions` with
/// `PlayState` and `NowPlayingItem`, `BaseItemDtoQueryResult` (`Items`)
/// from `/Users/{id}/Views` and `/Items`, `UserDto` from `/Users`, and 204
/// with no body for the session commands.
class FakeJellyfin {
  FakeJellyfin(this.server, this.ownDeviceId);

  final FakeServer server;
  final String ownDeviceId;

  static Future<FakeJellyfin> start(String ownDeviceId) async {
    late FakeJellyfin jf;
    final server = await FakeServer.start((s) => jf.answer(s));
    return jf = FakeJellyfin(server, ownDeviceId);
  }

  static const episode = {
    'Id': 'ep1',
    'Name': 'Pilot',
    'Type': 'Episode',
    'SeriesName': 'Space Show',
    'SeasonName': 'Season 1',
    'RunTimeTicks': 18000000000,
    'ImageTags': {'Primary': 'eptag'},
    'IsFolder': false,
  };

  List<Map<String, Object?>> get sessions => [
    {
      'Id': 'own',
      'DeviceId': ownDeviceId,
      'DeviceName': 'OmniFlow',
      'Client': 'OmniFlow',
      'SupportsRemoteControl': true,
    },
    {
      'Id': 'sess-tv',
      'UserId': 'user1',
      'Client': 'Jellyfin Android TV',
      'DeviceName': 'Living Room TV',
      'DeviceId': 'tv-device',
      'SupportsRemoteControl': true,
      'SupportsMediaControl': true,
      'PlayState': {
        'PositionTicks': 612340000,
        'CanSeek': true,
        'IsPaused': false,
        'IsMuted': false,
        'VolumeLevel': 70,
      },
      'NowPlayingItem': episode,
    },
    {
      'Id': 'sess-web',
      'Client': 'Jellyfin Web',
      'DeviceName': 'Laptop',
      'DeviceId': 'web-device',
      'SupportsRemoteControl': true,
      'PlayState': {'CanSeek': false, 'IsPaused': false},
    },
    {
      'Id': 'sess-dlna',
      'Client': 'DLNA',
      'DeviceName': 'Old Speaker',
      'SupportsRemoteControl': false,
    },
  ];

  Answer answer(Seen s) {
    if (s.path == '/System/Info/Public') {
      return (
        200,
        {
          'LocalAddress': 'http://192.168.1.5:8096',
          'ServerName': 'Home Jellyfin',
          'Version': '10.9.11',
          'ProductName': 'Jellyfin Server',
          'Id': 'f00dfeed',
          'StartupWizardCompleted': true,
        },
      );
    }
    final auth = s.header('Authorization') ?? '';
    if (!auth.startsWith('MediaBrowser ') || !auth.contains('Token="$_key"')) {
      return (401, null);
    }
    if (s.method == 'POST' && s.path.startsWith('/Sessions/')) {
      return (204, null);
    }
    return switch (s.path) {
      '/Sessions' => (200, sessions),
      '/Users' => (
        200,
        [
          {
            'Name': 'jash',
            'Id': 'user1',
            'Policy': {'IsAdministrator': true},
          },
          {'Name': 'guest', 'Id': 'user2'},
        ],
      ),
      '/Users/user1/Views' || '/Users/user2/Views' => (
        200,
        {
          'Items': [
            {
              'Id': 'lib-movies',
              'Name': 'Movies',
              'Type': 'CollectionFolder',
              'CollectionType': 'movies',
              'IsFolder': true,
              'ImageTags': {'Primary': 'libtag'},
            },
          ],
          'TotalRecordCount': 1,
          'StartIndex': 0,
        },
      ),
      '/Items' when s.query['searchTerm'] != null => (
        200,
        {
          'Items': [
            {
              'Id': 'mov1',
              'Name': 'Big Buck Bunny',
              'Type': 'Movie',
              'IsFolder': false,
              'ProductionYear': 2008,
            },
            {
              'Id': 'ep2',
              'Name': 'Second',
              'Type': 'Episode',
              'SeriesName': 'Space Show',
              'ParentIndexNumber': 1,
              'IndexNumber': 2,
              'IsFolder': false,
            },
          ],
          'TotalRecordCount': 2,
        },
      ),
      '/Items' when s.query['ParentId'] == 'lib-movies' => (
        200,
        {
          'Items': [
            {
              'Id': 'mov1',
              'Name': 'Big Buck Bunny',
              'Type': 'Movie',
              'IsFolder': false,
              'ProductionYear': 2008,
              'RunTimeTicks': 5960000000,
              'ImageTags': {'Primary': 'tag1'},
            },
          ],
          'TotalRecordCount': 1,
        },
      ),
      _ => (404, null),
    };
  }
}

void main() {
  late ServerHarness h;
  late FakeJellyfin jf;
  late String clientId;

  setUp(() async {
    h = await ServerHarness.open();
    clientId = await mediaClientId(h.secrets);
    jf = await FakeJellyfin.start(clientId);
    await h.add('jf', 'jellyfin_server', jf.server);
    await h.secret('jf', 'apiKey', _key);
  });

  tearDown(() async {
    await jf.server.close();
    await h.close();
  });

  String base() => 'http://127.0.0.1:${jf.server.port}';

  test(
    'the MediaBrowser header names OmniFlow, its device id and the key',
    () async {
      await h.call('media.players', {'id': 'jf'});
      final auth = jf.server.seen.single.header('Authorization')!;
      expect(
        auth,
        startsWith('MediaBrowser Client="OmniFlow", Device="OmniFlow", '),
      );
      expect(auth, contains('DeviceId="$clientId"'));
      expect(auth, contains('Version="'));
      expect(auth, endsWith('Token="$_key"'));
    },
  );

  test(
    'players: sessions that take remote control, not OmniFlow itself',
    () async {
      final result = await h.call('media.players', {'id': 'jf'});
      expect(result['players'], [
        {
          'id': 'sess-tv',
          'name': 'Living Room TV',
          'product': 'Jellyfin Android TV',
          'state': 'playing',
        },
        {
          'id': 'sess-web',
          'name': 'Laptop',
          'product': 'Jellyfin Web',
          'state': 'idle',
        },
      ]);
    },
  );

  test('browse: the first user\'s views, then a library, with key-free '
      'artwork links', () async {
    final top = await h.call('media.browse', {'id': 'jf'});
    expect(jf.server.to('/Users'), hasLength(1));
    expect(top['items'], [
      {
        'id': 'lib-movies',
        'title': 'Movies',
        'kind': 'library',
        'artUrl':
            '${base()}/Items/lib-movies/Images/Primary?tag=libtag&maxHeight=400',
        'playable': false,
        'browsable': true,
      },
    ]);
    final films = await h.call('media.browse', {
      'id': 'jf',
      'parent': 'lib-movies',
    });
    final sent = jf.server.to('/Items').single;
    expect(sent.query['ParentId'], 'lib-movies');
    expect(sent.query['userId'], 'user1');
    expect(films['items'], [
      {
        'id': 'mov1',
        'title': 'Big Buck Bunny',
        'kind': 'movie',
        'subtitle': '2008',
        'artUrl': '${base()}/Items/mov1/Images/Primary?tag=tag1&maxHeight=400',
        'playable': true,
        'browsable': false,
        'durationMs': 596000,
      },
    ]);
    for (final i in [...top['items'] as List, ...films['items'] as List]) {
      expect('${(i as Map)['artUrl']}', isNot(contains(_key)));
    }
    await h.call('media.browse', {'id': 'jf'});
    expect(jf.server.to('/Users'), hasLength(1), reason: 'the user is kept');
  });

  test('the userId setting is used when set', () async {
    await h.add(
      'jf',
      'jellyfin_server',
      jf.server,
      settings: {'userId': 'user2'},
    );
    await h.call('media.browse', {'id': 'jf'});
    expect(jf.server.to('/Users'), isEmpty);
    expect(jf.server.to('/Users/user2/Views'), hasLength(1));
  });

  test('search: searchTerm, recursive, for the user', () async {
    final found = await h.call('media.browse', {'id': 'jf', 'query': 'bunny'});
    final sent = jf.server.to('/Items').single;
    expect(sent.query['searchTerm'], 'bunny');
    expect(sent.query['Recursive'], 'true');
    expect(sent.query['userId'], 'user1');
    expect(
      (found['items'] as List).last,
      containsPair('subtitle', 'Space Show S1E2'),
    );
  });

  test('play on a session: PlayNow with the item', () async {
    await h.call('media.play', {
      'id': 'jf',
      'item': 'mov1',
      'player': 'sess-web',
    });
    final sent = jf.server.seen.last;
    expect(sent.method, 'POST');
    expect(sent.path, '/Sessions/sess-web/Playing');
    expect(sent.query, {'playCommand': 'PlayNow', 'itemIds': 'mov1'});
  });

  test('every transport action, seek in ticks, volume and mute', () async {
    for (final (action, command) in [
      ('play', 'Unpause'),
      ('pause', 'Pause'),
      ('toggle', 'PlayPause'),
      ('stop', 'Stop'),
      ('next', 'NextTrack'),
      ('previous', 'PreviousTrack'),
    ]) {
      await h.call('media.control', {
        'id': 'jf',
        'action': action,
        'player': 'sess-tv',
      });
      expect(jf.server.seen.last.path, '/Sessions/sess-tv/Playing/$command');
      expect(jf.server.seen.last.method, 'POST');
    }
    await h.call('media.control', {
      'id': 'jf',
      'action': 'seek',
      'positionMs': 90500,
      'player': 'sess-tv',
    });
    expect(jf.server.seen.last.path, '/Sessions/sess-tv/Playing/Seek');
    expect(jf.server.seen.last.query['seekPositionTicks'], '905000000');
    await h.call('media.volume', {
      'id': 'jf',
      'level': 35,
      'muted': true,
      'player': 'sess-tv',
    });
    final commands = jf.server.to('/Sessions/sess-tv/Command');
    expect(
      [for (final c in commands) c.json],
      [
        {
          'Name': 'SetVolume',
          'Arguments': {'Volume': '35'},
        },
        {'Name': 'Mute'},
      ],
    );
    await h.call('media.volume', {
      'id': 'jf',
      'muted': false,
      'player': 'sess-tv',
    });
    expect(jf.server.seen.last.json, {'Name': 'Unmute'});
  });

  test('with no player named, the one playing is used', () async {
    await h.call('media.control', {'id': 'jf', 'action': 'pause'});
    expect(jf.server.seen.last.path, '/Sessions/sess-tv/Playing/Pause');
  });

  test('now playing: ticks become milliseconds, with artwork, volume and '
      'the session', () async {
    final state = await h.call('media.state', {
      'id': 'jf',
      'player': 'sess-tv',
    });
    expect(state['backend'], 'jellyfin');
    expect(state['nowPlaying'], {
      'state': 'playing',
      'title': 'Pilot',
      'artist': 'Space Show',
      'album': 'Season 1',
      'artUrl': '${base()}/Items/ep1/Images/Primary?tag=eptag&maxHeight=400',
      'app': 'Jellyfin Android TV',
      'positionMs': 61234,
      'durationMs': 1800000,
      'volume': 70,
      'muted': false,
      'player': 'sess-tv',
    });
    final idle = await h.call('media.state', {
      'id': 'jf',
      'player': 'sess-web',
    });
    expect(idle['nowPlaying'], {'state': 'idle', 'player': 'sess-web'});
  });

  test('no key asks for one, a refused one is named but not shown', () async {
    await h.secrets.delete(deviceSecretKey('jf', 'apiKey'));
    await expectLater(
      h.call('media.players', {'id': 'jf'}),
      throwsA(isA<ApiError>().having((e) => e.type, 'type', 'needs_user')),
    );
    await h.secret('jf', 'apiKey', 'wrong-key-5');
    await expectLater(
      h.call('media.players', {'id': 'jf'}),
      throwsA(
        isA<ApiError>()
            .having((e) => e.message, 'message', contains('Jellyfin API key'))
            .having((e) => e.message, 'message', isNot(contains('wrong-key'))),
      ),
    );
  });

  test('ids that are not Jellyfin ids are refused before any call', () async {
    for (final args in [
      {'id': 'jf', 'parent': '../Users'},
      {'id': 'jf', 'item': 'a/b', 'player': 'sess-tv'},
    ]) {
      final command = args.containsKey('item') ? 'media.play' : 'media.browse';
      await expectLater(
        h.call(command, args),
        throwsA(isA<ApiError>().having((e) => e.type, 'type', 'invalid')),
      );
    }
    expect(jf.server.seen.where((s) => s.path != '/Users'), isEmpty);
  });

  test('the driver sensors read the public system info', () async {
    final device = await h.core.devices.refreshState('jf');
    expect(device.state['ServerName'], 'Home Jellyfin');
    expect(device.state['Version'], '10.9.11');
    expect(
      jf.server.to('/System/Info/Public').single.header('Authorization'),
      isNull,
    );
  });
}
