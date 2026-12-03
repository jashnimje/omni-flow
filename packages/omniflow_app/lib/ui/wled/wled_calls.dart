import '../../api/engine_calls.dart' show Json;

/// Every call the WLED page makes, with the fields read back. When the
/// engine's shape changes, the change is made here and nowhere else.
abstract final class WledCalls {
  static const driver = 'wled';
  static const info = 'wled.info';

  static Json infoArgs(String id) => {'id': id};

  /// The capabilities of the `wled` driver.
  static const power = 'power';
  static const brightness = 'brightness';
  static const rgb = 'rgb';
  static const effect = 'effect';
  static const palette = 'palette';
  static const preset = 'preset';
  static const segment = 'segment';

  static Json effectParams(int effect, {int? speed, int? intensity}) => {
    'value': effect,
    'sx': ?speed,
    'ix': ?intensity,
  };

  /// One segment: only the parts given change. [color] is `RRGGBB`.
  static Json segmentParams(int id, {bool? on, String? color}) => {
    'id': id,
    'on': ?on,
    'color': ?color,
  };
}

/// One named entry of a WLED list (an effect, palette or preset).
class WledNamed {
  const WledNamed(this.id, this.name);

  final int id;
  final String name;

  static List<WledNamed> listOf(Object? rows) => [
    for (final r in rows as List? ?? const [])
      if (r is Map && r['id'] is int) WledNamed(r['id'] as int, '${r['name']}'),
  ];
}

/// A segment from `wled.info`.
class WledSegment {
  const WledSegment(this.json);

  final Json json;

  int get id => (json['id'] as num?)?.toInt() ?? 0;
  String get name => switch (json['name']) {
    final String n when n.isNotEmpty => n,
    _ => 'Segment $id',
  };
  bool get on => json['on'] == true;
  int? get start => (json['start'] as num?)?.toInt();
  int? get stop => (json['stop'] as num?)?.toInt();

  /// The first colour as r, g, b.
  (int, int, int)? get colour => wledColour(json['col']);
}

/// What `wled.info` answers.
class WledInfo {
  const WledInfo(this.json);

  final Json json;

  List<WledNamed> get effects => WledNamed.listOf(json['effects']);
  List<WledNamed> get palettes => WledNamed.listOf(json['palettes']);
  List<WledNamed> get presets => WledNamed.listOf(json['presets']);
  List<WledSegment> get segments => [
    for (final s in json['segments'] as List? ?? const [])
      if (s is Map) WledSegment(Map<String, Object?>.from(s)),
  ];
  String? get version => json['version'] as String?;
  int? get leds => (json['leds'] as num?)?.toInt();
}

/// The first colour of a WLED `col` list (`[[r, g, b], ...]`).
(int, int, int)? wledColour(Object? col) {
  final first = col is List && col.isNotEmpty ? col.first : null;
  if (first is! List || first.length < 3) return null;
  final [r, g, b, ...] = first;
  return r is num && g is num && b is num
      ? (r.toInt(), g.toInt(), b.toInt())
      : null;
}

/// [r], [g], [b] as the `RRGGBB` text the segment capability takes.
String wledHex(int r, int g, int b) => [r, g, b]
    .map((v) => v.clamp(0, 255).toRadixString(16).padLeft(2, '0'))
    .join()
    .toUpperCase();
