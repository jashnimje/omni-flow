import 'dart:async';
import 'dart:math' as math;

import '../dag/fade_step.dart' show fadeMinutesMax, fadeMinutesMin;
import 'light_rig.dart';

/// Where a fade ends: a brightness in percent (0 fades out and turns the
/// light off), a white temperature in kelvin or a colour, over [duration].
class FadeTarget {
  const FadeTarget({
    this.brightness,
    this.kelvin,
    this.rgb,
    required this.duration,
  });

  /// A fade step's node config: `{brightness?, kelvin?, color?, minutes}`.
  factory FadeTarget.of(Map<String, Object?> config) => FadeTarget(
    brightness: config['brightness'] as num?,
    kelvin: config['kelvin'] as num?,
    rgb: rgbFromHex(config['color']),
    duration: Duration(
      milliseconds: ((config['minutes'] as num) * 60000).round(),
    ),
  );

  final num? brightness;
  final num? kelvin;
  final Rgb? rgb;
  final Duration duration;

  bool get turnsOff => brightness != null && brightness! <= 0;
}

/// One command time of a fade: the look the light takes [at] after the
/// start, in its own units.
class FadePoint {
  const FadePoint(this.at, {this.brightness, this.temp, this.rgb});

  final Duration at;
  final num? brightness;
  final num? temp;
  final Rgb? rgb;

  @override
  String toString() =>
      'FadePoint(${at.inMilliseconds} ms, bri $brightness, temp $temp, '
      'rgb $rgb)';
}

/// A fade worked out for one light: the points to send, and whether it
/// turns the light off at the end.
class FadePlan {
  const FadePlan(this.points, {required this.every, this.thenOff = false});

  final List<FadePoint> points;

  /// The time between two points.
  final Duration every;
  final bool thenOff;
}

/// Why a light cannot take [target], in words, or null when it can.
String? fadeProblem(LightRig rig, FadeTarget target) {
  if (target.brightness != null && rig.brightness == null) {
    return '${rig.name} has no brightness to fade';
  }
  if (target.kelvin != null && rig.colorTemp == null) {
    return '${rig.name} has no white temperature to fade';
  }
  if (target.rgb != null && rig.rgb == null) {
    return '${rig.name} has no colour to fade';
  }
  final minutes = target.duration.inMilliseconds / 60000;
  if (minutes < fadeMinutesMin || minutes > fadeMinutesMax) {
    return 'a fade takes $fadeMinutesMin minute to 24 hours';
  }
  return null;
}

