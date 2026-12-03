import 'dart:convert';
import 'dart:typed_data';

import 'engine_calls.dart' show Json;

/// Every `lights.*` call the music sync page, the moving scenes pages and
/// the fade step make, with the fields read back from their results. When
/// the engine's shape changes, the change is made here and nowhere else.
abstract final class LightCalls {
  static const effectSave = 'lights.effect.save';
  static const effectList = 'lights.effect.list';
  static const effectRemove = 'lights.effect.remove';
  static const effectStart = 'lights.effect.start';
  static const effectStop = 'lights.effect.stop';
  static const musicStart = 'lights.music.start';
  static const musicFrame = 'lights.music.frame';
  static const musicStop = 'lights.music.stop';
  static const musicStatus = 'lights.music.status';

  /// Events: a moving scene ended, music sync stopped by itself.
  static const effectEnded = 'lights.effect.ended';
  static const musicStopped = 'lights.music.stopped';

  /// The music modes, with their words.
  static const modes = {
    'pulse': 'Pulse',
    'spectrum': 'Spectrum',
    'calm': 'Calm',
  };

  static Json musicStartArgs(
    List<String> lights, {
    required String mode,
    required int sensitivity,
  }) => {'lights': lights, 'mode': mode, 'sensitivity': sensitivity};

  /// One chunk of the microphone: 16-bit little-endian mono [samples] at
  /// [rate] Hz.
  static Json frameArgs(Uint8List samples, int rate) => {
    'samples': base64Encode(samples),
    'rate': rate,
  };

  static Json effectArgs(EffectView effect) => {
    if (effect.id.isNotEmpty) 'id': effect.id,
    'name': effect.name,
    'steps': [for (final s in effect.steps) s.toJson()],
    'loop': effect.loop,
    'lights': effect.lights,
  };

  /// The fade step of a rule, as the engine stores it.
  static Json fadeStep({
    required List<String> lights,
    int? brightness,
    int? kelvin,
    String? color,
    required int minutes,
  }) => {
    'fade': {
      'lights': lights,
      'brightness': ?brightness,
      'kelvin': ?kelvin,
      'color': ?color,
      'minutes': minutes,
    },
  };
}

/// One step of a moving scene.
class EffectStepView {
  EffectStepView({
    this.color,
    this.kelvin,
    this.brightness = 100,
    this.holdMs = 2000,
    this.fadeMs = 1000,
  });

  factory EffectStepView.of(Json json) => EffectStepView(
    color: json['color'] as String?,
    kelvin: (json['kelvin'] as num?)?.toInt(),
    brightness: (json['brightness'] as num?)?.toInt() ?? 100,
    holdMs: (json['holdMs'] as num?)?.toInt() ?? 0,
    fadeMs: (json['fadeMs'] as num?)?.toInt() ?? 0,
  );

  /// `#rrggbb`, or null for a white.
  String? color;
  int? kelvin;
  int brightness;
  int holdMs;
  int fadeMs;

  Json toJson() => {
    'color': ?color,
    if (color == null) 'kelvin': kelvin ?? 2700,
    'brightness': brightness,
    'holdMs': holdMs,
    'fadeMs': fadeMs,
  };
}

/// A moving scene from `lights.effect.list`.
class EffectView {
  EffectView({
    this.id = '',
    this.name = '',
    List<EffectStepView>? steps,
    this.loop = true,
    List<String>? lights,
    this.playing = const [],
  }) : steps = steps ?? [],
       lights = lights ?? [];

  factory EffectView.of(Json json) => EffectView(
    id: '${json['id'] ?? ''}',
    name: '${json['name'] ?? ''}',
    steps: [
      for (final s in json['steps'] as List? ?? const [])
        if (s is Map) EffectStepView.of(Map<String, Object?>.from(s)),
    ],
    loop: json['loop'] == true,
    lights: [
      for (final l in json['lights'] as List? ?? const [])
        if (l is String) l,
    ],
    playing: [
      for (final l in json['playing'] as List? ?? const [])
        if (l is String) l,
    ],
  );

  final String id;
  String name;
  final List<EffectStepView> steps;
  bool loop;
  final List<String> lights;
  final List<String> playing;

  bool get isPlaying => playing.isNotEmpty;

  static List<EffectView> listOf(Json result) => [
    for (final e in result['effects'] as List? ?? const [])
      if (e is Map) EffectView.of(Map<String, Object?>.from(e)),
  ];
}

/// What a music frame or the status says back.
class MusicReading {
  const MusicReading({
    this.level = 0,
    this.beat = false,
    this.lights = const [],
  });

  factory MusicReading.of(Json json) => MusicReading(
    level: (json['level'] as num?)?.toDouble() ?? 0,
    beat: json['beat'] == true,
    lights: [
      for (final l in json['lights'] as List? ?? const [])
        if (l is String) l,
    ],
  );

  final double level;
  final bool beat;
  final List<String> lights;
}
