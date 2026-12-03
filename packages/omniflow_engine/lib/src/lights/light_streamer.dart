import 'dart:async';
import 'dart:math' as math;

import 'light_rig.dart';

/// What a light shows: a colour or a white temperature, at a brightness
/// in percent (1 to 100).
class LightLook {
  const LightLook({this.rgb, this.kelvin, required this.brightness});

  final Rgb? rgb;
  final num? kelvin;
  final num brightness;

  /// [a] at [t] (0 to 1) of the way to [b]. A colour and a white do not
  /// mix, so the look changes half way.
  static LightLook mix(LightLook a, LightLook b, double t) {
    final bri = a.brightness + (b.brightness - a.brightness) * t;
    if (a.rgb != null && b.rgb != null) {
      return LightLook(rgb: mixRgb(a.rgb!, b.rgb!, t), brightness: bri);
    }
    if (a.kelvin != null && b.kelvin != null) {
      return LightLook(
        kelvin: a.kelvin! + (b.kelvin! - a.kelvin!) * t,
        brightness: bri,
      );
    }
    final side = t < 0.5 ? a : b;
    return LightLook(rgb: side.rgb, kelvin: side.kelvin, brightness: bri);
  }

  /// Whether [other] looks the same to the eye: brightness within 3% and
  /// each colour channel within 8 of 255.
  bool near(LightLook other) {
    if ((brightness - other.brightness).abs() >= 3) return false;
    if (rgb != null && other.rgb != null) {
      return (rgb!.r - other.rgb!.r).abs() < 8 &&
          (rgb!.g - other.rgb!.g).abs() < 8 &&
          (rgb!.b - other.rgb!.b).abs() < 8;
    }
    if (kelvin != null && other.kelvin != null) {
      return (kelvin! - other.kelvin!).abs() < 50;
    }
    return rgb == null && other.rgb == null && kelvin == null;
  }

  Map<String, Object?> toJson() => {
    if (rgb != null) 'color': rgbToHex(rgb!),
    if (kelvin != null) 'kelvin': kelvin!.round(),
    'brightness': brightness.round(),
  };
}

/// A white temperature as the nearest colour, for a colour light with no
/// white channel of its own (Tanner Helland's fit to the black-body curve).
Rgb rgbOfKelvin(num kelvin) {
  final t = kelvin.clamp(1000, 40000) / 100;
  double r, g, b;
  if (t <= 66) {
    r = 255;
    g = 99.4708025861 * math.log(t) - 161.1195681661;
    b = t <= 19 ? 0 : 138.5177312231 * math.log(t - 10) - 305.0447927307;
  } else {
    r = 329.698727446 * math.pow(t - 60, -0.1332047592);
    g = 288.1221695283 * math.pow(t - 60, -0.0755148492);
    b = 255;
  }
  int byte(double v) => v.round().clamp(0, 255);
  return (r: byte(r), g: byte(g), b: byte(b));
}

/// The commands that put [rig] in [look], by capability: one when the
/// colour or white command takes the brightness too, else two.
Map<String, Map<String, Object?>> lookCommands(LightRig rig, LightLook look) {
  final pct = look.brightness.clamp(1, 100);
  final out = <String, Map<String, Object?>>{};
  if (look.kelvin != null && rig.colorTemp != null) {
    out[rig.colorTemp!.id] = rig.tempParams(
      rig.tempFromKelvin(look.kelvin!),
      percent: pct,
    );
  } else if (rig.rgb != null && (look.rgb != null || look.kelvin != null)) {
    out[rig.rgb!.id] = rig.rgbParams(
      look.rgb ?? rgbOfKelvin(look.kelvin!),
      percent: pct,
    );
  }
  final together = out.values.any((m) => m.containsKey('brightness'));
  if (!together && rig.brightness != null) {
    out[rig.brightness!.id] = {'value': rig.brightnessFromPercent(pct)};
  }
  return out;
}

/// Sends looks to one light no faster than it takes them: a look pushed
/// while a command is on its way, or sooner than [gap] after the last,
/// waits, and only the newest waiting look is sent. A look that would not
/// show (the same as the last sent) is dropped.
class LightStreamer {
  LightStreamer(
    this.rig,
    this._send, {
    required this.gap,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final LightRig rig;
  final Future<void> Function(String capability, Map<String, Object?> params)
  _send;

  /// The least time between two looks.
  final Duration gap;
  final DateTime Function() _now;

  LightLook? _pending;
  LightLook? _last;
  Map<String, Map<String, Object?>> _lastCommands = const {};
  DateTime? _lastAt;
  Timer? _timer;
  var _busy = false;
  var _closed = false;

  /// How many commands went out, and how many failed.
  var sent = 0;
  var failed = 0;

  LightLook? get last => _last;

  void push(LightLook look) {
    if (_closed) return;
    _pending = look;
    _pump();
  }

  void _pump() {
    final look = _pending;
    if (_closed || _busy || look == null) return;
    final last = _last;
    if (last != null && look.near(last) && _timer == null) {
      _pending = null;
      return;
    }
    final since = _lastAt == null ? gap : _now().difference(_lastAt!);
    if (since < gap) {
      _timer ??= Timer(gap - since, () {
        _timer = null;
        _pump();
      });
      return;
    }
    _pending = null;
    _busy = true;
    _deliver(look).whenComplete(() {
      _busy = false;
      _lastAt = _now();
      _pump();
    });
  }

  Future<void> _deliver(LightLook look) async {
    final commands = lookCommands(rig, look);
    try {
      for (final e in commands.entries) {
        final before = _lastCommands[e.key];
        if (before != null && _sameParams(before, e.value)) continue;
        await _send(e.key, e.value);
        sent++;
      }
      _last = look;
      _lastCommands = commands;
    } catch (_) {
      // A dropped packet or a busy bulb: the next look tries again.
      failed++;
    }
  }

  static bool _sameParams(Map<String, Object?> a, Map<String, Object?> b) =>
      a.length == b.length && b.entries.every((e) => a[e.key] == e.value);

  /// Waits for the look on its way, if any.
  Future<void> idle() async {
    while (_busy) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  void close() {
    _closed = true;
    _timer?.cancel();
    _timer = null;
    _pending = null;
  }
}
