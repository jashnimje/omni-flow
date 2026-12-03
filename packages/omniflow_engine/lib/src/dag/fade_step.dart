import '../devices/wiz_scenes.dart' show colourWords, whiteWords;
import '../manifest/capability.dart';
import '../manifest/validation.dart';
import 'node_types.dart';

/// The shortest and longest fade, in minutes.
const fadeMinutesMin = 1;
const fadeMinutesMax = 1440;

/// The warmest and coolest white a fade may ask for, in kelvin.
const fadeKelvinMin = 1000;
const fadeKelvinMax = 10000;

final _hex = RegExp(r'^#[0-9a-fA-F]{6}$');
final _thing = RegExp(r'^[a-z][a-z0-9_]*$');

/// The brightness capability a fade drives on a light: `brightness`, or a
/// `dimmer` (Tasmota), each a level.
const fadeBrightnessCapabilities = ['brightness', 'dimmer'];

/// A rule's fade step, checked, in its stored form:
/// `{"fade": {"lights": [id], "brightness"?: 0..100, "kelvin"?: n,
/// "color"?: "#rrggbb", "minutes": 1..1440}}`. `light` with one id is
/// taken for `lights`. A brightness of 0 fades the light out and turns it
/// off. A colour and a white temperature do not go together.
Map<String, Object?>? normalizeFadeStep(
  Object? value,
  String at,
  IssueCollector issues,
) {
  if (value is! Map) {
    issues.add(
      at,
      'must be {"lights": ["lamp"], "brightness": 20, "minutes": 30}',
    );
    return null;
  }
  final f = Map<String, Object?>.from(value);
  for (final k in f.keys) {
    if (!const {
      'light',
      'lights',
      'brightness',
      'kelvin',
      'color',
      'minutes',
    }.contains(k)) {
      issues.add('$at.$k', 'is not part of a fade step');
    }
  }
  final one = f['light'];
  final raw = f['lights'] ?? (one == null ? null : [one]);
  if (f.containsKey('light') && f.containsKey('lights')) {
    issues.add('$at.light', 'give light or lights, not both');
  }
  final lights = <String>[];
  if (raw is! List || raw.isEmpty) {
    issues.add('$at.lights', 'needs at least one light');
  } else {
    for (var i = 0; i < raw.length; i++) {
      final id = raw[i];
      if (id is! String || !_thing.hasMatch(id)) {
        issues.add('$at.lights[$i]', 'must be a light id, like desk_lamp');
      } else if (!lights.contains(id)) {
        lights.add(id);
      }
    }
  }
  final brightness = f['brightness'];
  if (brightness != null &&
      (brightness is! int || brightness < 0 || brightness > 100)) {
    issues.add('$at.brightness', 'must be a whole percent, 0 to 100');
  }
  final kelvin = f['kelvin'];
  if (kelvin != null &&
      (kelvin is! int || kelvin < fadeKelvinMin || kelvin > fadeKelvinMax)) {
    issues.add(
      '$at.kelvin',
      'must be whole kelvin, $fadeKelvinMin to $fadeKelvinMax',
    );
  }
  final color = f['color'];
  if (color != null && (color is! String || !_hex.hasMatch(color))) {
    issues.add('$at.color', 'must be a colour like #ff8800');
  }
  if (kelvin != null && color != null) {
    issues.add('$at.color', 'fades to a colour or a white, not both');
  }
  if (brightness == null && kelvin == null && color == null) {
    issues.add(at, 'needs a brightness, a white temperature or a colour');
  }
  final minutes = f['minutes'];
  if (minutes is! int || minutes < fadeMinutesMin || minutes > fadeMinutesMax) {
    issues.add(
      '$at.minutes',
      'must be whole minutes, $fadeMinutesMin to $fadeMinutesMax (24 hours)',
    );
  }
  return {
    'fade': {
      'lights': lights,
      'brightness': ?brightness,
      'kelvin': ?kelvin,
      if (color is String) 'color': color.toLowerCase(),
      'minutes': minutes,
    },
  };
}

/// The ids a fade step names, from `lights` or `light`.
List<String> fadeLights(Map<Object?, Object?> fade) {
  final raw = fade['lights'] ?? fade['light'];
  return [
    if (raw is String) raw,
    if (raw is List)
      for (final id in raw)
        if (id is String) id,
  ];
}

