import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:omniflow_engine/src/devices/adb/adb_key.dart';
import 'package:omniflow_engine/src/devices/mirror/mirror_commands.dart';
import 'package:omniflow_engine/src/devices/mirror/mirror_link.dart';
import 'package:omniflow_engine/src/devices/mirror/mirror_packets.dart';
import 'package:omniflow_engine/src/devices/mirror/mirror_session.dart';
import 'package:omniflow_engine/src/devices/mirror/mirror_socket.dart';
import 'package:omniflow_engine/src/devices/mirror/scrcpy_server.dart';
import 'package:test/test.dart';

import 'fake_mirror_adbd.dart';

const _fast = MirrorTimings(
  serverStart: Duration(seconds: 2),
  firstPicture: Duration(seconds: 2),
  decoder: Duration(seconds: 2),
  retry: Duration(milliseconds: 20),
);

void main() {
  late AdbHostKey key;
  late FakeMirrorAdbd adbd;
  late AdbChannel adb;
  late Directory home;
  late File server;
  late List<Map<String, Object?>> events;
  late MirrorCommands mirror;
  final manifest = DriverRegistry.withBuiltIns()['android_tv_adb']!;

  setUpAll(() => key = AdbHostKey.generateSync());

  MirrorCommands commands({MirrorTimings timings = _fast}) => MirrorCommands(
    home: home,
    emit: events.add,
    timings: timings,
    // The real file is pinned by hash; here any file stands in for it.
    server: (folder, offered) async => server,
    link: (id, {required offerKey}) async {
      if (id != 'tv') throw ApiError('not_found', 'no device $id');
      return AdbMirrorLink(
        adb,
        Device(
          id: 'tv',
          name: 'Living room TV',
          driverId: 'android_tv_adb',
          host: InternetAddress.loopbackIPv4.address,
          port: adbd.port,
        ),
        manifest,
      );
    },
  );

  setUp(() async {
    adbd = await FakeMirrorAdbd.start();
    adb = AdbChannel(
      InMemorySecretStore(),
      keyName: 'omniflow@test',
      generateKey: () async => key,
    );
    home = await Directory.systemTemp.createTemp('omni_mirror');
    server = File('${home.path}/server.jar')
      ..writeAsBytesSync(List.generate(5000, (i) => i & 0xff));
    events = [];
    mirror = commands();
  });

  tearDown(() async {
    await mirror.close();
    await adb.close();
    await adbd.close();
    await home.delete(recursive: true);
  });

  /// Connects as the decoder does: the token first, then everything the
  /// socket sends until it closes or [until] bytes came.
  Future<Socket> decoder(Map<String, Object?> started, {String? token}) async {
    final socket = await Socket.connect(
      InternetAddress(
        started['socket']! as String,
        type: InternetAddressType.unix,
      ),
      0,
    );
    socket.add(ascii.encode(token ?? started['token']! as String));
    await socket.flush();
    return socket;
  }

  Future<Uint8List> readAll(Socket socket, int length) async {
    final got = BytesBuilder();
    final done = Completer<void>();
    socket.listen(
      (data) {
        got.add(data);
        if (got.length >= length && !done.isCompleted) done.complete();
      },
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
    );
    await done.future.timeout(const Duration(seconds: 5));
    return got.toBytes();
  }

  /// What the decoder socket carries for the fake's packets.
  Uint8List framed() => Uint8List.fromList([
    for (final p in adbd.packets)
      ...encodeMirrorPacket(
        p.config
            ? MirrorPacket(p.payload, config: true, ptsUs: (286 << 32) | 640)
            : p,
      ),
  ]);
  int sent() => framed().length;

  Future<void> until(bool Function() ok) async {
    for (var i = 0; i < 200 && !ok(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(ok(), isTrue);
  }

  test('start pushes the server, starts it from fixed words and numbers, and '
      'the decoder gets the stream in order', () async {
    final started = await mirror.start({
      'id': 'tv',
      'maxSize': 640,
      'maxFps': 60,
      'bitRate': 2000000,
    });
    expect(started['codec'], 'h264');
    expect((started['width'], started['height']), (286, 640));
    expect(started['pushedServer'], isTrue);
    expect(adbd.files[scrcpyServerRemotePath], server.readAsBytesSync());
    final scid = adbd.scid!;
    expect(
      adbd.opened.where((s) => s.startsWith('exec:')).single,
      'exec:echo omniflow-mirror-pid=\$\$; '
      'export CLASSPATH=/data/local/tmp/omniflow-scrcpy-server-v5.0.1.jar; '
      'exec app_process / com.genymobile.scrcpy.Server 5.0.1 scid=$scid '
      'log_level=info video=true audio=false control=false '
      'tunnel_forward=true cleanup=true raw_stream=true send_frame_meta=true '
      'video_codec=h264 '
      'max_size=640 max_fps=60 video_bit_rate=2000000',
    );
    // Refused twice while the server started, then opened.
    expect(
      adbd.opened.where((s) => s == 'localabstract:scrcpy_$scid'),
      hasLength(3),
    );

    final path = started['socket']! as String;
    expect(path, startsWith('${home.absolute.path}/mirror/'));
    expect(FileStat.statSync(path).modeString(), 'rw-------');
    expect(
      FileStat.statSync('${home.absolute.path}/mirror').modeString(),
      'rwx------',
    );
    expect(started['token'], matches(RegExp(r'^[0-9a-f]{64}$')));

    final socket = await decoder(started);
    final got = await readAll(socket, sent());
    expect(got, framed());
    final packets = MirrorPacketReader().add(got);
    expect(packets, hasLength(31));
    expect(packets.first.config, isTrue);
    expect(packets.first.ptsUs, (286 << 32) | 640);
    expect(packets[1].keyFrame, isTrue);
    expect(packets[2].keyFrame, isFalse);
    expect(packets[2].ptsUs, 33333);
    expect([for (final p in packets) ...p.payload], cannedH264());
    // The file goes once the decoder is in, so nobody else can connect.
    expect(File(path).existsSync(), isFalse);

    final status = await mirror.status({'session': started['session']});
    expect(status['decoderConnected'], isTrue);
    expect(status['frames'], 30);

    final stopped = await mirror.stop({'session': started['session']});
    expect(stopped['running'], isFalse);
    expect(stopped['reason'], MirrorEnd.stopped);
    expect(stopped['frames'], 30);
    expect(stopped['keyFrames'], 1);
    expect(stopped['bytes'], cannedH264().length);
    expect(adbd.videoClosed, isTrue);
    expect(adbd.serverRunning, isFalse);
    socket.destroy();
    expect(events.single, {
      'event': mirrorEndedEvent,
      'session': started['session'],
      'deviceId': 'tv',
      'reason': MirrorEnd.stopped,
      'frames': 30,
    });
  });

  test('a server already on the TV with the right hash is not pushed '
      'again', () async {
    adbd.files[scrcpyServerRemotePath] = Uint8List(scrcpyServerSize);
    adbd.sums[scrcpyServerRemotePath] = scrcpyServerSha256;
    final started = await mirror.start({'id': 'tv'});
    expect(started['pushedServer'], isFalse);
    expect(adbd.syncRequests.where((r) => r.startsWith('SEND')), isEmpty);
    expect(adbd.opened, contains('shell:sha256sum $scrcpyServerRemotePath'));
    await mirror.stop({'session': started['session']});
  });

  test('one of the same size with another hash is replaced', () async {
    adbd.files[scrcpyServerRemotePath] = Uint8List(scrcpyServerSize);
    final started = await mirror.start({'id': 'tv'});
    expect(started['pushedServer'], isTrue);
    expect(adbd.files[scrcpyServerRemotePath], server.readAsBytesSync());
    await mirror.stop({'session': started['session']});
  });

  test('options outside their range are refused before the TV hears of '
      'it', () async {
    for (final bad in [
      {'maxFps': 0},
      {'maxFps': 121},
      {'maxSize': '1280; reboot'},
      {'bitRate': 1.5},
      {'maxSize': 100},
    ]) {
      await expectLater(
        mirror.start({'id': 'tv', ...bad}),
        throwsA(isA<ApiError>().having((e) => e.type, 'type', 'invalid')),
        reason: '$bad',
      );
    }
    expect(adbd.opened, isEmpty);
  });

  test('a decoder with the wrong token gets nothing, and the right one '
      'still can connect', () async {
    final started = await mirror.start({'id': 'tv'});
    final wrong = await decoder(started, token: 'f' * 64);
    expect(await readAll(wrong, 1), isEmpty);
    final right = await decoder(started);
    expect(await readAll(right, sent()), framed());
    right.destroy();
  });

  test('a session no decoder connects to ends, stops the server and removes '
      'the socket', () async {
    final started = await mirror.start({'id': 'tv'});
    final path = started['socket']! as String;
    await until(() => events.isNotEmpty);
    expect(events.single['reason'], MirrorEnd.noDecoder);
    expect(File(path).existsSync(), isFalse);
    expect(adbd.serverRunning, isFalse);
    expect(adbd.kills.single, contains('kill ${FakeMirrorAdbd.pid}'));
    expect(
      (await mirror.status({'session': started['session']}))['running'],
      isFalse,
    );
  });

  test('the decoder closing ends the session and the server', () async {
    final started = await mirror.start({'id': 'tv'});
    final socket = await decoder(started);
    await readAll(socket, sent());
    socket.destroy();
    await until(() => events.isNotEmpty);
    expect(events.single['reason'], MirrorEnd.decoderClosed);
    expect(adbd.videoClosed, isTrue);
    expect(adbd.serverRunning, isFalse);
  });

  test('the ADB connection dropping ends the session', () async {
    final started = await mirror.start({'id': 'tv'});
    final socket = await decoder(started);
    await readAll(socket, sent());
    adbd.dropAll();
    await until(() => events.isNotEmpty);
    expect(events.single['reason'], MirrorEnd.connectionLost);
    socket.destroy();
  });

  test('the TV ending the server ends the session', () async {
    final started = await mirror.start({'id': 'tv'});
    final socket = await decoder(started);
    await readAll(socket, sent());
    adbd.stopServer();
    await until(() => events.isNotEmpty);
    expect(events.single['reason'], MirrorEnd.tvClosed);
    socket.destroy();
  });

  test('a server that fails says why, and leaves no socket', () async {
    adbd.serverError =
        '[server] ERROR: Exception on thread Thread[main,5,main]: '
        'The server version (5.0.1) does not match the client (4.0)';
    await expectLater(
      mirror.start({'id': 'tv'}),
      throwsA(
        isA<CommandFailedException>().having(
          (e) => e.message,
          'message',
          allOf(contains('did not start'), contains('does not match')),
        ),
      ),
    );
    final folder = Directory('${home.path}/mirror');
    expect(folder.listSync().whereType<Link>(), isEmpty);
    expect(folder.listSync().where((e) => e.path.endsWith('.sock')), isEmpty);
  });

  test('one mirror per TV at a time', () async {
    final started = await mirror.start({'id': 'tv'});
    await expectLater(
      mirror.start({'id': 'tv'}),
      throwsA(isA<ApiError>().having((e) => e.type, 'type', 'conflict')),
    );
    await mirror.stop({'session': started['session']});
    expect(
      () => mirror.stop({'session': 'mirror-000000000000'}),
      throwsA(isA<ApiError>().having((e) => e.type, 'type', 'not_found')),
    );
  });

  test('closing the engine stops every session', () async {
    final started = await mirror.start({'id': 'tv'});
    final socket = await decoder(started);
    await readAll(socket, sent());
    await mirror.close();
    expect(events.single['reason'], MirrorEnd.shutdown);
    expect(adbd.serverRunning, isFalse);
    await expectLater(
      mirror.start({'id': 'tv'}),
      throwsA(isA<ApiError>().having((e) => e.type, 'type', 'unavailable')),
    );
    socket.destroy();
  });

  test('every command also answers under its android name', () {
    expect(mirror.commands.keys.toSet(), {
      'tv.mirror.start',
      'tv.mirror.stop',
      'tv.mirror.status',
      'android.mirror.start',
      'android.mirror.stop',
      'android.mirror.status',
    });
  });

  group('the server file', () {
    test('a file that is not the release is refused', () async {
      final folder = await mirrorFolder(home);
      final wrong = File('${home.path}/scrcpy-server')
        ..writeAsBytesSync(Uint8List(scrcpyServerSize));
      await expectLater(
        scrcpyServerIn(folder, offered: wrong.path),
        throwsA(
          isA<ApiError>()
              .having((e) => e.type, 'type', 'invalid')
              .having((e) => e.message, 'message', contains('SHA-256')),
        ),
      );
      final short = File('${home.path}/short')..writeAsBytesSync([1, 2, 3]);
      await expectLater(
        scrcpyServerIn(folder, offered: short.path),
        throwsA(isA<ApiError>().having((e) => e.type, 'type', 'invalid')),
      );
      expect(
        File('${folder.path}/$scrcpyServerFileName').existsSync(),
        isFalse,
      );
    });

    test('none kept and none offered is unavailable', () async {
      final folder = await mirrorFolder(home);
      await expectLater(
        scrcpyServerIn(folder),
        throwsA(isA<ApiError>().having((e) => e.type, 'type', 'unavailable')),
      );
    });

    test('the start and stop lines take only numbers', () {
      expect(
        scrcpyStopLine(4242, 0x1234abcd),
        'grep -q scid=1234abcd /proc/4242/cmdline 2>/dev/null && kill 4242',
      );
      expect(() => scrcpyStopLine(1, 1), throwsArgumentError);
      expect(
        () => scrcpyStartLine(-1, const MirrorOptions()),
        throwsArgumentError,
      );
      expect(scrcpySocketName(0xab), 'scrcpy_000000ab');
    });
  });

  test('a token check runs in a socket only this user can open', () async {
    final folder = await mirrorFolder(home);
    final socket = await MirrorSocket.bind(folder);
    expect(FileStat.statSync(socket.path).modeString(), 'rw-------');
    await socket.close();
    expect(File(socket.path).existsSync(), isFalse);
  });
}
