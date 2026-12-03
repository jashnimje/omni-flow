import 'dart:io';
import 'dart:typed_data';

import 'package:omniflow_engine/src/api/api_error.dart';
import 'package:omniflow_engine/src/media/lan_media_server.dart';
import 'package:omniflow_engine/src/media/media_backend.dart';
import 'package:omniflow_engine/src/media/sonos/sonos_backend.dart';
import 'package:omniflow_engine/src/media/sonos/sonos_commands.dart';
import 'package:omniflow_engine/src/media/sonos/sonos_speaker.dart';
import 'package:omniflow_engine/src/media/sonos/speech_files.dart';
import 'package:test/test.dart';

import 'fake_sonos.dart';
import 'media_test_kit.dart';

/// Things by id, from a list.
class ListThings implements MediaThings {
  ListThings(this.targets);

  final List<MediaTarget> targets;

  @override
  Future<MediaTarget> target(String id) async =>
      targets.where((t) => t.id == id).firstOrNull ??
      (throw ApiError('not_found', 'no device $id'));

  @override
  Future<List<MediaTarget>> all() async => targets;
}

/// A fake speech that writes a short WAV, as `say` would.
class FakeSpeech implements SpeechFiles {
  final said = <String>[];

  @override
  Future<File?> synthesize(String text) async {
    said.add(text);
    final dir = await Directory.systemTemp.createTemp('fake_speech');
    return File('${dir.path}/announcement.wav')..writeAsBytesSync(wav(200));
  }
}

