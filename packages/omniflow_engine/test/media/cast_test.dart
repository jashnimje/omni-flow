import 'dart:io';

import 'package:omniflow_engine/src/devices/channels.dart';
import 'package:omniflow_engine/src/devices/tv/tv_socket.dart';
import 'package:omniflow_engine/src/media/cast/cast_backend.dart';
import 'package:omniflow_engine/src/media/cast/cast_connection.dart';
import 'package:omniflow_engine/src/media/cast/cast_message.dart';
import 'package:omniflow_engine/src/media/media_backend.dart';
import 'package:omniflow_engine/src/storage/secret_store.dart';
import 'package:omniflow_engine/src/template/template_renderer.dart';
import 'package:test/test.dart';

import '../devices/tv/fake_tvs.dart' show TestCertificate;
import 'fake_cast.dart';
import 'media_test_kit.dart';

void main() {
  late Directory dir;
  late TestCertificate cert;
  late FakeCastReceiver cast;
  late InMemorySecretStore secrets;

  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('cast_test');
    cert = await TestCertificate.generate(dir, 'cast');
  });

  tearDownAll(() => dir.delete(recursive: true));

  setUp(() async {
    cast = await FakeCastReceiver.start(cert.context());
    secrets = InMemorySecretStore();
  });

  tearDown(() => cast.close());

  MediaTarget target() => mediaTarget(
    'chromecast',
    id: 'den_cast',
    name: 'Den TV',
    port: cast.port,
    secrets: secrets,
  );

  CastBackend backend() {
    final b = CastBackend();
    addTearDown(b.close);
    return b;
  }

  test('the driver finds Cast devices by mDNS with the TXT id', () {
    final m = builtInDriver('chromecast');
    expect(m.transport.port, 8009);
    expect(m.discovery.single.config['service'], '_googlecast._tcp');
    expect(m.discovery.single.config['idTxt'], 'id');
    expect(CastBackend().serves(m), isTrue);
    expect(CastBackend().serves(builtInDriver('dlna_renderer')), isFalse);
  });

  test('a message round-trips through the protobuf and its frame', () {
    final m = CastMessage.ofJson(castReceiverNs, {'type': 'GET_STATUS'});
    final framed = m.frame();
    expect(framed.sublist(0, 4), [0, 0, 0, framed.length - 4]);
    final back = CastFramer().add([...framed, ...framed.sublist(0, 3)]);
    expect(back, hasLength(1));
    expect(back.single.namespace, castReceiverNs);
    expect(back.single.source, 'sender-0');
    expect(back.single.destination, 'receiver-0');
    expect(back.single.json, {'type': 'GET_STATUS'});
  });

  test('pins the certificate on first use and refuses another', () async {
    await backend().nowPlaying(target());
    final pinned = await secrets.read(
      deviceSecretKey('den_cast', 'certSha256'),
    );
    expect(pinned, certificateSha256(cert.der));

    await secrets.write(deviceSecretKey('den_cast', 'certSha256'), 'ab' * 32);
    final before = cast.received.length;
    await expectLater(
      backend().nowPlaying(target()),
      throwsA(isA<TvCertificateMismatchException>()),
    );
    expect(cast.received.length, before, reason: 'nothing is sent');
  });

  test('idle: no app, with the volume', () async {
    cast
      ..level = 0.3
      ..muted = true;
    final np = await backend().nowPlaying(target());
    expect(np.state, 'idle');
    expect(np.volume, 30);
    expect(np.muted, isTrue);
  });

  test('plays a link: launches the media receiver, connects, loads', () async {
    final b = backend();
    await b.playUrl(
      target(),
      CastMedia(
        url: Uri.parse('http://192.168.1.7:4000/m/token/photo.jpg'),
        mime: 'image/jpeg',
        title: 'Beach',
      ),
    );
    final sent = [
      for (final (ns, to, body) in cast.received)
        (ns.split('.').last, to, body['type']),
    ];
    expect(sent, [
      ('connection', 'receiver-0', 'CONNECT'),
      ('receiver', 'receiver-0', 'GET_STATUS'),
      ('receiver', 'receiver-0', 'LAUNCH'),
      ('connection', 'web-7', 'CONNECT'),
      ('media', 'web-7', 'LOAD'),
    ]);
    final launch = cast.received[2].$3;
    expect(launch['appId'], 'CC1AD845');
    final load = cast.received.last.$3;
    expect(load['requestId'], isA<int>());
    expect(load['media'], {
      'contentId': 'http://192.168.1.7:4000/m/token/photo.jpg',
      'contentType': 'image/jpeg',
      'streamType': 'BUFFERED',
      'metadata': {'metadataType': 4, 'title': 'Beach'},
    });
    final ids = [for (final (_, _, body) in cast.received) ?body['requestId']];
    expect(ids.toSet(), hasLength(ids.length), reason: 'fresh request ids');
  });

  test('a link to a video goes as generic metadata with its image', () async {
    await backend().playUrl(
      target(),
      CastMedia(
        url: Uri.parse('https://example.org/v.mp4'),
        mime: 'video/mp4',
        title: 'Trailer',
        artUrl: 'https://example.org/v.jpg',
      ),
    );
    final load = cast.received.last.$3;
    expect((load['media'] as Map)['metadata'], {
      'metadataType': 0,
      'title': 'Trailer',
      'images': [
        {'url': 'https://example.org/v.jpg'},
      ],
    });
  });

  test('now playing reads the media session', () async {
    final b = backend();
    await b.playUrl(
      target(),
      CastMedia(
        url: Uri.parse('http://192.168.1.7:4000/m/${'A' * 43}/song.mp3'),
        mime: 'audio/mpeg',
        title: 'Song',
      ),
    );
    cast
      ..currentTime = 42.25
      ..media = {
        ...cast.media!,
        'metadata': {
          'metadataType': 3,
          'title': 'Song',
          'artist': 'Band',
          'images': [
            {'url': 'http://art.example/a.jpg'},
          ],
        },
      };
    final np = await b.nowPlaying(target());
    expect(np.state, 'playing');
    expect(np.title, 'Song');
    expect(np.artist, 'Band');
    expect(np.artUrl, 'http://art.example/a.jpg');
    expect(np.positionMs, 42250);
    expect(np.durationMs, 120500);
    expect(np.app, 'Default Media Receiver');
    expect(np.source, contains('/m/<hidden>/'));
  });

  test('pause, play, seek and stop go to the media session', () async {
    final b = backend();
    final t = target();
    await b.playUrl(
      t,
      CastMedia(url: Uri.parse('http://x.example/a.mp4'), mime: 'video/mp4'),
    );
    await b.control(t, MediaAction.pause);
    expect(cast.playerState, 'PAUSED');
    await b.control(t, MediaAction.toggle);
    expect(cast.playerState, 'PLAYING');
    await b.control(t, MediaAction.seek, positionMs: 61500);
    expect(cast.currentTime, 61.5);
    final seek = cast.received.lastWhere((m) => m.$3['type'] == 'SEEK').$3;
    expect(seek['mediaSessionId'], cast.mediaSessionId);
    await b.control(t, MediaAction.stop);
    expect(cast.playerState, 'IDLE');
    await expectLater(
      b.control(t, MediaAction.next),
      throwsA(isA<MediaUnsupportedException>()),
    );
  });

  test('volume and mute set the receiver volume', () async {
    final b = backend();
    await b.volume(target(), level: 35, muted: true);
    expect(cast.level, 0.35);
    expect(cast.muted, isTrue);
  });

  test('a refused load fails with its reason', () async {
    cast.failLoad = true;
    await expectLater(
      backend().playUrl(
        target(),
        CastMedia(url: Uri.parse('http://x.example/a.mp4'), mime: 'video/mp4'),
      ),
      throwsA(
        isA<MediaFailedException>().having(
          (e) => e.message,
          'message',
          contains('LOAD_FAILED'),
        ),
      ),
    );
  });

  test('answers the receiver PINGs and sends its own', () async {
    cast.pingEvery = const Duration(milliseconds: 50);
    final c = await CastConnection.open(
      deviceId: 'den_cast',
      host: '127.0.0.1',
      port: cast.port,
      heartbeat: const Duration(milliseconds: 60),
    );
    addTearDown(c.close);
    c.connect(castReceiver);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(cast.pongs, greaterThan(0), reason: 'PONG for each PING');
    expect(
      cast.received.where((m) => m.$3['type'] == 'PING'),
      isNotEmpty,
      reason: 'its own PINGs',
    );
    expect(c.isClosed, isFalse);
  });

  test('one connection is kept between commands', () async {
    final b = backend();
    await b.nowPlaying(target());
    await b.volume(target(), level: 10);
    await b.nowPlaying(target());
    expect(cast.connections, 1);
  });

  test('the channel drives it from a rule command', () async {
    final t = target();
    final b = backend();
    final channel = CastChannel(b, secrets);
    await channel.send(
      ChannelRequest(
        device: t.device,
        manifest: t.manifest,
        command: t.manifest.capability('volume')!.command,
        context: const TemplateContext(params: {'value': 80}),
      ),
    );
    expect(cast.level, 0.8);
    final state = await channel.send(
      ChannelRequest(
        device: t.device,
        manifest: t.manifest,
        command: const {'op': 'state'},
        context: const TemplateContext(),
      ),
    );
    expect(state.json!['volume'], 80);
    expect(state.json!['state'], 'idle');
  });
}
