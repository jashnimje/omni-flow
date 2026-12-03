import 'dart:io';

import 'package:args/command_runner.dart';

import 'package:omniflow_engine/src/cli/lights_cli.dart';
import 'package:omniflow_engine/src/cli/omni_command_runner.dart';
import 'package:omniflow_engine/src/lights/mic_recorder.dart';
import 'package:test/test.dart';

void main() {
  group('the recorder', () {
    test('each desktop gets the recorders that read its default '
        'microphone as 16 kHz mono', () {
      expect(
        [for (final c in recorderCandidates('macos')) c.program],
        ['sox', 'ffmpeg'],
      );
      expect(
        [for (final c in recorderCandidates('linux')) c.program],
        ['arecord', 'sox'],
      );
      expect(
        [for (final c in recorderCandidates('windows')) c.program],
        ['sox'],
      );
      expect(recorderCandidates('ios'), isEmpty);
      final arecord = recorderCandidates('linux').first.arguments;
      expect(arecord, containsAllInOrder(['-f', 'S16_LE', '-r', '16000']));
      final ffmpeg = recorderCandidates('macos').last.arguments;
      expect(ffmpeg, containsAllInOrder(['-f', 'avfoundation', '-i', ':0']));
    });

    test('is found on the PATH, the first that is there', () {
      final found = findRecorder(
        env: {'PATH': '/nope:/usr/local/bin:/opt/bin'},
        os: 'linux',
        exists: (p) => p == '/opt/bin/sox' || p == '/usr/local/bin/sox',
      );
      expect(found!.program, '/usr/local/bin/sox');
      expect(
        findRecorder(env: {'PATH': '/x'}, os: 'macos', exists: (_) => false),
        isNull,
      );
    });

    test('says plainly what to install, or where it cannot run', () {
      expect(noRecorderWords('macos'), contains('brew install sox'));
      expect(noRecorderWords('linux'), contains('arecord'));
      expect(noRecorderWords('ios'), contains('not available on ios'));
    });

    test('a recorder process gives whole frames of sound and stops', () async {
      if (Platform.isWindows) return;
      // A stand-in recorder: 0.25 s of 16 kHz silence from head.
      final recorder = MicRecorder(
        const RecorderCommand('/bin/sh', [
          '-c',
          'head -c 8000 /dev/zero; sleep 5',
        ]),
      );
      final frames = await recorder.start();
      final got = await frames.take(2).toList();
      expect(got.map((f) => f.length), [3200, 3200]);
      await recorder.stop();
      expect(recorder.running, isFalse);
    });
  });

  group('omni lights', () {
    test('music without a recorder says what to install and opens no '
        'engine', () async {
      final out = StringBuffer();
      final runner = OmniCommandRunner(
        out: out,
        engineFactory: (_, {tap}) => throw StateError('no engine'),
      )..addCommand(LightsCommand(recorder: () => null));
      final code = await runner.run(['lights', 'music', '--lights', 'desk']);
      expect(code, 1);
      expect(out.toString(), contains('No recorder found'));
    });

    test('music and effect save check their options', () async {
      final runner = OmniCommandRunner(out: StringBuffer())
        ..addCommand(LightsCommand(recorder: () => null));
      await expectLater(
        runner.run(['lights', 'music']),
        throwsA(isA<UsageException>()),
      );
      await expectLater(
        runner.run(['lights', 'effect', 'save', '--name', 'x']),
        throwsA(isA<UsageException>()),
      );
    });
  });
}
