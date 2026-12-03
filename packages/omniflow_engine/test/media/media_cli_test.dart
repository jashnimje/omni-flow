import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:omniflow_engine/src/cli/media_cli.dart';
import 'package:omniflow_engine/src/cli/omni_command_runner.dart';
import 'package:test/test.dart';

void main() {
  late Directory home;

  setUp(() async => home = await Directory.systemTemp.createTemp('media_cli'));
  tearDown(() => home.delete(recursive: true));

  Future<Object?> run(List<String> args) async {
    final runner = OmniCommandRunner(
      out: StringBuffer(),
      input: const Stream.empty(),
      engineFactory: (_, {tap}) => throw StateError('no engine in this test'),
    );
    for (final c in mediaCliCommands()) {
      runner.addCommand(c);
    }
    try {
      return await runner.run(['--home', home.path, ...args]);
    } on UsageException catch (e) {
      return e;
    }
  }

  test('the three verbs are there', () {
    expect(
      [for (final c in mediaCliCommands()) c.name],
      ['media', 'cast', 'sonos'],
    );
  });

  test('a time is seconds, M:SS or H:MM:SS', () {
    expect(parseMediaTime('90'), 90000);
    expect(parseMediaTime('1:30'), 90000);
    expect(parseMediaTime('1:02:03'), 3723000);
    expect(parseMediaTime('1:2:3:4'), isNull);
    expect(parseMediaTime('a'), isNull);
  });

  test('a media type is guessed from the extension', () {
    expect(guessMediaMime('/x/Beach.JPG'), 'image/jpeg');
    expect(guessMediaMime('/v/clip.mp4'), 'video/mp4');
    expect(guessMediaMime('/live/index.m3u8'), 'application/x-mpegURL');
    expect(guessMediaMime('/a/noext'), isNull);
  });

  test(
    'bad verbs and arguments are usage errors before any engine opens',
    () async {
      for (final args in [
        ['media', 'state'],
        ['media', 'control', 'tv', 'seek'],
        ['media', 'control', 'tv', 'seek', 'soon'],
        ['media', 'volume', 'tv', 'loud'],
        ['media', 'fly', 'tv'],
        ['cast', 'play', 'tv'],
        ['cast', 'play', 'tv', 'http://x/a.mp4', '--file', '/tmp/a.mp4'],
        ['cast', 'play', 'tv', 'http://x/noext'],
        ['cast', 'play', 'tv', '--file', '/no/such/file.mp4'],
        ['sonos', 'join', 'kitchen'],
        ['sonos', 'announce', 'kitchen', '--volume', 'loud'],
        ['sonos', 'announce', 'kitchen', '--colour', 'red'],
      ]) {
        expect(await run(args), isA<UsageException>(), reason: '$args');
      }
    },
  );
}
