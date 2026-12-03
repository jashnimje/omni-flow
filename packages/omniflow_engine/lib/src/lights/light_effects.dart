import 'dart:async';
import 'dart:math' as math;

import '../api/api_error.dart';
import '../api/command_args.dart';
import '../api/smart_lights.dart' show JsonFileStore;
import '../dag/executor.dart'
    show CancelToken, FlowClock, RunCancelled, SystemFlowClock;
import '../dag/fade_step.dart' show fadeKelvinMax, fadeKelvinMin;
import '../dag/rules.dart' show thingIdFor;
import 'light_rig.dart';
import 'light_streamer.dart';

/// The most steps a moving scene has, and the longest hold and change of
/// one step.
const effectStepsMax = 50;
const effectHoldMaxMs = 3600000;
const effectFadeMaxMs = 600000;

/// The shortest round of a looping scene, so a loop of zero-length steps
/// cannot spin.
const effectLoopMinMs = 500;

/// Who the lights' history says sent a moving scene's commands.
const effectBy = 'effect';

/// One step of a moving scene: a colour or a white, at a brightness, that
/// it changes to over [fadeMs] and then holds for [holdMs].
class EffectStep {
  const EffectStep({
    this.rgb,
    this.kelvin,
    this.brightness = 100,
    this.holdMs = 1000,
    this.fadeMs = 0,
  });

  final Rgb? rgb;
  final int? kelvin;
  final int brightness;
  final int holdMs;
  final int fadeMs;

  LightLook get look =>
      LightLook(rgb: rgb, kelvin: kelvin, brightness: brightness);

  Map<String, Object?> toJson() => {
    if (rgb != null) 'color': rgbToHex(rgb!),
    'kelvin': ?kelvin,
    'brightness': brightness,
    'holdMs': holdMs,
    'fadeMs': fadeMs,
  };
}

/// A moving scene: named steps played once or in a loop on chosen colour
/// lights.
class LightEffect {
  const LightEffect({
    required this.id,
    required this.name,
    required this.steps,
    required this.loop,
    required this.lights,
  });

  final String id;
  final String name;
  final List<EffectStep> steps;
  final bool loop;
  final List<String> lights;

  /// One round of the steps.
  Duration get round => Duration(
    milliseconds: steps.fold(0, (sum, s) => sum + s.holdMs + s.fadeMs),
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'steps': [for (final s in steps) s.toJson()],
    'loop': loop,
    'lights': lights,
  };

  /// [json] checked, every problem at once, as `lights.effect.save` takes
  /// it. Throws an [ApiError] `invalid`.
  static LightEffect parse(Map<String, Object?> json, {String? id}) {
    final problems = <String>[];
    final name = json['name'];
    if (name is! String || name.trim().isEmpty) problems.add('name is needed');
    final raw = json['steps'];
    final steps = <EffectStep>[];
    if (raw is! List || raw.isEmpty || raw.length > effectStepsMax) {
      problems.add('steps must be a list of 1 to $effectStepsMax steps');
    } else {
      for (var i = 0; i < raw.length; i++) {
        final s = raw[i];
        final at = 'step ${i + 1}';
        if (s is! Map) {
          problems.add(
            '$at must be {color or kelvin, brightness, holdMs, '
            'fadeMs}',
          );
          continue;
        }
        final rgb = s['color'] == null ? null : rgbFromHex(s['color']);
        final kelvin = s['kelvin'];
        if (s['color'] != null && rgb == null) {
          problems.add('$at: color must be like #ff8800');
        }
        if (kelvin != null &&
            (kelvin is! int ||
                kelvin < fadeKelvinMin ||
                kelvin > fadeKelvinMax)) {
          problems.add('$at: kelvin must be $fadeKelvinMin to $fadeKelvinMax');
        }
        if ((s['color'] == null) == (kelvin == null)) {
          problems.add('$at needs a color or a kelvin, one of them');
        }
        int number(String key, int fallback, int min, int max) {
          final v = s[key] ?? fallback;
          if (v is! int || v < min || v > max) {
            problems.add('$at: $key must be $min to $max');
            return fallback;
          }
          return v;
        }

        steps.add(
          EffectStep(
            rgb: rgb,
            kelvin: kelvin is int ? kelvin : null,
            brightness: number('brightness', 100, 1, 100),
            holdMs: number('holdMs', 1000, 0, effectHoldMaxMs),
            fadeMs: number('fadeMs', 0, 0, effectFadeMaxMs),
          ),
        );
      }
    }
    final loop = json['loop'] ?? false;
    if (loop is! bool) problems.add('loop must be true or false');
    final lights = json['lights'];
    if (lights is! List ||
        lights.isEmpty ||
        lights.any((l) => l is! String || l.isEmpty)) {
      problems.add('lights must be a list of light ids');
    }
    final effect = LightEffect(
      id: id ?? (name is String ? thingIdFor(name) : ''),
      name: name is String ? name.trim() : '',
      steps: steps,
      loop: loop == true,
      lights: lights is List ? lights.whereType<String>().toSet().toList() : [],
    );
    if (effect.loop &&
        steps.isNotEmpty &&
        effect.round.inMilliseconds < effectLoopMinMs) {
      problems.add(
        'a looping scene needs at least $effectLoopMinMs ms of holds and '
        'changes in each round',
      );
    }
    if (problems.isNotEmpty) throw ApiError('invalid', problems.join('. '));
    return effect;
  }
}

