import 'dart:async';
import 'dart:math' as math;

import '../devices/board.dart' show manifestFor;
import '../devices/device.dart';
import '../devices/device_service.dart';
import '../manifest/capability.dart';
import '../manifest/derivations.dart';
import '../manifest/driver_manifest.dart';
import '../manifest/driver_registry.dart';
import '../manifest/param_spec.dart';

/// A colour as red, green and blue, 0 to 255 each.
typedef Rgb = ({int r, int g, int b});

/// `#rrggbb` as a colour, or null when it is not one.
Rgb? rgbFromHex(Object? hex) {
  if (hex is! String) return null;
  final m = RegExp(r'^#?([0-9a-fA-F]{6})$').firstMatch(hex.trim());
  if (m == null) return null;
  final v = int.parse(m.group(1)!, radix: 16);
  return (r: v >> 16 & 0xff, g: v >> 8 & 0xff, b: v & 0xff);
}

/// [c] as `#rrggbb`.
String rgbToHex(Rgb c) =>
    '#${[c.r, c.g, c.b].map((v) => v.toRadixString(16).padLeft(2, '0')).join()}';

/// Hue (0 to 360) and saturation and value (0 to 1) as a colour.
Rgb rgbFromHsv(double hue, double saturation, double value) {
  final h = (hue % 360 + 360) % 360 / 60;
  final c = value * saturation;
  final x = c * (1 - ((h % 2) - 1).abs());
  final (r, g, b) = switch (h.floor()) {
    0 => (c, x, 0.0),
    1 => (x, c, 0.0),
    2 => (0.0, c, x),
    3 => (0.0, x, c),
    4 => (x, 0.0, c),
    _ => (c, 0.0, x),
  };
  final m = value - c;
  int byte(double v) => ((v + m) * 255).round().clamp(0, 255);
  return (r: byte(r), g: byte(g), b: byte(b));
}

/// How far [from] is from [to] at [t] (0 to 1), channel by channel.
Rgb mixRgb(Rgb from, Rgb to, double t) {
  int mix(int a, int b) => (a + (b - a) * t).round().clamp(0, 255);
  return (r: mix(from.r, to.r), g: mix(from.g, to.g), b: mix(from.b, to.b));
}

/// The parts of a light that take levels, read from its driver: power,
/// brightness (or a dimmer), white temperature and colour, each with the
/// range its manifest declares, and the transport that says how fast it
/// takes commands.
class LightRig {
  LightRig._(
    this.device,
    this.manifest, {
    required this.power,
    required this.brightness,
    required this.colorTemp,
    required this.rgb,
  });

  /// The light [device] is, or null when its driver has no level to set.
  static LightRig? of(Device device, DriverManifest? manifest) {
    if (manifest == null) return null;
    CapabilitySpec? named(String id, Set<CapabilityType> types) {
      final c = manifest.capability(id);
      return c != null && types.contains(c.type) ? c : null;
    }

    final power = named('power', {CapabilityType.toggle});
    final brightness =
        named('brightness', {CapabilityType.level}) ??
        named('dimmer', {CapabilityType.level});
    final colorTemp = named('color_temp', {
      CapabilityType.colorTemp,
      CapabilityType.level,
    });
    final rgb =
        named('rgb', {CapabilityType.colorRgb}) ??
        manifest.capabilities
            .where((c) => c.type == CapabilityType.colorRgb)
            .firstOrNull;
    if (brightness == null && colorTemp == null && rgb == null) return null;
    return LightRig._(
      device,
      manifest,
      power: power,
      brightness: brightness,
      colorTemp: colorTemp,
      rgb: rgb,
    );
  }

  final Device device;
  final DriverManifest manifest;
  final CapabilitySpec? power;
  final CapabilitySpec? brightness;
  final CapabilitySpec? colorTemp;
  final CapabilitySpec? rgb;

  String get id => device.id;
  String get name => device.name;
  TransportType get transport => manifest.transport.type;

  String? get powerKey => stateKeyOf(power?.stateJsonPath);
  String? get brightnessKey => stateKeyOf(brightness?.stateJsonPath);
  String? get colorTempKey => stateKeyOf(colorTemp?.stateJsonPath);

