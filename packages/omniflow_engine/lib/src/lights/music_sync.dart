import 'dart:async';
import 'dart:typed_data';

import '../api/api_error.dart';
import '../api/command_args.dart';
import '../api/scene_capture.dart' show capturedActions;
import '../devices/device.dart';
import 'light_rig.dart';
import 'light_streamer.dart';
import 'sound_analysis.dart';

/// Who the lights' history says sent music sync's commands.
const musicBy = 'music';

/// The most sound one frame may carry: a second.
const musicFrameMaxSeconds = 1;

/// Frames closer together than this are dropped, so a sender cannot flood
/// the engine.
const musicFrameMinGap = Duration(milliseconds: 20);

/// Music sync stops on its own once no sound has come for this long (the
/// app that sent it closed).
const musicQuietLimit = Duration(seconds: 60);

/// Music sync: the sound comes in as frames of raw samples, from the
/// phone's microphone through the app or from a recorder the CLI runs,
/// and the engine does all the listening, so every platform behaves the
/// same. Each frame is analysed ([SoundAnalyzer]), mapped to a colour and
/// brightness ([MusicMapper]) and sent to each light no faster than it
/// takes ([streamGapOf]). A light someone else commands leaves music sync.
/// Stopping puts every light still in it back as it was.
///
/// - `lights.music.start {lights, mode?, sensitivity?}` -> the status
/// - `lights.music.frame {samples: base64 s16le mono, rate}` -> `{level,
///   beat, look, lights}`
/// - `lights.music.stop` -> `{stopped, restored}`
/// - `lights.music.status` -> `{running, lights, mode, sensitivity, ...}`
class LightMusicCommands {
  LightMusicCommands(
    this._bus, {
    this.gapOf,
    this.emit,
    this.takeFrom,
    Duration Function()? clock,
  }) : _elapsed = clock ?? _stopwatch();

  final LightBus _bus;

  /// The pace for a light, [streamGapOf] its driver by default.
  final Duration Function(LightRig rig)? gapOf;

  /// Engine events: `lights.music.stopped {why}`.
  final void Function(Map<String, Object?> event)? emit;

  /// Takes a light from a moving scene before music drives it.
  final void Function(String light)? takeFrom;

  /// Time since some fixed start, for frame times.
  final Duration Function() _elapsed;

  _MusicRun? _run;

  Map<String, CommandHandler> get commands => {
    'lights.music.start': start,
    'lights.music.frame': frame,
    'lights.music.stop': (_) => stop(),
    'lights.music.status': (_) async => status(),
  };

  Future<Map<String, Object?>> start(Map<String, Object?> args) async {
    final ids = args['lights'];
    if (ids is! List || ids.isEmpty || ids.any((l) => l is! String)) {
      throw ApiError('invalid', 'lights must be a list of colour light ids');
    }
    final mode = args['mode'] == null
        ? MusicMode.pulse
        : MusicMode.of(args['mode']) ??
              (throw ApiError(
                'invalid',
                'mode must be ${MusicMode.values.map((m) => m.name).join(', ')}',
              ));
    final sensitivity = optIntArg(args, 'sensitivity') ?? 50;
    if (sensitivity < 0 || sensitivity > 100) {
      throw ApiError('invalid', 'sensitivity must be 0 to 100');
    }
    final rigs = <String, LightRig>{};
    for (final id in ids.cast<String>().toSet()) {
      final rig = await _bus.light(id);
      if (rig == null) throw ApiError('not_found', 'no light $id');
      if (rig.rgb == null) {
        throw ApiError('invalid', '${rig.name} is not a colour light');
      }
      rigs[id] = rig;
    }
    final old = _run;
    if (old != null) {
      // Lights no longer picked go back as they were; the rest carry on.
      for (final id in old.lights.toList()) {
        if (!rigs.containsKey(id)) await old.restore(id);
      }
      old
        ..mapper.mode = mode
        ..analyzer.sensitivity = sensitivity;
      for (final rig in rigs.values) {
        if (old.lights.contains(rig.id)) continue;
        takeFrom?.call(rig.id);
        old.add(rig);
      }
    } else {
      _run = _MusicRun(
        _bus,
        mode,
        sensitivity,
        gapOf: gapOf,
        onEmpty: () => _end('no_lights'),
      );
      for (final rig in rigs.values) {
        takeFrom?.call(rig.id);
        _run!.add(rig);
      }
    }
    _run!.lastFrame = _elapsed();
    _armQuiet();
    return status();
  }

  Timer? _quiet;

  void _armQuiet() {
    _quiet?.cancel();
    _quiet = Timer(musicQuietLimit, () => _end('quiet'));
  }