/// Moving scenes: stored with the home in `light_effects.json`, and each
/// one that plays runs on its own timer, sending to each light no faster
/// than it takes ([streamGapOf]). A light someone else commands leaves the
/// scene, and a scene with no lights left stops. A newer scene, music
/// sync or fade on a light takes it from the one playing.
///
/// - `lights.effect.save {id?, name, steps, loop?, lights}` -> `{effect}`
/// - `lights.effect.list` -> `{effects: [{..., playing: [ids]}]}`
/// - `lights.effect.remove {id}` -> `{removed}`
/// - `lights.effect.start {id, lights?}` -> `{id, lights}`
/// - `lights.effect.stop {id? | lights?}` -> `{stopped: [ids]}`
class LightEffectsCommands {
  LightEffectsCommands(
    this._bus,
    this._store, {
    this._clock,
    this.gapOf,
    this.emit,
    this.takeFrom,
  });

  final LightBus _bus;
  final JsonFileStore _store;
  final FlowClock? _clock;

  /// The pace for a light, [streamGapOf] its driver by default.
  final Duration Function(LightRig rig)? gapOf;

  /// Engine events: `lights.effect.ended {id, why}`.
  final void Function(Map<String, Object?> event)? emit;

  /// Takes a light from music sync before a scene drives it.
  final void Function(String light)? takeFrom;

  final _effects = <String, LightEffect>{};
  final _playing = <String, _EffectRun>{};
  var _loaded = false;

  Map<String, CommandHandler> get commands => {
    'lights.effect.save': save,
    'lights.effect.list': list,
    'lights.effect.remove': remove,
    'lights.effect.start': start,
    'lights.effect.stop': stop,
  };

  Future<void> _load() async {
    if (_loaded) return;
    _loaded = true;
    final json = await _store.read();
    for (final e in (json['effects'] as List? ?? const [])) {
      if (e is! Map) continue;
      try {
        final effect = LightEffect.parse(
          Map<String, Object?>.from(e),
          id: e['id'] as String?,
        );
        _effects[effect.id] = effect;
      } on ApiError {
        // A damaged entry is dropped and the rest load.
      }
    }
  }

  Future<void> _save() => _store.write({
    'effects': [for (final e in _effects.values) e.toJson()],
  });

  Future<Map<String, Object?>> save(Map<String, Object?> args) async {
    await _load();
    final id = optStringArg(args, 'id');
    final effect = LightEffect.parse(args, id: id);
    if (effect.id.isEmpty) throw ApiError('invalid', 'name is needed');
    if (id == null && _effects.containsKey(effect.id)) {
      throw ApiError(
        'exists',
        'a moving scene named ${effect.name} already exists: send its id '
            'to change it',
      );
    }
    await _rigs(effect, effect.lights);
    _effects[effect.id] = effect;
    await _save();
    return {'effect': effect.toJson()};
  }

  Future<Map<String, Object?>> list(Map<String, Object?> args) async {
    await _load();
    return {
      'effects': [
        for (final e in _effects.values)
          {
            ...e.toJson(),
            'playing': [...?_playing[e.id]?.lights],
          },
      ],
    };
  }

  Future<Map<String, Object?>> remove(Map<String, Object?> args) async {
    await _load();
    final id = stringArg(args, 'id');
    if (!_effects.containsKey(id)) {
      throw ApiError('not_found', 'no moving scene $id');
    }
    await _playing[id]?.end('removed');
    _effects.remove(id);
    await _save();
    return {'removed': id};
  }

  Future<Map<String, Object?>> start(Map<String, Object?> args) async {
    await _load();
    final id = stringArg(args, 'id');
    final effect = _effects[id];
    if (effect == null) throw ApiError('not_found', 'no moving scene $id');
    final given = args['lights'];
    if (given != null &&
        (given is! List || given.isEmpty || given.any((l) => l is! String))) {
      throw ApiError('invalid', 'lights must be a list of light ids');
    }
    final ids = given is List
        ? given.cast<String>().toSet().toList()
        : effect.lights;
    final rigs = await _rigs(effect, ids);
    await _playing[id]?.end('restarted');
    // A light plays one scene at a time: the newest takes it.
    for (final light in ids) {
      takeFrom?.call(light);
      for (final other in _playing.values.toList()) {
        other.drop(light);
      }
    }
    final run = _EffectRun(
      effect,
      _bus,
      rigs,
      clock: _clock,
      gapOf: gapOf,
      onEnd: (why) {
        _playing.remove(id);
        emit?.call({'event': 'lights.effect.ended', 'id': id, 'why': why});
      },
    );
    _playing[id] = run;
    run.play();
    return {'id': id, 'lights': ids};
  }