  /// Whether the colour command takes a brightness of its own, so one
  /// command sets both.
  bool get rgbTakesBrightness => rgb?.params.containsKey('brightness') ?? false;
  bool get tempTakesBrightness =>
      colorTemp?.params.containsKey('brightness') ?? false;

  /// Whether [state] says the light is on. Null when it does not say.
  bool? isOn(Map<String, Object?> state) {
    final key = powerKey;
    if (key == null) return null;
    final v = power!.fromDevice(state[key]);
    return v is bool ? v : null;
  }

  /// The lowest brightness the light takes, in its own units, above zero.
  num get lowestBrightness {
    final spec = brightness?.params['value'];
    final min = spec?.min ?? 0;
    return min > 0 ? min : (spec?.integer ?? true ? 1 : 0.01);
  }

  num get highestBrightness => brightness?.params['value']?.max ?? 100;

  /// [percent] (0 to 100) in the light's brightness units.
  num brightnessFromPercent(num percent) =>
      _inRange(brightness!.params['value'], percent);

  /// A brightness in the light's own units as a percent, 0 to 100.
  double brightnessPercent(num value) {
    final max = highestBrightness;
    return max <= 0 ? 0 : (value / max * 100).clamp(0, 100).toDouble();
  }

  /// [kelvin] in the light's white temperature units: kelvin, mireds, or
  /// a warm-to-cool scale with no unit (Tuya's 0 to 1000).
  num tempFromKelvin(num kelvin) {
    final cap = colorTemp!;
    final spec = cap.params['value'];
    if (spec == null) return kelvin.round();
    final unit = spec.unit?.toLowerCase();
    num v;
    if (unit == 'mired' || unit == 'mireds') {
      v = 1e6 / kelvin;
    } else if (unit == 'k' || cap.type == CapabilityType.colorTemp) {
      v = kelvin;
    } else {
      final lo = spec.min ?? 0;
      final hi = spec.max ?? 100;
      final f = ((kelvin - _scaleWarmK) / (_scaleCoolK - _scaleWarmK)).clamp(
        0.0,
        1.0,
      );
      v = lo + (hi - lo) * f;
    }
    return _fit(spec, v);
  }

  /// The colour the light shows now, when its state says: WiZ and WLED
  /// report `r`, `g`, `b`, and a Tuya bulb its HSV hex. Null otherwise (a
  /// Hue light reports a CIE point, which carries no brightness).
  Rgb? rgbOf(Map<String, Object?> state) {
    final channels = [state['r'], state['g'], state['b']];
    if (channels.every((v) => v is num) &&
        channels.any((v) => (v as num) > 0)) {
      int byte(Object? v) => (v as num).round().clamp(0, 255);
      return (r: byte(state['r']), g: byte(state['g']), b: byte(state['b']));
    }
    final cap = rgb;
    if (cap != null && cap.derive.contains(ParamDerivation.tuyaHsv)) {
      final hsv = state[stateKeyOf(cap.stateJsonPath)];
      if (hsv is String && RegExp(r'^[0-9a-fA-F]{12}$').hasMatch(hsv)) {
        final h = int.parse(hsv.substring(0, 4), radix: 16).toDouble();
        final s = int.parse(hsv.substring(4, 8), radix: 16) / 1000;
        return rgbFromHsv(h, s.clamp(0, 1), 1);
      }
    }
    return null;
  }

  /// The params of a colour command for [c] at [percent] brightness, when
  /// the colour command takes one.
  Map<String, Object?> rgbParams(Rgb c, {num? percent}) => {
    'r': c.r,
    'g': c.g,
    'b': c.b,
    if (percent != null && rgbTakesBrightness)
      'brightness': _inRange(rgb!.params['brightness'], percent),
  };

  /// The params of a white command for [value] (its own units) at
  /// [percent] brightness, when the white command takes one.
  Map<String, Object?> tempParams(num value, {num? percent}) => {
    'value': value,
    if (percent != null && tempTakesBrightness)
      'brightness': _inRange(colorTemp!.params['brightness'], percent),
  };

  static const _scaleWarmK = 2700;
  static const _scaleCoolK = 6500;

