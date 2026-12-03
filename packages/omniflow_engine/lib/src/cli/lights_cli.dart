import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';

import '../api/local_client.dart';
import '../lights/mic_recorder.dart';
import 'api_verb.dart';
import 'omni_command_runner.dart';
import 'one_shot.dart';

/// `omni lights`: moving scenes and music sync for colour lights. A fade
/// is a rule step (`{"fade": {...}}` in `omni rule add`).
class LightsCommand extends Command<int> {
  LightsCommand({RecorderCommand? Function()? recorder}) {
    addSubcommand(_EffectCommand());
    addSubcommand(_MusicCommand(recorder ?? findRecorder));
    addSubcommand(_MusicStatusCommand());
  }

  @override
  final name = 'lights';

  @override
  final description = 'Moving scenes and music sync for colour lights.';
}

List<String> _ids(String? list) => [
  for (final id in (list ?? '').split(','))
    if (id.trim().isNotEmpty) id.trim(),
];

Future<int> _send(
  Command<int> command,
  String name,
  Map<String, Object?> args,
) async {
  final omni = command.runner! as OmniCommandRunner;
  final engine = await omni.connect();
  try {
    final result = await engine.handle(name, args);
    omni.out.writeln(const JsonEncoder.withIndent('  ').convert(result));
    return result['ok'] == true ? 0 : 1;
  } finally {
    await closeOneShot(engine);
  }
}

/// `omni lights effect list|save|remove|start|stop`.
class _EffectCommand extends Command<int> implements ApiVerb {
  @override
  Iterable<String> get apiCommands => const [
    'lights.effect.list',
    'lights.effect.save',
    'lights.effect.remove',
    'lights.effect.start',
    'lights.effect.stop',
  ];

  _EffectCommand() {
    argParser
      ..addOption(
        'id',
        help: 'The moving scene, for save, remove, start, stop.',
      )
      ..addOption('name', help: 'Its name, for save.')
      ..addOption(
        'steps',
        valueHelp: 'JSON',
        help:
            'For save: a list of steps, each {"color": "#ff0000" or '
            '"kelvin": 2700, "brightness": 80, "holdMs": 2000, "fadeMs": '
            '1000}.',
      )
      ..addFlag('loop', help: 'For save: play the steps again and again.')
      ..addOption(
        'lights',
        valueHelp: 'a,b',
        help: 'The colour lights, by id: for save, start and stop.',
      );
  }

  @override
  final name = 'effect';

  @override
  final description =
      'Moving scenes: colours or whites with a brightness, each held and '
      'changed to over a time, played once or in a loop.';

  @override
  String get invocation =>
      'omni lights effect list|save|remove|start|stop [options]';

  @override
  Future<int> run() async {
    final rest = argResults!.rest;
    if (rest.length != 1) throw UsageException('needs one verb', invocation);
    final a = argResults!;
    final id = a.option('id');
    final lights = _ids(a.option('lights'));
    switch (rest.single) {
      case 'list':
        return _send(this, 'lights.effect.list', const {});
      case 'save':
        final steps = a.option('steps');
        if (steps == null) {
          throw UsageException('save needs --steps', invocation);
        }
        final Object? parsed;
        try {
          parsed = jsonDecode(steps);
        } on FormatException {
          throw UsageException('--steps must be a JSON list', invocation);
        }
        return _send(this, 'lights.effect.save', {
          'id': ?id,
          'name': a.option('name'),
          'steps': parsed,
          'loop': a.flag('loop'),
          'lights': lights,
        });
      case 'remove':
        if (id == null) throw UsageException('remove needs --id', invocation);
        return _send(this, 'lights.effect.remove', {'id': id});
      case 'start':
        if (id == null) throw UsageException('start needs --id', invocation);
        return _send(this, 'lights.effect.start', {
          'id': id,
          if (lights.isNotEmpty) 'lights': lights,
        });
      case 'stop':
        return _send(this, 'lights.effect.stop', {
          'id': ?id,
          if (lights.isNotEmpty) 'lights': lights,
        });
    }
    throw UsageException('unknown verb ${rest.single}', invocation);
  }
}

/// `omni lights music --lights a,b [--mode pulse] [--sensitivity 50]
/// [--seconds N]`: listens on this computer's microphone through sox,
/// ffmpeg or arecord while it runs, and sends the sound to the engine (or
/// the hub) as frames. Ctrl-C stops it and puts the lights back.
class _MusicCommand extends Command<int> implements ApiVerb {
  @override
  Iterable<String> get apiCommands => const [
    'lights.music.start',
    'lights.music.frame',
    'lights.music.stop',
  ];