/// The points that take [rig] from [state] to [target], about one for
/// each percent of change, never closer together than the light takes
/// commands ([fadeGapOf], doubled when a step needs two commands), so a
/// long fade sends few. A light that is off starts at its lowest
/// brightness, sent at once. A reading the light does not report (a Hue
/// colour) starts at the target.
FadePlan planFade(LightRig rig, Map<String, Object?> state, FadeTarget target) {
  final on = rig.isOn(state) != false;
  num? reading(String? key) => key == null
      ? null
      : state[key] is num
      ? state[key] as num
      : null;

  num? fromBri, toBri;
  if (target.brightness != null) {
    final current = reading(rig.brightnessKey);
    fromBri = !on ? rig.lowestBrightness : current ?? rig.highestBrightness;
    toBri = target.turnsOff
        ? rig.lowestBrightness
        : math.max(
            rig.brightnessFromPercent(target.brightness!),
            rig.lowestBrightness,
          );
  }
  num? fromTemp, toTemp;
  if (target.kelvin != null) {
    toTemp = rig.tempFromKelvin(target.kelvin!);
    fromTemp = reading(rig.colorTempKey) ?? toTemp;
  }
  Rgb? fromRgb, toRgb;
  if (target.rgb != null) {
    toRgb = target.rgb;
    fromRgb = rig.rgbOf(state) ?? toRgb;
  }

  double share(num? a, num? b, num? lo, num? hi) {
    if (a == null || b == null) return 0;
    final range = ((hi ?? 100) - (lo ?? 0)).abs();
    return range == 0 ? 0 : ((b - a).abs() / range).toDouble();
  }

  final briSpec = rig.brightness?.params['value'];
  final tempSpec = rig.colorTemp?.params['value'];
  final change = [
    share(fromBri, toBri, briSpec?.min, briSpec?.max),
    share(fromTemp, toTemp, tempSpec?.min, tempSpec?.max),
    if (fromRgb != null && toRgb != null)
      [
            (fromRgb.r - toRgb.r).abs(),
            (fromRgb.g - toRgb.g).abs(),
            (fromRgb.b - toRgb.b).abs(),
          ].reduce(math.max) /
          255,
  ].fold<double>(0, math.max);

  final perStep =
      (target.brightness != null && (toTemp != null || toRgb != null))
      ? ((toRgb != null && rig.rgbTakesBrightness) ||
                (toTemp != null && toRgb == null && rig.tempTakesBrightness)
            ? 1
            : 2)
      : 1;
  final gap = fadeGapOf(rig.manifest) * perStep;
  final wanted = math.max(1, (change * 100).ceil());
  final room = math.max(
    1,
    target.duration.inMilliseconds ~/ gap.inMilliseconds,
  );
  final count = math.min(wanted, room);
  final every = Duration(milliseconds: target.duration.inMilliseconds ~/ count);

  num? at(num? a, num? b, double t, bool whole) {
    if (a == null || b == null) return null;
    final v = a + (b - a) * t;
    return whole ? v.round() : v;
  }

  final briWhole = briSpec?.integer ?? true;
  final tempWhole = tempSpec?.integer ?? true;
  final points = <FadePoint>[
    // A light that is off comes on at its lowest, so it does not wait a
    // whole step dark, nor flash at its last brightness.
    if (!on && fromBri != null)
      FadePoint(
        Duration.zero,
        brightness: fromBri,
        temp: fromTemp,
        rgb: fromRgb,
      ),
    for (var i = 1; i <= count; i++)
      FadePoint(
        i == count ? target.duration : every * i,
        brightness: i == count
            ? toBri
            : at(fromBri, toBri, i / count, briWhole),
        temp: i == count ? toTemp : at(fromTemp, toTemp, i / count, tempWhole),
        rgb: toRgb == null
            ? null
            : i == count
            ? toRgb
            : mixRgb(fromRgb!, toRgb, i / count),
      ),
  ];
  return FadePlan(points, every: every, thenOff: target.turnsOff);
}

/// Runs fade steps. A fade ends when it reaches its target, when its run
/// is cancelled (the sleep it is given throws), when someone else
/// commands the light (it stops rather than fights), or when a newer fade
/// takes the same light.
class LightFader {
  LightFader(this._bus, {this.retries = 3});

  final LightBus _bus;

  /// How many sends in a row may fail before the fade fails: a dropped
  /// UDP packet in a half-hour fade should not end it.
  final int retries;

  /// The fade running on each light, so a newer one ends it.
  final _running = <String, Completer<String>>{};

  /// Light ids fading now.
  Set<String> get fading => _running.keys.toSet();

  /// Fades the light `config['deviceId']` as the node config says, marked
  /// as sent by [flowId]. [sleep] waits in the run's own time, and throws
  /// when the run is cancelled.
  Future<Map<String, Object?>> fade(
    Map<String, Object?> config, {
    String? flowId,
    required Future<void> Function(Duration wait) sleep,
  }) async {
    final id = '${config['deviceId']}';
    final rig = await _bus.light(id);
    if (rig == null) throw StateError('$id is not a light with levels');
    final target = FadeTarget.of(config);
    if (fadeProblem(rig, target) case final problem?) {
      throw StateError(problem);
    }
    final state = rig.device.state;
    if (rig.isOn(state) == false && target.brightness == null) {
      return {'light': id, 'ended': 'off', 'sent': 0};
    }
    final plan = planFade(rig, state, target);
    final by = flowId ?? 'fade';

    final older = _running.remove(id);
    if (older != null && !older.isCompleted) older.complete('replaced');
    final stop = Completer<String>();
    _running[id] = stop;
    String? takenBy;
    final watch = TakeOverWatch(
      _bus,
      by,
      (_, who) {
        takenBy = who;
        if (!stop.isCompleted) stop.complete('taken');
      },
      reported: (r, now) => _changedByHand(r, now, _lastSent),
    )..watched[id] = rig;

    var sent = 0;
    var failures = 0;
    var last = <String, Object?>{};
    var elapsed = Duration.zero;
    try {
      for (final p in plan.points) {
        final wait = p.at - elapsed;
        if (wait > Duration.zero) {
          final ended = await Future.any<String?>([
            sleep(wait).then((_) => null),
            stop.future,
          ]);
          if (ended != null) return _ended(id, ended, sent, plan, takenBy);
        }
        elapsed = p.at;
        if (stop.isCompleted) {
          return _ended(id, await stop.future, sent, plan, takenBy);
        }
        try {
          final out = await _send(rig, p, last, by);
          sent += out.$1;
          last = out.$2;
          failures = 0;
        } catch (e) {
          if (++failures > retries) rethrow;
        }
      }
      if (plan.thenOff && rig.power != null && !stop.isCompleted) {
        await _bus.send(id, rig.power!.id, {'value': false}, by: by);
        sent++;
      }
      return _ended(id, 'reached', sent, plan, takenBy);
    } finally {
      if (identical(_running[id], stop)) {
        _running.remove(id);
        _lastSent.remove(id);
      }
      await watch.close();
    }
  }