  static num _fit(ParamSpec spec, num v) {
    var out = v;
    if (spec.min case final num min when out < min) out = min;
    if (spec.max case final num max when out > max) out = max;
    return spec.integer ? out.round() : out;
  }

  /// [percent] of [spec]'s top, inside its range.
  static num _inRange(ParamSpec? spec, num percent) {
    if (spec == null) return percent.round();
    final max = spec.max ?? 100;
    return _fit(spec, max * percent / 100);
  }
}

/// The least time between two commands to one light, so a fade never
/// sends faster than about one a second, and a slower transport (a Tuya
/// session) less often. A manifest may say `transport.commandsPerSecond`.
Duration fadeGapOf(DriverManifest manifest) {
  final own = _ownRate(manifest);
  if (own != null) {
    return Duration(milliseconds: math.max(1000, (1000 / own).round()));
  }
  return manifest.transport.type == TransportType.tuya
      ? const Duration(seconds: 2)
      : const Duration(seconds: 1);
}

/// The least time between two commands while a light follows music or
/// plays a moving scene: a WiZ bulb over UDP and an ESPHome light take
/// about ten a second, an MQTT light five, a Hue bridge and a Tuya
/// session two.
Duration streamGapOf(DriverManifest manifest) {
  final own = _ownRate(manifest);
  if (own != null) {
    return Duration(milliseconds: math.max(50, (1000 / own).round()));
  }
  return switch (manifest.transport.type) {
    TransportType.udp ||
    TransportType.esphome => const Duration(milliseconds: 100),
    TransportType.mqtt => const Duration(milliseconds: 200),
    TransportType.http ||
    TransportType.tuya => const Duration(milliseconds: 500),
    _ => const Duration(seconds: 1),
  };
}

num? _ownRate(DriverManifest manifest) {
  final v = manifest.transport.options['commandsPerSecond'];
  return v is num && v > 0 ? v : null;
}

/// What the light runtimes reach: the lights, a command to one, and every
/// change to a device with who made it.
abstract interface class LightBus {
  /// The light [id] as it is now, or null when there is none or it has no
  /// level to set.
  Future<LightRig?> light(String id);

  /// Sends [capability] with [params] to [id], marked as sent [by].
  Future<void> send(
    String id,
    String capability,
    Map<String, Object?> params, {
    required String by,
  });

  Stream<DeviceStateChanged> get changes;
}

/// The engine's devices as a [LightBus]. Commands never start a pairing:
/// fades, scenes and music run unattended.
class DeviceLightBus implements LightBus {
  DeviceLightBus(this._registry, this._devices);

  final DriverRegistry _registry;
  final DeviceService _devices;

  @override
  Future<LightRig?> light(String id) async {
    final d = await _devices.device(id);
    return d == null ? null : LightRig.of(d, manifestFor(_registry, d));
  }

  @override
  Future<void> send(
    String id,
    String capability,
    Map<String, Object?> params, {
    required String by,
  }) => _devices.invoke(id, capability, params, allowPairing: false, by: by);

  @override
  Stream<DeviceStateChanged> get changes => _devices.events;
}

/// Watches the lights a runtime drives, and says when one was commanded
/// by someone else: a person, an agent or another automation, or the light
/// itself turning off (a wall switch, its own app).
///
/// [reported] decides for a change the light reported itself (a poll or a
/// push, with no sender): by default only turning off counts.
class TakeOverWatch {
  TakeOverWatch(this._bus, this._by, this._onTaken, {this.reported}) {
    _sub = _bus.changes.listen(_seen);
  }

  final LightBus _bus;
  final String _by;
  final void Function(String id, String? by) _onTaken;
  final bool Function(LightRig rig, Map<String, Object?> state)? reported;
  late final StreamSubscription<DeviceStateChanged> _sub;

  /// The lights being watched, with the parts that read them.
  final watched = <String, LightRig>{};

  void _seen(DeviceStateChanged e) {
    final rig = watched[e.device.id];
    if (rig == null || e.by == _by) return;
    if (e.by != null) {
      _onTaken(e.device.id, e.by);
    } else if (rig.isOn(e.device.state) == false ||
        (reported?.call(rig, e.device.state) ?? false)) {
      _onTaken(e.device.id, null);
    }
  }

  Future<void> close() => _sub.cancel();
}