  Future<Map<String, Object?>> frame(Map<String, Object?> args) async {
    final run = _run;
    if (run == null) {
      throw ApiError('conflict', 'music sync is not running: start it first');
    }
    final rate = optIntArg(args, 'rate');
    if (rate == null || rate < soundRateMin || rate > soundRateMax) {
      throw ApiError(
        'invalid',
        'rate must be the sample rate in Hz, $soundRateMin to $soundRateMax',
      );
    }
    final text = stringArg(args, 'samples');
    final Int16List samples;
    try {
      samples = samplesFromBase64(text);
    } on FormatException {
      throw ApiError(
        'invalid',
        'samples must be base64 of 16-bit little-endian mono samples',
      );
    }
    if (samples.length > rate * musicFrameMaxSeconds) {
      throw ApiError(
        'invalid',
        'a frame carries at most $musicFrameMaxSeconds s of sound',
      );
    }
    final at = _elapsed();
    final since = at - (run.lastAt ?? (at - const Duration(seconds: 1)));
    if (run.lastAt != null && since < musicFrameMinGap) {
      return {'dropped': true, 'lights': run.lights.toList()};
    }
    run.lastAt = at;
    run.lastFrame = at;
    _armQuiet();
    final sound = run.analyzer.add(samples, rate, at);
    final look = run.mapper.next(sound, since);
    run.show(look);
    run
      ..level = sound.level
      ..frames += 1;
    return {
      'level': double.parse(sound.level.toStringAsFixed(2)),
      'beat': sound.beat,
      'look': look.toJson(),
      'lights': run.lights.toList(),
    };
  }

  Future<Map<String, Object?>> stop() async {
    final restored = await _end('stopped');
    return {'stopped': restored != null, 'restored': restored ?? const []};
  }

  /// Ends music sync, puts the lights back, and returns their ids. Null
  /// when it was not running.
  Future<List<String>?> _end(String why) async {
    final run = _run;
    if (run == null) return null;
    _run = null;
    _quiet?.cancel();
    final restored = await run.close();
    emit?.call({'event': 'lights.music.stopped', 'why': why});
    return restored;
  }

  /// Takes [light] out of music sync without putting it back, for another
  /// runtime about to drive it.
  void drop(String light) => _run?.drop(light);

  Map<String, Object?> status() {
    final run = _run;
    if (run == null) return {'running': false, 'lights': const []};
    return {
      'running': true,
      'lights': run.lights.toList(),
      'mode': run.mapper.mode.name,
      'sensitivity': run.analyzer.sensitivity,
      'level': double.parse(run.level.toStringAsFixed(2)),
      'frames': run.frames,
      'sent': run.sent,
      'quietMs': (_elapsed() - run.lastFrame).inMilliseconds,
      'frameMs': 100,
      'rate': 16000,
      'paceMs': {
        for (final s in run.streamers.values) s.rig.id: s.gap.inMilliseconds,
      },
    };
  }

  Future<void> close() async {
    await _end('closed');
  }
}

/// A stopwatch started now, read as a clock.
Duration Function() _stopwatch() {
  final watch = Stopwatch()..start();
  return () => watch.elapsed;
}

class _MusicRun {
  _MusicRun(
    this._bus,
    MusicMode mode,
    int sensitivity, {
    this.gapOf,
    required this.onEmpty,
  }) : mapper = MusicMapper(mode),
       analyzer = SoundAnalyzer(sensitivity: sensitivity) {
    _watch = TakeOverWatch(_bus, musicBy, (light, _) => drop(light));
  }

  final LightBus _bus;
  final Duration Function(LightRig rig)? gapOf;
  final void Function() onEmpty;
  final MusicMapper mapper;
  final SoundAnalyzer analyzer;
  late final TakeOverWatch _watch;
  final streamers = <String, LightStreamer>{};

  /// Each light as it was before music sync took it.
  final _before = <String, Device>{};
  Duration? lastAt;
  var lastFrame = Duration.zero;
  var level = 0.0;
  var frames = 0;

  Iterable<String> get lights => streamers.keys;
  int get sent => streamers.values.fold(0, (n, s) => n + s.sent);

  void add(LightRig rig) {
    _before[rig.id] = rig.device;
    streamers[rig.id] = LightStreamer(
      rig,
      (capability, params) =>
          _bus.send(rig.id, capability, params, by: musicBy),
      gap: gapOf?.call(rig) ?? streamGapOf(rig.manifest),
    );
    _watch.watched[rig.id] = rig;
  }

  void show(LightLook look) {
    for (final s in streamers.values) {
      s.push(look);
    }
  }

  void drop(String light) {
    final s = streamers.remove(light);
    if (s == null) return;
    s.close();
    _watch.watched.remove(light);
    _before.remove(light);
    if (streamers.isEmpty) onEmpty();
  }

  /// Puts [light] back as it was and takes it out.
  Future<void> restore(String light) async {
    final s = streamers.remove(light);
    _watch.watched.remove(light);
    s?.close();
    await s?.idle();
    final before = _before.remove(light);
    if (s == null || before == null) return;
    for (final step in capturedActions(before, s.rig.manifest)) {
      final ref = '${step['do']}';
      try {
        await _bus.send(
          light,
          ref.substring(ref.indexOf('.') + 1),
          Map<String, Object?>.from(step['params'] as Map),
          by: musicBy,
        );
      } catch (_) {
        // A light that does not answer stays as music left it.
      }
    }
  }

  Future<List<String>> close() async {
    final ids = lights.toList();
    for (final id in ids) {
      await restore(id);
    }
    await _watch.close();
    return ids;
  }
}