/// A PCM WAV of [ms] of silence at 22050 Hz, 16-bit mono.
Uint8List wav(int ms) {
  const rate = 22050;
  final samples = rate * ms ~/ 1000;
  final data = ByteData(44 + samples * 2);
  void tag(int at, String s) {
    for (var i = 0; i < 4; i++) {
      data.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  data.setUint32(4, 36 + samples * 2, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  data
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, rate, Endian.little)
    ..setUint32(28, rate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little);
  tag(36, 'data');
  data.setUint32(40, samples * 2, Endian.little);
  return data.buffer.asUint8List();
}

void main() {
  late FakeSonos kitchen; // leads the kitchen and dining group
  late FakeSonos dining; // plays with the kitchen
  late FakeSonos sub; // the kitchen's sub, invisible
  late FakeSonos study; // on its own, not added as a thing
  late List<MediaTarget> things;
  late SonosBackend backend;

  MediaTarget speaker(FakeSonos s, String id) => mediaTarget(
    'sonos_upnp',
    id: id,
    name: s.name,
    port: s.port,
    stableId: s.uuid,
  );

  setUp(() async {
    kitchen = await FakeSonos.start('RINCON_KITCHEN01400', 'Kitchen');
    dining = await FakeSonos.start('RINCON_DINING01400', 'Dining');
    sub = await FakeSonos.start('RINCON_SUB01400', 'Kitchen');
    study = await FakeSonos.start('RINCON_STUDY01400', 'Study');
    String topology() => zoneGroups([
      (kitchen.uuid, [(kitchen, false), (dining, false), (sub, true)]),
      (study.uuid, [(study, false)]),
    ]);
    for (final s in [kitchen, dining, sub, study]) {
      s.topology = topology;
    }
    things = [speaker(kitchen, 'kitchen'), speaker(dining, 'dining')];
    backend = SonosBackend(topologyFor: Duration.zero);
  });

  tearDown(() async {
    for (final s in [kitchen, dining, sub, study]) {
      await s.close();
    }
  });

  SonosCommands commands({MediaHost? host, SpeechFiles? speech}) =>
      SonosCommands(
        ListThings(things),
        backend,
        host: host,
        speech: speech,
        pollEvery: const Duration(milliseconds: 10),
        startWithin: const Duration(milliseconds: 500),
        capWithoutLength: const Duration(milliseconds: 400),
      );

  List<String> actions(FakeSonos s) => [
    for (final c in s.device.calls) c.action,
  ];

  test('the zone topology parses with coordinator and members', () {
    final groups = parseZoneGroups(kitchen.topology());
    expect(groups, hasLength(2));
    expect(groups.first.coordinator, 'RINCON_KITCHEN01400');
    expect(groups.first.leader!.name, 'Kitchen');
    expect(groups.first.member('RINCON_DINING01400')!.port, dining.port);
    expect(groups.first.member('RINCON_SUB01400')!.invisible, isTrue);
  });

  test(
    'sonos.groups lists the groups, matched to things by RINCON id',
    () async {
      final r = await commands().groups({'id': 'dining'});
      expect(r['group'], 'RINCON_KITCHEN01400:7');
      final groups = r['groups'] as List;
      expect(groups, hasLength(2));
      final first = groups.first as Map;
      expect(first['coordinator'], 'RINCON_KITCHEN01400');
      expect(first['name'], 'Kitchen');
      expect(first['members'], [
        {
          'uuid': 'RINCON_KITCHEN01400',
          'name': 'Kitchen',
          'host': '127.0.0.1',
          'thing': 'kitchen',
          'coordinator': true,
        },
        {
          'uuid': 'RINCON_DINING01400',
          'name': 'Dining',
          'host': '127.0.0.1',
          'thing': 'dining',
          'coordinator': false,
        },
      ]);
      expect(((groups.last as Map)['members'] as List).single, {
        'uuid': 'RINCON_STUDY01400',
        'name': 'Study',
        'host': '127.0.0.1',
        'coordinator': true,
      });
      expect(dining.device.calls.single.action, 'GetZoneGroupState');
    },
  );

  test(
    'sonos.join points the speaker at the coordinator of the target group',
    () async {
      things.add(speaker(study, 'study'));
      final r = await commands().join({'id': 'study', 'to': 'dining'});
      expect(r['coordinator'], 'RINCON_KITCHEN01400');
      final set = study.device.calls.singleWhere(
        (c) => c.action == 'SetAVTransportURI',
      );
      expect(set.args['CurrentURI'], 'x-rincon:RINCON_KITCHEN01400');
      expect(set.path, '/MediaRenderer/AVTransport/Control');
    },
  );

  test('sonos.join refuses a speaker joining itself', () async {
    await expectLater(
      commands().join({'id': 'dining', 'to': 'dining'}),
      throwsA(isA<ApiError>().having((e) => e.type, 'type', 'invalid')),
    );
  });

  test('sonos.leave makes the speaker a group of its own', () async {
    final r = await commands().leave({'id': 'dining'});
    expect(r['left'], isTrue);
    expect(actions(dining), ['BecomeCoordinatorOfStandaloneGroup']);
  });

  test('now playing on a grouped speaker reads its coordinator, with '
      'artwork made whole, and the speaker volume', () async {
    kitchen.device
      ..state = 'PLAYING'
      ..track = 2
      ..positionMs = 65000
      ..durationMs = 200000
      ..trackUri = 'x-sonos-spotify:spotify%3atrack%3a1'
      ..trackMetadata = didl(
        '<item id="-1" parentID="-1" restricted="true">'
        '<dc:title>Holocene</dc:title><dc:creator>Bon Iver</dc:creator>'
        '<upnp:album>Bon Iver</upnp:album>'
        '<upnp:albumArtURI>/getaa?s=1&amp;u=x-sonos-spotify</upnp:albumArtURI>'
        '<upnp:class>object.item.audioItem.musicTrack</upnp:class></item>',
      );
    dining.device
      ..volume = 17
      ..muted = false;
    final np = await backend.nowPlaying(things[1]);
    expect(np.state, 'playing');
    expect(np.title, 'Holocene');
    expect(np.artist, 'Bon Iver');
    expect(np.album, 'Bon Iver');
    expect(
      np.artUrl,
      'http://127.0.0.1:${kitchen.port}/getaa?s=1&u=x-sonos-spotify',
    );
    expect(np.positionMs, 65000);
    expect(np.durationMs, 200000);
    expect(np.volume, 17);
    expect(np.muted, isFalse);
    expect(actions(dining), contains('GetVolume'));
    expect(actions(dining), isNot(contains('GetPositionInfo')));
  });

  test('a radio stream shows what it says plays now', () async {
    kitchen.device.trackMetadata = didl(
      '<item id="-1" parentID="-1" restricted="true">'
      '<dc:title>x-sonosapi-stream:s1234</dc:title>'
      '<r:streamContent>Artist - Song</r:streamContent>'
      '<upnp:class>object.item</upnp:class></item>',
    );
    final np = await backend.nowPlaying(things[0]);
    expect(np.title, 'Artist - Song');
  });

  test(
    'seek and the keys go to the coordinator, volume to the speaker',
    () async {
      await backend.control(things[1], MediaAction.seek, positionMs: 90000);
      final seek = kitchen.device.calls.singleWhere((c) => c.action == 'Seek');
      expect(seek.args, {
        'InstanceID': '0',
        'Unit': 'REL_TIME',
        'Target': '0:01:30',
      });
      await backend.control(things[1], MediaAction.next);
      expect(actions(kitchen), contains('Next'));
      await backend.volume(things[1], level: 44, muted: true);
      expect(dining.device.volume, 44);
      expect(dining.device.muted, isTrue);
      expect(kitchen.device.volume, 20);
    },
  );

  test('the driver can seek now', () {
    final m = builtInDriver('sonos_upnp');
    final seek = m.capability('seek');
    expect(seek, isNotNull);
    expect(backend.serves(m), isTrue);
  });

  group('favourites and playlists', () {
    setUp(() {
      for (final s in [kitchen, dining]) {
        s
          ..favourites = [
            favourite(
              'FV:2/7',
              'Jazz radio',
              res: 'x-sonosapi-stream:s1234?sid=254&flags=8224&sn=0',
              resMd: didl(
                '<item id="F00092020s1234" parentID="L" restricted="true">'
                '<dc:title>Jazz radio</dc:title>'
                '<upnp:class>object.item.audioItem.audioBroadcast</upnp:class>'
                '<desc id="cdudn" nameSpace="urn:schemas-rinconnetworks-com:metadata-1-0/">'
                'SA_RINCON65031_</desc></item>',
              ),
            ),
            favourite(
              'FV:2/8',
              'Morning mix',
              res: 'x-rincon-cpcontainer:1006206cspotify%3aplaylist%3a1',
              resMd: didl(
                '<item id="1006206cspotify%3aplaylist%3a1" parentID="" '
                'restricted="true"><dc:title>Morning mix</dc:title>'
                '<upnp:class>object.container.playlistContainer</upnp:class>'
                '</item>',
              ),
            ),
          ]
          ..playlists = [playlist('SQ:3', 'Dinner')];
      }
    });

    test('browse shows the two lists, then their items', () async {
      final top = await backend.browse(things[0]);
      expect([for (final i in top) i.id], ['FV:2', 'SQ:']);
      final favourites = await backend.browse(things[0], parent: 'FV:2');
      expect(
        [for (final i in favourites) (i.id, i.title, i.kind)],
        [
          ('FV:2/7', 'Jazz radio', 'radio'),
          ('FV:2/8', 'Morning mix', 'favourite'),
        ],
      );
      expect(
        favourites.first.artUrl,
        'http://127.0.0.1:${kitchen.port}/getaa?s=1&u=x-sonos-spotify',
      );
      expect(favourites.first.subtitle, 'Radio station');
      final playlists = await backend.browse(things[0], parent: 'SQ:');
      expect(
        [for (final i in playlists) (i.id, i.kind)],
        [('SQ:3', 'playlist')],
      );
      final found = await backend.browse(things[0], query: 'din');
      expect([for (final i in found) i.id], ['SQ:3']);
      final browse = kitchen.device.calls.firstWhere(
        (c) => c.action == 'Browse',
      );
      expect(browse.path, '/MediaServer/ContentDirectory/Control');
      expect(browse.args['BrowseFlag'], 'BrowseDirectChildren');
    });

    test('a radio favourite plays with its link and metadata on the '
        'coordinator', () async {
      await backend.playItem(things[1], 'FV:2/7');
      final set = kitchen.device.calls.singleWhere(
        (c) => c.action == 'SetAVTransportURI',
      );
      expect(set.args['CurrentURI'], startsWith('x-sonosapi-stream:s1234'));
      expect(set.args['CurrentURIMetaData'], contains('<dc:title>Jazz radio'));
      expect(actions(kitchen).last, 'Play');
    });

    test(
      'a playlist favourite and a playlist replace the queue and play it',
      () async {
        await backend.playItem(things[0], 'FV:2/8');
        expect(kitchen.queue, [
          'x-rincon-cpcontainer:1006206cspotify%3aplaylist%3a1',
        ]);
        kitchen.device.calls.clear();
        await backend.playItem(things[0], 'SQ:3');
        expect(actions(kitchen), [
          'GetZoneGroupState',
          'Browse',
          'RemoveAllTracksFromQueue',
          'AddURIToQueue',
          'SetAVTransportURI',
          'Seek',
          'Play',
        ]);
        expect(kitchen.queue, ['file:///jffs/settings/savedqueues.rsq#3']);
        final set = kitchen.device.calls.singleWhere(
          (c) => c.action == 'SetAVTransportURI',
        );
        expect(set.args['CurrentURI'], 'x-rincon-queue:RINCON_KITCHEN01400#0');
      },
    );

    test('an item id outside the two lists is refused', () async {
      await expectLater(
        backend.playItem(things[0], 'A:ALBUM/x'),
        throwsA(isA<MediaUnsupportedException>()),
      );
    });
  });

  test(
    'a link plays on a group leader, and a grouped speaker is refused',
    () async {
      final song = CastMedia(
        url: Uri.parse('http://example.org/a.mp3'),
        mime: 'audio/mpeg',
        title: 'A',
      );
      kitchen.device.fetchLinks = false;
      await backend.playUrl(things[0], song);
      expect(kitchen.device.uri, 'http://example.org/a.mp3');
      await expectLater(
        backend.playUrl(things[1], song),
        throwsA(
          isA<MediaUnsupportedException>().having(
            (e) => e.message,
            'message',
            contains('plays with Kitchen'),
          ),
        ),
      );
      await expectLater(
        backend.playUrl(
          things[0],
          CastMedia(url: Uri.parse('http://x/a.jpg'), mime: 'image/jpeg'),
        ),
        throwsA(isA<MediaUnsupportedException>()),
      );
    },
  );

  group('announce', () {
    late LanMediaServer host;
    late File clip;

    setUp(() async {
      host = LanMediaServer();
      clip = File('${Directory.systemTemp.path}/sonos_chime.mp3')
        ..writeAsBytesSync([0x49, 0x44, 0x33, 1, 2, 3]);
      // What plays before: track 3 of the queue, at 1:05, playing.
      kitchen.device
        ..uri = 'x-rincon-queue:RINCON_KITCHEN01400#0'
        ..uriMetadata = ''
        ..trackUri = 'x-sonos-spotify:track3'
        ..track = 3
        ..positionMs = 65000
        ..state = 'PLAYING'
        ..volume = 25
        ..muted = true;
    });

    tearDown(() async {
      await host.close();
      if (clip.existsSync()) clip.deleteSync();
    });

    /// The clip plays for two polls of the transport state, then stops.
    void clipStopsAfterTwoPolls() {
      var polls = 0;
      kitchen.device.onCall = (call) {
        if (call.action == 'GetTransportInfo' &&
            kitchen.device.uri.startsWith('http://127.0.0.1') &&
            kitchen.device.state == 'PLAYING' &&
            ++polls > 2) {
          kitchen.device.state = 'STOPPED';
        }
      };
    }

    test('snapshots, plays the clip served to the speaker, then puts it all '
        'back', () async {
      clipStopsAfterTwoPolls();
      final r = await commands(host: host)
          .announce({'id': 'kitchen', 'path': clip.path, 'volume': 40});
      expect(r['played'], isTrue);
      expect(r['restored'], isTrue);
      // The speaker fetched the clip through the token link.
      expect(kitchen.device.fetched.single.$1, 200);
      expect(kitchen.device.fetched.single.$2, [0x49, 0x44, 0x33, 1, 2, 3]);
      final calls = kitchen.device.calls;
      final firstPlay = actions(kitchen).indexOf('Play');
      // The polls while the clip plays are left out.
      final sequence = [
        for (final (i, c) in calls.indexed)
          if (c.action != 'GetZoneGroupState' &&
              (i < firstPlay ||
                  !(c.action == 'GetTransportInfo' ||
                      c.action == 'GetPositionInfo')))
            c.action,
      ];
      expect(sequence, [
        'GetMediaInfo',
        'GetPositionInfo',
        'GetTransportInfo',
        'GetVolume',
        'GetMute',
        'SetVolume',
        'SetMute',
        'SetAVTransportURI',
        'Play',
        'SetVolume',
        'SetMute',
        'SetAVTransportURI',
        'Seek',
        'Seek',
        'Play',
      ]);
      final sets = calls.where((c) => c.action == 'SetAVTransportURI').toList();
      expect(sets.first.args['CurrentURI'], startsWith('http://127.0.0.1:'));
      expect(sets.first.args['CurrentURIMetaData'], contains('musicTrack'));
      expect(
        sets.last.args['CurrentURI'],
        'x-rincon-queue:RINCON_KITCHEN01400#0',
      );
      final seeks = calls.where((c) => c.action == 'Seek').toList();
      expect(seeks.first.args['Unit'], 'TRACK_NR');
      expect(seeks.first.args['Target'], '3');
      expect(seeks.last.args['Unit'], 'REL_TIME');
      expect(seeks.last.args['Target'], '0:01:05');
      final volumes = calls.where((c) => c.action == 'SetVolume').toList();
      expect(volumes.first.args['DesiredVolume'], '40');
      expect(volumes.last.args['DesiredVolume'], '25');
      expect(kitchen.device.volume, 25);
      expect(kitchen.device.muted, isTrue);
      expect(kitchen.device.state, 'PLAYING');
      expect(host.serving, 0, reason: 'the clip is no longer served');
    });

    test('a paused group is put back paused, with no Play', () async {
      kitchen.device.state = 'PAUSED_PLAYBACK';
      // A paused speaker would still play the clip: Play starts it.
      clipStopsAfterTwoPolls();
      await commands(host: host).announce({'id': 'kitchen', 'path': clip.path});
      final after = actions(kitchen)
          .sublist(actions(kitchen).lastIndexOf('SetAVTransportURI'));
      expect(after, ['SetAVTransportURI', 'Seek', 'Seek']);
      expect(actions(kitchen), isNot(contains('SetVolume')));
    });

    test('on a grouped speaker it plays on the coordinator, served to it, '
        'at the speaker volume', () async {
      clipStopsAfterTwoPolls();
      dining.device.volume = 11;
      await commands(host: host)
          .announce({'id': 'dining', 'path': clip.path, 'volume': 50});
      expect(kitchen.device.fetched.single.$1, 200);
      expect(actions(dining), [
        'GetZoneGroupState',
        'GetVolume',
        'GetMute',
        'SetVolume',
        'SetVolume',
        'SetMute',
      ]);
      expect(dining.device.volume, 11);
    });

    test(
      'a clip that never stops is cut at the cap and still put back',
      () async {
        final r = await commands(host: host)
            .announce({'id': 'kitchen', 'path': clip.path});
        expect(r['played'], isTrue);
        expect(kitchen.device.uri, 'x-rincon-queue:RINCON_KITCHEN01400#0');
      },
    );

    test('typed words are spoken to a file and played', () async {
      final speech = FakeSpeech();
      clipStopsAfterTwoPolls();
      await commands(
        host: host,
        speech: speech,
      ).announce({'id': 'kitchen', 'speech': 'Dinner is ready'});
      expect(speech.said, ['Dinner is ready']);
      final set = kitchen.device.calls.firstWhere(
        (c) => c.action == 'SetAVTransportURI',
      );
      expect(set.args['CurrentURI'], endsWith('/announcement.wav'));
    });

    test(
      'speech is refused where there is none, and bad args are invalid',
      () async {
        await expectLater(
          commands(host: host).announce({'id': 'kitchen', 'speech': 'Hi'}),
          throwsA(isA<ApiError>().having((e) => e.type, 'type', 'unavailable')),
        );
        for (final bad in [
          {'id': 'kitchen'},
          {'id': 'kitchen', 'url': 'http://x/a.mp3', 'speech': 'hi'},
          {'id': 'kitchen', 'url': 'ftp://x/a.mp3'},
          {'id': 'kitchen', 'url': 'http://x/a.mp3', 'volume': 101},
          {'id': 'kitchen', 'speech': 'x' * 501},
        ]) {
          await expectLater(
            commands(host: host).announce(bad),
            throwsA(isA<ApiError>().having((e) => e.type, 'type', 'invalid')),
            reason: '$bad',
          );
        }
        expect(
          kitchen.device.calls.where((c) => c.action.startsWith('Set')),
          isEmpty,
        );
      },
    );

    test('a link plays as is, with no file served', () async {
      kitchen.device.fetchLinks = false;
      clipStopsAfterTwoPolls();
      kitchen.device.onCall = (call) {
        if (call.action == 'GetTransportInfo' &&
            kitchen.device.uri == 'http://127.0.0.1:9/bell.mp3') {
          kitchen.device.state = 'STOPPED';
        }
      };
      final r = await commands().announce({
        'id': 'kitchen',
        'url': 'http://127.0.0.1:9/bell.mp3',
      });
      expect(r['played'], isTrue);
      expect(kitchen.device.uri, 'x-rincon-queue:RINCON_KITCHEN01400#0');
    });
  });

  group('speech files', () {
    test('a WAV header gives the clip length', () {
      expect(wavDurationMs(wav(200)), 200);
      expect(wavDurationMs(Uint8List(10)), isNull);
    });

    test('macOS say writes a WAV the speaker can play', () async {
      final file = await const CommandSpeechFiles.say().synthesize(
        '-v Albert hello',
      );
      expect(file, isNotNull);
      addTearDown(() => file!.parent.deleteSync(recursive: true));
      final length = wavDurationMs(file!.readAsBytesSync());
      expect(length, greaterThan(100));
    }, skip: Platform.isMacOS ? false : 'say is macOS only');
  });
}