  /// What was last sent to each light, by state key, so a report that
  /// shows it back is not mistaken for a change by hand.
  final _lastSent = <String, Map<String, Object?>>{};

  static Map<String, Object?> _ended(
    String id,
    String ended,
    int sent,
    FadePlan plan,
    String? by,
  ) => {
    'light': id,
    'ended': ended,
    'sent': sent,
    'steps': plan.points.length,
    'everyMs': plan.every.inMilliseconds,
    if (ended == 'taken' && by != null) 'by': by,
  };

  /// Sends what changed since [last]: one command when the colour or white
  /// command takes the brightness too. Returns how many were sent and what
  /// was sent, by capability.
  Future<(int, Map<String, Object?>)> _send(
    LightRig rig,
    FadePoint p,
    Map<String, Object?> last,
    String by,
  ) async {
    final pct = p.brightness == null
        ? null
        : rig.brightnessPercent(p.brightness!);
    final next = <String, Map<String, Object?>>{};
    if (p.rgb != null) {
      next[rig.rgb!.id] = rig.rgbParams(p.rgb!, percent: pct);
    } else if (p.temp != null) {
      next[rig.colorTemp!.id] = rig.tempParams(p.temp!, percent: pct);
    }
    final together = next.values.any((m) => m.containsKey('brightness'));
    if (p.brightness != null && !together) {
      next[rig.brightness!.id] = {'value': p.brightness};
    }
    var count = 0;
    final out = <String, Object?>{...last};
    for (final e in next.entries) {
      if (_same(last[e.key], e.value)) continue;
      await _bus.send(rig.id, e.key, e.value, by: by);
      out[e.key] = e.value;
      count++;
    }
    _lastSent[rig.id] = {
      ?rig.brightnessKey: ?p.brightness,
      ?rig.colorTempKey: ?p.temp,
    };
    return (count, out);
  }

  static bool _same(Object? a, Map<String, Object?> b) =>
      a is Map &&
      a.length == b.length &&
      b.entries.every((e) => a[e.key] == e.value);

  /// A level the light reported that is neither near what the fade sent
  /// last nor near where it was, so someone set it by hand (its own app or
  /// a remote).
  static bool _changedByHand(
    LightRig rig,
    Map<String, Object?> now,
    Map<String, Map<String, Object?>> sent,
  ) {
    final mine = sent[rig.id];
    if (mine == null) return false;
    bool moved(String? key, num? range) {
      if (key == null || !mine.containsKey(key)) return false;
      final a = mine[key];
      final b = now[key];
      if (a is! num || b is! num) return false;
      return (a - b).abs() > math.max(1, (range ?? 100) * 0.05);
    }

    final bri = rig.brightness?.params['value'];
    final temp = rig.colorTemp?.params['value'];
    return moved(rig.brightnessKey, (bri?.max ?? 100) - (bri?.min ?? 0)) ||
        moved(rig.colorTempKey, (temp?.max ?? 100) - (temp?.min ?? 0));
  }
}