  Future<Map<String, Object?>> stop(Map<String, Object?> args) async {
    final id = optStringArg(args, 'id');
    final lights = args['lights'];
    if (lights != null &&
        (lights is! List || lights.any((l) => l is! String))) {
      throw ApiError('invalid', 'lights must be a list of light ids');
    }
    final stopped = <String>[];
    if (id != null) {
      if (_playing[id] case final run?) {
        await run.end('stopped');
        stopped.add(id);
      }
    } else if (lights is List) {
      for (final run in _playing.values.toList()) {
        for (final light in lights.cast<String>()) {
          if (run.drop(light) && run.lights.isEmpty) stopped.add(run.id);
        }
      }
    } else {
      for (final run in _playing.values.toList()) {
        await run.end('stopped');
        stopped.add(run.id);
      }
    }
    return {'stopped': stopped};
  }

  /// Takes [light] out of any scene playing on it, for another runtime
  /// about to drive it.
  void drop(String light) {
    for (final run in _playing.values.toList()) {
      run.drop(light);
    }
  }

  /// The lights [ids] for [effect]: each a colour light, since every step
  /// is shown as a colour where the light has no white of its own.
  Future<Map<String, LightRig>> _rigs(
    LightEffect effect,
    List<String> ids,
  ) async {
    final out = <String, LightRig>{};
    for (final id in ids) {
      final rig = await _bus.light(id);
      if (rig == null) throw ApiError('not_found', 'no light $id');
      if (rig.rgb == null) {
        throw ApiError('invalid', '${rig.name} is not a colour light');
      }
      out[id] = rig;
    }
    return out;
  }

  /// Stops every scene, for the engine closing.
  Future<void> close() async {
    for (final run in _playing.values.toList()) {
      await run.end('closed');
    }
  }
}

class _EffectRun {
  _EffectRun(
    this.effect,
    this._bus,
    Map<String, LightRig> rigs, {
    FlowClock? clock,
    Duration Function(LightRig rig)? gapOf,
    required this.onEnd,
  }) : _clock = clock ?? const SystemFlowClock() {
    for (final rig in rigs.values) {
      _streamers[rig.id] = LightStreamer(
        rig,
        (capability, params) =>
            _bus.send(rig.id, capability, params, by: effectBy),
        gap: gapOf?.call(rig) ?? streamGapOf(rig.manifest),
      );
    }
    _watch = TakeOverWatch(_bus, effectBy, (light, _) => drop(light));
    _watch.watched.addAll(rigs);
  }

  final LightEffect effect;
  final LightBus _bus;
  final FlowClock _clock;
  final void Function(String why) onEnd;
  final _streamers = <String, LightStreamer>{};
  late final TakeOverWatch _watch;
  final _token = CancelToken();
  var _ended = false;
  String? _why;

  String get id => effect.id;
  Iterable<String> get lights => _streamers.keys;

  void play() => unawaited(_loop());

  Future<void> _loop() async {
    var why = 'done';
    try {
      final steps = effect.steps;
      var from = steps.first.look;
      var first = true;
      do {
        for (final step in steps) {
          final to = step.look;
          if (step.fadeMs > 0 && !first) {
            await _change(from, to, Duration(milliseconds: step.fadeMs));
          } else {
            _show(to);
          }
          first = false;
          from = to;
          if (step.holdMs > 0) {
            await _clock.sleep(Duration(milliseconds: step.holdMs), _token);
          }
        }
      } while (effect.loop && _streamers.isNotEmpty);
    } on RunCancelled {
      why = 'stopped';
    } finally {
      await _finish(why);
    }
  }

  /// Moves every light from [from] to [to] over [over], a point at the
  /// pace of the quickest light: the streamers hold back for the slower.
  Future<void> _change(LightLook from, LightLook to, Duration over) async {
    final quickest = _streamers.values
        .map((s) => s.gap)
        .fold<Duration>(over, (a, b) => a < b ? a : b);
    final count = math.max(
      1,
      math.min(
        over.inMilliseconds ~/ math.max(1, quickest.inMilliseconds),
        100,
      ),
    );
    final each = Duration(milliseconds: over.inMilliseconds ~/ count);
    for (var i = 1; i <= count; i++) {
      await _clock.sleep(each, _token);
      _show(LightLook.mix(from, to, i / count));
    }
  }

  void _show(LightLook look) {
    for (final s in _streamers.values) {
      s.push(look);
    }
  }

  /// Takes [light] out of this scene. True when it was in it.
  bool drop(String light) {
    final s = _streamers.remove(light);
    if (s == null) return false;
    s.close();
    _watch.watched.remove(light);
    if (_streamers.isEmpty) {
      _why ??= 'no_lights';
      _token.cancel();
    }
    return true;
  }

  Future<void> end(String why) async {
    if (_ended) return;
    _why ??= why;
    _token.cancel();
    await _finish(why);
  }

  Future<void> _finish(String why) async {
    if (_ended) return;
    _ended = true;
    for (final s in _streamers.values) {
      s.close();
    }
    await _watch.close();
    onEnd(_why ?? why);
  }
}