  _MusicCommand(this._recorder) {
    argParser
      ..addOption('lights', valueHelp: 'a,b', help: 'The colour lights, by id.')
      ..addOption(
        'mode',
        allowed: ['pulse', 'spectrum', 'calm'],
        defaultsTo: 'pulse',
        help: 'How the music turns into light.',
      )
      ..addOption(
        'sensitivity',
        defaultsTo: '50',
        help: 'How much the lights react, 0 to 100.',
      )
      ..addOption(
        'seconds',
        help: 'Stop after this many seconds. Without it, Ctrl-C stops.',
      );
  }

  final RecorderCommand? Function() _recorder;

  @override
  final name = 'music';

  @override
  final description =
      'Colour lights follow the music this computer hears. Needs sox or '
      'ffmpeg on macOS, sox on Windows, arecord or sox on Linux. The '
      'microphone is open only while this runs.';

  @override
  String get invocation => 'omni lights music --lights a,b [options]';

  @override
  Future<int> run() async {
    final a = argResults!;
    final lights = _ids(a.option('lights'));
    if (lights.isEmpty) throw UsageException('needs --lights', invocation);
    final sensitivity = int.tryParse(a.option('sensitivity')!);
    if (sensitivity == null) {
      throw UsageException('--sensitivity is a number', invocation);
    }
    final secondsText = a.option('seconds');
    final seconds = secondsText == null ? null : int.tryParse(secondsText);
    if (secondsText != null && (seconds == null || seconds < 1)) {
      throw UsageException('--seconds is a whole number', invocation);
    }
    final omni = runner! as OmniCommandRunner;
    final command = _recorder();
    if (command == null) {
      omni.out.writeln(noRecorderWords(Platform.operatingSystem));
      return 1;
    }
    final engine = await omni.connect();
    final recorder = MicRecorder(command);
    try {
      final started = await engine.handle('lights.music.start', {
        'lights': lights,
        'mode': a.option('mode'),
        'sensitivity': sensitivity,
      });
      if (started['ok'] != true) {
        omni.out.writeln(const JsonEncoder.withIndent('  ').convert(started));
        return 1;
      }
      return await _listen(omni, engine, recorder, seconds);
    } finally {
      await recorder.stop();
      await engine.handle('lights.music.stop', const {});
      omni.out.writeln('Stopped listening. The lights are back as they were.');
      await closeOneShot(engine);
    }
  }

  Future<int> _listen(
    OmniCommandRunner omni,
    EngineConnection engine,
    MicRecorder recorder,
    int? seconds,
  ) async {
    final done = Completer<int>();
    final frames = await recorder.start();
    omni.out.writeln('Listening on the microphone. Press Ctrl-C to stop.');
    final sigint = ProcessSignal.sigint.watch().listen((_) {
      if (!done.isCompleted) done.complete(0);
    });
    final timer = seconds == null
        ? null
        : Timer(Duration(seconds: seconds), () {
            if (!done.isCompleted) done.complete(0);
          });
    var sending = false;
    final sub = frames.listen(
      (frame) async {
        // A frame that arrives while the last is on its way is dropped:
        // the lights want the newest sound, not a queue.
        if (sending) return;
        sending = true;
        try {
          final r = await engine.handle('lights.music.frame', {
            'samples': base64Encode(frame),
            'rate': recorderRate,
          });
          if (r['ok'] != true && !done.isCompleted) {
            omni.out.writeln(const JsonEncoder.withIndent('  ').convert(r));
            done.complete(1);
          }
          if (r['level'] is num) {
            final level = ((r['level'] as num) * 20).round();
            omni.out.write('\r${'#' * level}${' ' * (20 - level)}');
          }
        } finally {
          sending = false;
        }
      },
      onDone: () {
        if (!done.isCompleted) {
          omni.out.writeln('The recorder stopped.');
          done.complete(1);
        }
      },
    );
    try {
      return await done.future;
    } finally {
      timer?.cancel();
      await sigint.cancel();
      await sub.cancel();
      omni.out.writeln();
    }
  }
}

/// `omni lights music-status`: whether music sync is running, and on which
/// lights.
class _MusicStatusCommand extends Command<int> with SendsApiCommand {
  @override
  String get apiCommand => 'lights.music.status';

  @override
  final name = 'music-status';

  @override
  final description = 'Whether music sync is running, and on which lights.';

  @override
  String get invocation => 'omni lights music-status';

  @override
  Future<int> run() {
    if (argResults!.rest.isNotEmpty) {
      throw UsageException('takes no arguments', invocation);
    }
    return _send(this, 'lights.music.status', const {});
  }
}