/// The config of the `light_fade` node for [light], from a fade step's
/// body: `{deviceId, brightness?, kelvin?, color?, minutes}`.
Map<String, Object?> fadeNodeConfig(Map<Object?, Object?> fade, String light) =>
    {
      'deviceId': light,
      'brightness': ?fade['brightness'],
      'kelvin': ?fade['kelvin'],
      'color': ?fade['color'],
      'minutes': fade['minutes'],
    };

/// Checks a `light_fade` node: one light that exists and has each level
/// the fade sets, a target, and 1 minute to 24 hours.
void checkFadeNode(
  Map<String, Object?> c,
  String p,
  IssueCollector i,
  FlowReferences r,
) {
  final id = c['deviceId'];
  if (id is! String || id.isEmpty) {
    i.add('$p.deviceId', 'is required');
  } else if (!r.devices.contains(id)) {
    i.add('$p.deviceId', 'no device $id');
  } else {
    bool has(List<String> ids, Set<CapabilityType> types) =>
        ids.any((k) => types.contains(r.capabilityOf(id, k)?.type));
    if (c['brightness'] != null &&
        !has(fadeBrightnessCapabilities, {CapabilityType.level})) {
      i.add('$p.deviceId', '$id has no brightness to fade');
    }
    if (c['kelvin'] != null &&
        !has(
          ['color_temp'],
          {CapabilityType.colorTemp, CapabilityType.level},
        )) {
      i.add('$p.deviceId', '$id has no white temperature to fade');
    }
    if (c['color'] != null && !has(['rgb'], {CapabilityType.colorRgb})) {
      i.add('$p.deviceId', '$id has no colour to fade');
    }
  }
  final b = c['brightness'];
  if (b != null && (b is! num || b < 0 || b > 100)) {
    i.add('$p.brightness', 'must be 0 to 100');
  }
  final k = c['kelvin'];
  if (k != null && (k is! num || k < fadeKelvinMin || k > fadeKelvinMax)) {
    i.add('$p.kelvin', 'must be $fadeKelvinMin to $fadeKelvinMax');
  }
  final color = c['color'];
  if (color != null && (color is! String || !_hex.hasMatch(color))) {
    i.add('$p.color', 'must be a colour like #ff8800');
  }
  if (b == null && k == null && color == null) {
    i.add(p, 'needs a brightness, a white temperature or a colour');
  }
  final m = c['minutes'];
  if (m is! num || m < fadeMinutesMin || m > fadeMinutesMax) {
    i.add('$p.minutes', 'must be $fadeMinutesMin to $fadeMinutesMax minutes');
  }
}

/// A fade step in words: "fade Lamp to 20% over 30 min", "fade Desk and
/// Hall to warm white 2700 K at 40% over 1 h", "fade Lamp out over 45
/// min". Null when [step] is not a fade.
String? fadeStepWords(
  Map<String, Object?> step, {
  required String Function(String thing) nameOf,
}) {
  final f = step['fade'];
  if (f is! Map) return null;
  final names = [for (final id in fadeLights(f)) nameOf(id)];
  final who = switch (names.length) {
    0 => 'a light',
    1 => names.single,
    _ => '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}',
  };
  final b = f['brightness'];
  final k = f['kelvin'];
  final hex = f['color'];
  String? colour;
  if (hex is String && _hex.hasMatch(hex)) {
    final v = int.parse(hex.substring(1), radix: 16);
    colour = colourWords(v >> 16 & 0xff, v >> 8 & 0xff, v & 0xff);
  }
  final shade = k is num ? '${whiteWords(k)} ${k.round()} K' : colour;
  final to = b is num && b <= 0 && shade == null
      ? ' out'
      : ' to ${[?shade, if (b is num) shade == null ? '${b.round()}%' : 'at ${b.round()}%'].join(' ')}';
  return 'fade $who$to over ${fadeMinutesWords(f['minutes'])}';
}

/// [minutes] as a fade's length: "30 min", "1 h", "1 h 30 min".
String fadeMinutesWords(Object? minutes) {
  if (minutes is! num) return '$minutes min';
  final m = minutes.round();
  if (m < 60) return '$m min';
  final rest = m % 60;
  return rest == 0 ? '${m ~/ 60} h' : '${m ~/ 60} h $rest min';
}
