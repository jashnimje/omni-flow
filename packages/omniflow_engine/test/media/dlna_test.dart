import 'dart:convert';
import 'dart:io';

import 'package:omniflow_engine/src/devices/channels.dart';
import 'package:omniflow_engine/src/media/lan_media_server.dart';
import 'package:omniflow_engine/src/media/media_backend.dart';
import 'package:omniflow_engine/src/media/upnp/didl.dart';
import 'package:omniflow_engine/src/media/upnp/dlna_backend.dart';
import 'package:omniflow_engine/src/media/upnp/upnp_client.dart';
import 'package:omniflow_engine/src/storage/secret_store.dart';
import 'package:omniflow_engine/src/template/template_renderer.dart';
import 'package:test/test.dart';

import 'fake_upnp.dart';
import 'media_test_kit.dart';

void main() {
  late FakeRenderer tv;

  setUp(() async => tv = await FakeRenderer.start());
  tearDown(() => tv.close());

  MediaTarget target({Map<String, Object?> settings = const {}}) => mediaTarget(
    'dlna_renderer',
    port: tv.port,
    stableId: 'fake-renderer-1',
    name: 'Bedroom TV',
    settings: settings,
  );

  DlnaBackend backend({List<MediaTarget>? located}) => DlnaBackend(
    locate: (t) async {
      located?.add(t);
      // A LOCATION naming another host: only its path and port are used.
      return Uri.parse('http://10.9.9.9:${tv.port}${tv.descriptionPath}');
    },
  );

  test('the driver parses and names the renderer search target', () {
    final m = builtInDriver('dlna_renderer');
    expect(m.discovery.single.config['st'], mediaRendererTarget);
    expect(m.discovery.single.config['idHeader'], 'usn');
    expect(m.capability('volume'), isNotNull);
    expect(DlnaBackend().serves(m), isTrue);
    expect(DlnaBackend().serves(builtInDriver('sonos_upnp')), isFalse);
  });

  test('finds the control addresses relative to URLBase, on the device '
      'address', () async {
    tv.urlBase = 'http://10.1.2.3:${tv.port}/base/';
    final located = <MediaTarget>[];
    final dlna = backend(located: located);
    final r = await dlna.renderer(target());
    expect(located, hasLength(1));
    expect(r.transport.control.host, '127.0.0.1');
    expect(r.transport.control.path, '/base/upnp/control/AVTransport1');
    expect(r.rendering!.control.path, '/upnp/control/RenderingControl1');
    // Kept: a second use does not search again.
    await dlna.renderer(target());
    expect(located, hasLength(1));
  });

  test('a description setting skips the search', () async {
    final dlna = DlnaBackend(
      locate: (_) async => fail('searched though a setting was given'),
    );
    await dlna.volume(
      target(settings: {'description': tv.descriptionPath}),
      level: 33,
    );
    expect(tv.volume, 33);
    expect(tv.gets, [tv.descriptionPath]);
  });

  test('plays a link with DIDL-Lite metadata, escaped', () async {
    tv.fetchLinks = false;
    await backend().playUrl(
      target(),
      CastMedia(
        url: Uri.parse('http://192.168.1.7:4000/m/a&b/clip.mp4'),
        mime: 'video/mp4',
        title: 'Tom & <Jerry>',
      ),
    );
    final set = tv.calls.firstWhere((c) => c.action == 'SetAVTransportURI');
    expect(set.args['InstanceID'], '0');
    expect(set.args['CurrentURI'], 'http://192.168.1.7:4000/m/a&b/clip.mp4');
    final didl = set.args['CurrentURIMetaData']!;
    expect(didl, contains('<dc:title>Tom &amp; &lt;Jerry&gt;</dc:title>'));
    expect(didl, contains('<upnp:class>object.item.videoItem</upnp:class>'));
    expect(
      didl,
      contains(
        '<res protocolInfo="http-get:*:video/mp4:*">'
        'http://192.168.1.7:4000/m/a&amp;b/clip.mp4</res>',
      ),
    );
    expect(
      [for (final c in tv.calls) c.action],
      ['Stop', 'SetAVTransportURI', 'Play'],
    );
    expect(tv.state, 'PLAYING');
  });

  test('the UPnP class follows the media type', () {
    expect(upnpClassFor('image/jpeg'), 'object.item.imageItem.photo');
    expect(upnpClassFor('audio/mpeg'), 'object.item.audioItem.musicTrack');
    expect(upnpClassFor('video/mp4'), 'object.item.videoItem');
  });

  test('a file this phone serves reaches the renderer, and only it', () async {
    final host = LanMediaServer();
    addTearDown(host.close);
    final file = File('${Directory.systemTemp.path}/dlna_clip.mp3')
      ..writeAsBytesSync(utf8.encode('ID3 fake mp3'));
    addTearDown(file.deleteSync);
    final hosted = await host.serve(
      file: file,
      mime: 'audio/mpeg',
      client: InternetAddress.loopbackIPv4,
    );
    await backend().playUrl(
      target(),
      CastMedia(url: hosted.url, mime: 'audio/mpeg', title: 'Clip'),
    );
    expect(tv.fetched.single.$1, 200);
    expect(utf8.decode(tv.fetched.single.$2), 'ID3 fake mp3');
    // What the renderer reports back never shows the token.
    final np = await backend().nowPlaying(target());
    expect(np.source, contains('/m/<hidden>/'));
    expect(np.source, isNot(contains(hosted.url.pathSegments[1])));
  });

  test(
    'now playing reads state, position, metadata, volume and mute',
    () async {
      tv
        ..state = 'PAUSED_PLAYBACK'
        ..positionMs = 83000
        ..durationMs = 240000
        ..volume = 12
        ..muted = true
        ..trackMetadata =
            '<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" '
            'xmlns:dc="http://purl.org/dc/elements/1.1/" '
            'xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">'
            '<item id="1" parentID="0" restricted="1">'
            '<dc:title>Clair de lune</dc:title><dc:creator>Debussy</dc:creator>'
            '<upnp:album>Suite</upnp:album>'
            '<upnp:albumArtURI>/art/1.jpg</upnp:albumArtURI>'
            '<upnp:class>object.item.audioItem.musicTrack</upnp:class>'
            '</item></DIDL-Lite>';
      final np = await backend().nowPlaying(target());
      expect(np.state, 'paused');
      expect(np.title, 'Clair de lune');
      expect(np.artist, 'Debussy');
      expect(np.album, 'Suite');
      expect(np.artUrl, 'http://127.0.0.1:${tv.port}/art/1.jpg');
      expect(np.positionMs, 83000);
      expect(np.durationMs, 240000);
      expect(np.volume, 12);
      expect(np.muted, isTrue);
    },
  );

  test('transport keys, seek, volume and mute', () async {
    final dlna = backend();
    final t = target();
    await dlna.control(t, MediaAction.play);
    expect(tv.state, 'PLAYING');
    await dlna.control(t, MediaAction.toggle);
    expect(tv.state, 'PAUSED_PLAYBACK');
    await dlna.control(t, MediaAction.seek, positionMs: 3723000);
    final seek = tv.calls.lastWhere((c) => c.action == 'Seek');
    expect(seek.args, {
      'InstanceID': '0',
      'Unit': 'REL_TIME',
      'Target': '1:02:03',
    });
    await dlna.volume(t, level: 55, muted: true);
    expect(tv.volume, 55);
    expect(tv.muted, isTrue);
    final setVolume = tv.calls.firstWhere((c) => c.action == 'SetVolume');
    expect(setVolume.args['Channel'], 'Master');
    await dlna.control(t, MediaAction.stop);
    expect(tv.state, 'STOPPED');
  });

  test('a UPnP fault fails with its code', () async {
    tv.faults['Play'] = 701;
    await expectLater(
      backend().control(target(), MediaAction.play),
      throwsA(
        isA<UpnpFaultException>()
            .having((e) => e.code, 'code', 701)
            .having((e) => e.message, 'message', contains('UPnP error 701')),
      ),
    );
  });

  test('a renderer without RenderingControl offers no volume', () async {
    tv.rendering = false;
    final dlna = backend();
    await dlna.renderer(target());
    expect(dlna.features(target()), isNot(contains(MediaFeature.volume)));
    await expectLater(
      dlna.volume(target(), level: 3),
      throwsA(isA<MediaUnsupportedException>()),
    );
  });

  test('a renderer holds no library', () async {
    await expectLater(
      backend().browse(target()),
      throwsA(isA<MediaUnsupportedException>()),
    );
  });

  group('channel', () {
    Future<ChannelReply> send(Object command) {
      final t = target();
      return DlnaChannel(backend(), InMemorySecretStore()).send(
        ChannelRequest(
          device: t.device,
          manifest: t.manifest,
          command: command,
          context: const TemplateContext(params: {'value': 40}),
        ),
      );
    }

    test('drives the renderer from a rule command', () async {
      await send(builtInDriver('dlna_renderer').capability('volume')!.command!);
      expect(tv.volume, 40);
      await send({'op': 'mute', 'value': true});
      expect(tv.muted, isTrue);
      await send({'op': 'play'});
      expect(tv.state, 'PLAYING');
    });

    test('a state poll answers what the playback sensor reads', () async {
      tv.state = 'PLAYING';
      final reply = await send({'op': 'state'});
      expect(reply.json!['state'], 'playing');
      expect(reply.json!['volume'], 20);
    });

    test('a fault is a failed command and a bad op is refused', () async {
      tv.faults['Pause'] = 701;
      await expectLater(
        send({'op': 'pause'}),
        throwsA(isA<CommandFailedException>()),
      );
      await expectLater(send({'op': 'reboot'}), throwsA(isA<ArgumentError>()));
    });
  });

  test('UPnP times read and write as H:MM:SS', () {
    expect(upnpTime(0), '0:00:00');
    expect(upnpTime(3723999), '1:02:03');
    expect(parseUpnpTime('0:04:05.500'), 245500);
    expect(parseUpnpTime('NOT_IMPLEMENTED'), isNull);
  });
}
