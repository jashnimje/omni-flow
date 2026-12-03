import 'dart:convert';
import 'dart:io';

import 'package:omniflow_engine/src/media/lan_media_server.dart';
import 'package:test/test.dart';

/// One raw HTTP/1.1 exchange, so the test sees exactly what a TV would.
Future<(int, Map<String, String>, List<int>)> fetch(
  Uri url, {
  String method = 'GET',
  Map<String, String> headers = const {},
  String? path,
}) async {
  final client = HttpClient();
  try {
    final request = await client.openUrl(
      method,
      path == null ? url : url.replace(path: path),
    );
    headers.forEach(request.headers.set);
    final response = await request.close();
    final body = <int>[];
    await for (final chunk in response) {
      body.addAll(chunk);
    }
    final out = <String, String>{};
    response.headers.forEach((k, v) => out[k] = v.join(','));
    return (response.statusCode, out, body);
  } finally {
    client.close(force: true);
  }
}

void main() {
  late Directory dir;
  late File clip;
  final content = List<int>.generate(1000, (i) => i % 251);

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('lan_media');
    clip = File('${dir.path}/My clip (1).mp4')..writeAsBytesSync(content);
  });

  tearDown(() => dir.delete(recursive: true));

  final me = InternetAddress.loopbackIPv4;

  test('serves the file whole to its client, with type and length', () async {
    final server = LanMediaServer();
    addTearDown(server.close);
    final hosted = await server.serve(
      file: clip,
      mime: 'video/mp4',
      client: me,
    );
    expect(hosted.url.host, '127.0.0.1');
    expect(hosted.url.pathSegments.first, 'm');
    expect(hosted.url.pathSegments[1], hasLength(43));
    expect(hosted.url.pathSegments.last, 'My_clip_1_.mp4');
    final (status, headers, body) = await fetch(hosted.url);
    expect(status, 200);
    expect(headers['content-type'], 'video/mp4');
    expect(headers['content-length'], '1000');
    expect(headers['accept-ranges'], 'bytes');
    expect(body, content);
  });

  test('a wrong token, path, method or query gets the same 404', () async {
    final server = LanMediaServer();
    addTearDown(server.close);
    final hosted = await server.serve(
      file: clip,
      mime: 'video/mp4',
      client: me,
    );
    final token = hosted.url.pathSegments[1];
    final wrongToken =
        '${token.substring(0, 42)}${token[42] == 'A' ? 'B' : 'A'}';
    final answers = [
      await fetch(hosted.url, path: '/m/$wrongToken/My_clip_1_.mp4'),
      await fetch(hosted.url, path: '/m/$token/other.mp4'),
      await fetch(hosted.url, path: '/m/$token'),
      await fetch(hosted.url, path: '/'),
      await fetch(hosted.url, method: 'POST'),
      await fetch(hosted.url, method: 'PUT'),
      await fetch(hosted.url.replace(query: 'a=1')),
    ];
    for (final (status, headers, body) in answers) {
      expect(status, 404);
      expect(utf8.decode(body), 'not found\n');
      expect(headers['content-length'], '10');
    }
    // The real link still works afterwards.
    expect((await fetch(hosted.url)).$1, 200);
  });

  test('another address gets the same 404', () async {
    final server = LanMediaServer();
    addTearDown(server.close);
    // The file is for 127.0.0.9 and the request comes from 127.0.0.1.
    final hosted = await server.serve(
      file: clip,
      mime: 'video/mp4',
      client: InternetAddress('127.0.0.9'),
    );
    final (status, _, body) = await fetch(hosted.url);
    expect(status, 404);
    expect(utf8.decode(body), 'not found\n');
  });

  test('a single byte range answers 206, past the end 416', () async {
    final server = LanMediaServer();
    addTearDown(server.close);
    final hosted = await server.serve(
      file: clip,
      mime: 'video/mp4',
      client: me,
    );
    final (s1, h1, b1) = await fetch(
      hosted.url,
      headers: {'Range': 'bytes=10-19'},
    );
    expect(s1, 206);
    expect(h1['content-range'], 'bytes 10-19/1000');
    expect(h1['content-length'], '10');
    expect(b1, content.sublist(10, 20));
    final (s2, h2, b2) = await fetch(
      hosted.url,
      headers: {'Range': 'bytes=990-'},
    );
    expect(s2, 206);
    expect(h2['content-range'], 'bytes 990-999/1000');
    expect(b2, content.sublist(990));
    final (s3, h3, b3) = await fetch(
      hosted.url,
      headers: {'Range': 'bytes=-5'},
    );
    expect(s3, 206);
    expect(h3['content-range'], 'bytes 995-999/1000');
    expect(b3, content.sublist(995));
    final (s4, h4, _) = await fetch(
      hosted.url,
      headers: {'Range': 'bytes=1000-'},
    );
    expect(s4, 416);
    expect(h4['content-range'], 'bytes */1000');
  });

  test('HEAD answers the headers with no body', () async {
    final server = LanMediaServer();
    addTearDown(server.close);
    final hosted = await server.serve(
      bytes: utf8.encode('hello'),
      mime: 'audio/wav',
      client: me,
    );
    expect(hosted.url.pathSegments.last, 'media.wav');
    final (status, headers, body) = await fetch(hosted.url, method: 'HEAD');
    expect(status, 200);
    expect(headers['content-length'], '5');
    expect(headers['content-type'], 'audio/wav');
    expect(body, isEmpty);
  });

  test('a file stops being served once it expires', () async {
    var now = DateTime(2026, 12, 3, 10);
    final server = LanMediaServer(clock: () => now);
    addTearDown(server.close);
    final hosted = await server.serve(
      file: clip,
      mime: 'video/mp4',
      client: me,
      ttl: const Duration(minutes: 5),
    );
    expect((await fetch(hosted.url)).$1, 200);
    now = now.add(const Duration(minutes: 5));
    expect((await fetch(hosted.url)).$1, 404);
  });

  test('the time to live ends the serving and closes the listener', () async {
    final server = LanMediaServer();
    addTearDown(server.close);
    final hosted = await server.serve(
      file: clip,
      mime: 'video/mp4',
      client: me,
      ttl: const Duration(milliseconds: 200),
    );
    expect(server.listening, hasLength(1));
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(server.serving, 0);
    expect(server.listening, isEmpty);
    await expectLater(fetch(hosted.url), throwsA(isA<SocketException>()));
  });

  test(
    'revoke and revokeFor stop serving, and an empty server stops',
    () async {
      final server = LanMediaServer();
      addTearDown(server.close);
      final a = await server.serve(file: clip, mime: 'video/mp4', client: me);
      final b = await server.serve(
        bytes: [1, 2, 3],
        mime: 'audio/mpeg',
        client: me,
      );
      expect(a.url.port, b.url.port, reason: 'one listener per address');
      await server.revoke(a.id);
      expect((await fetch(a.url)).$1, 404);
      expect((await fetch(b.url)).$1, 200);
      await server.revokeFor(me);
      expect(server.serving, 0);
      expect(server.listening, isEmpty);
      await expectLater(fetch(b.url), throwsA(isA<SocketException>()));
    },
  );

  test('more than the allowed connections from one address are cut', () async {
    final server = LanMediaServer(maxConnectionsPerClient: 2);
    addTearDown(server.close);
    final hosted = await server.serve(
      file: clip,
      mime: 'video/mp4',
      client: me,
    );
    final held = [
      for (var i = 0; i < 2; i++)
        await Socket.connect(hosted.url.host, hosted.url.port),
    ];
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final third = await Socket.connect(hosted.url.host, hosted.url.port);
    // The third is closed by the server without an answer.
    expect(await third.isEmpty, isTrue);
    for (final s in held) {
      s.destroy();
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect((await fetch(hosted.url)).$1, 200);
  });

  test('a fresh token per file, never the same twice', () async {
    final server = LanMediaServer();
    addTearDown(server.close);
    final tokens = {
      for (var i = 0; i < 20; i++)
        (await server.serve(
          bytes: [i],
          mime: 'audio/mpeg',
          client: me,
        )).url.pathSegments[1],
    };
    expect(tokens, hasLength(20));
  });

  group('bind address', () {
    final locals = [
      InternetAddress('10.0.0.2'),
      InternetAddress('192.168.1.7'),
      InternetAddress('0.0.0.0'),
    ];

    test('is the local address on the client /24', () {
      expect(
        bindAddressFor(InternetAddress('192.168.1.50'), locals),
        InternetAddress('192.168.1.7'),
      );
      expect(
        bindAddressFor(InternetAddress('10.0.0.9'), locals),
        InternetAddress('10.0.0.2'),
      );
    });

    test('is never a wildcard, and none without a shared /24', () {
      expect(bindAddressFor(InternetAddress('172.16.0.5'), locals), isNull);
      expect(
        bindAddressFor(InternetAddress('0.0.0.9'), [InternetAddress.anyIPv4]),
        isNull,
      );
      expect(bindAddressFor(InternetAddress('fe80::1'), locals), isNull);
    });

    test('is loopback only for a loopback client', () {
      expect(bindAddressFor(me, locals), InternetAddress.loopbackIPv4);
      expect(bindAddressFor(InternetAddress('192.168.1.50'), [me]), isNull);
    });

    test('a client off every local network is refused', () async {
      final server = LanMediaServer(
        localAddresses: () async => [InternetAddress('10.0.0.2')],
      );
      addTearDown(server.close);
      await expectLater(
        server.serve(
          bytes: [1],
          mime: 'audio/mpeg',
          client: InternetAddress('192.168.1.50'),
        ),
        throwsA(isA<Exception>()),
      );
      expect(server.listening, isEmpty);
    });
  });

  test('a byte range header is read the way HTTP says', () {
    expect(parseByteRange(null, 100), isNull);
    expect(parseByteRange('bytes=0-0', 100), (0, 0));
    expect(parseByteRange('bytes=50-200', 100), (50, 99));
    expect(parseByteRange('bytes=0-1,5-6', 100), isNull);
    expect(parseByteRange('items=0-1', 100), isNull);
    expect(parseByteRange('bytes=100-', 100), byteRangeUnsatisfiable);
    expect(parseByteRange('bytes=-0', 100), byteRangeUnsatisfiable);
    expect(parseByteRange('bytes=-500', 100), (0, 99));
  });

  test('a hosted link is hidden in text a player echoes back', () {
    final token = 'A' * 43;
    expect(
      redactHostedLinks('http://192.168.1.7:4000/m/$token/clip.mp4'),
      'http://192.168.1.7:4000/m/<hidden>/clip.mp4',
    );
  });
}
