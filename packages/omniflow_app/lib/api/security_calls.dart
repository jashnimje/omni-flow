import 'package:omniflow_engine/omniflow_engine.dart' show SecurityStates;

import 'engine_calls.dart' show Json;
import 'engine_client.dart';

/// Every call the security page makes, with the fields read back from each
/// result. Each follows the engine's handler of the same name.
abstract final class SecurityCalls {
  static const get = 'security.get';
  static const set = 'security.set';
  static const arm = 'security.arm';
  static const disarm = 'security.disarm';

  /// The state moved: `{house, state, previous, words, by}`.
  static const changed = 'security.changed';

  /// The automation the page offers: arm when everyone leaves.
  static const autoArmTemplate = 'security_arm_when_away';
}

/// One sensor the page can choose, as `security.get` lists it in
/// `sensorChoices`.
class SecurityChoice {
  const SecurityChoice({
    required this.ref,
    required this.name,
    required this.label,
    required this.kind,
    required this.trips,
  });

  factory SecurityChoice.fromJson(Json j) => SecurityChoice(
    ref: '${j['ref']}',
    name: '${j['name'] ?? j['thing']}',
    label: '${j['label'] ?? j['key']}',
    kind: '${j['kind'] ?? 'binary'}',
    trips: j['trips'],
  );

  final String ref;
  final String name;
  final String label;

  /// motion, door or binary.
  final String kind;

  /// The value that means it tripped.
  final Object? trips;
}

/// A sensor that counts, as `settings.sensors` holds it.
class SecuritySensorSetting {
  const SecuritySensorSetting({
    required this.ref,
    this.trips = true,
    this.away = true,
    this.home = false,
    this.instant = false,
  });

  factory SecuritySensorSetting.fromJson(Json j) => SecuritySensorSetting(
    ref: '${j['ref']}',
    trips: j['trips'],
    away: j['away'] != false,
    home: j['home'] == true,
    instant: j['instant'] == true,
  );

  final String ref;
  final Object? trips;
  final bool away;
  final bool home;
  final bool instant;

  SecuritySensorSetting copyWith({bool? away, bool? home, bool? instant}) =>
      SecuritySensorSetting(
        ref: ref,
        trips: trips,
        away: away ?? this.away,
        home: home ?? this.home,
        instant: instant ?? this.instant,
      );

  Json toJson() => {
    'ref': ref,
    'trips': trips,
    'away': away,
    'home': home,
    'instant': instant,
  };
}

/// A switch that can be a siren, as `sirenChoices` lists it.
class SirenChoice {
  const SirenChoice({
    required this.ref,
    required this.name,
    required this.label,
  });

  factory SirenChoice.fromJson(Json j) => SirenChoice(
    ref: '${j['ref']}',
    name: '${j['name'] ?? j['thing']}',
    label: '${j['label'] ?? ''}',
  );

  final String ref;
  final String name;
  final String label;
}

/// The security mode as `security.get` gives it.
class SecurityStatus {
  const SecurityStatus({
    required this.state,
    required this.words,
    this.mode,
    this.until,
    this.trippedBy,
    this.sensors = const [],
    this.entryDelaySeconds = 30,
    this.exitDelaySeconds = 60,
    this.sirens = const [],
    this.notify = true,
    this.sensorChoices = const [],
    this.sirenChoices = const [],
  });

  factory SecurityStatus.fromJson(Json j) {
    final settings = j['settings'] is Map
        ? Map<String, Object?>.from(j['settings'] as Map)
        : const <String, Object?>{};
    List<Json> rows(Object? list) => [
      for (final r in (list as List? ?? const []))
        if (r is Map) Map<String, Object?>.from(r),
    ];
    return SecurityStatus(
      state: '${j['state'] ?? SecurityStates.disarmed}',
      words: '${j['words'] ?? 'Off'}',
      mode: j['mode'] as String?,
      until: DateTime.tryParse('${j['until']}'),
      trippedBy: j['trippedBy'] as String?,
      sensors: [
        for (final s in rows(settings['sensors']))
          SecuritySensorSetting.fromJson(s),
      ],
      entryDelaySeconds: (settings['entryDelaySeconds'] as num?)?.toInt() ?? 30,
      exitDelaySeconds: (settings['exitDelaySeconds'] as num?)?.toInt() ?? 60,
      sirens: [for (final s in settings['sirens'] as List? ?? const []) '$s'],
      notify: settings['notify'] != false,
      sensorChoices: [
        for (final c in rows(j['sensorChoices'])) SecurityChoice.fromJson(c),
      ],
      sirenChoices: [
        for (final c in rows(j['sirenChoices'])) SirenChoice.fromJson(c),
      ],
    );
  }

  final String state;

  /// The state in plain words, from the engine.
  final String words;

  /// away or home while armed or arming.
  final String? mode;

  /// When the running delay ends.
  final DateTime? until;
  final String? trippedBy;
  final List<SecuritySensorSetting> sensors;
  final int entryDelaySeconds;
  final int exitDelaySeconds;
  final List<String> sirens;
  final bool notify;
  final List<SecurityChoice> sensorChoices;
  final List<SirenChoice> sirenChoices;

  bool get disarmed => state == SecurityStates.disarmed;
  bool get alarm => state == SecurityStates.triggered;
  bool get waiting => state == SecurityStates.entryDelay;
  bool get arming => state == SecurityStates.exitDelay;

  SecuritySensorSetting? sensor(String ref) =>
      sensors.where((s) => s.ref == ref).firstOrNull;

  /// The name of the sensor that tripped, for the state card.
  String? get trippedName {
    final ref = trippedBy;
    if (ref == null) return null;
    final c = sensorChoices.where((c) => c.ref == ref).firstOrNull;
    return c == null ? null : '${c.name}, ${c.label.toLowerCase()}';
  }
}

/// The calls, on one client. Each returns the engine's reply as it came.
class SecurityApi {
  const SecurityApi(this._client);

  final EngineClient _client;

  Future<Json> get() => _client.call(SecurityCalls.get);

  Future<Json> arm(String mode) =>
      _client.call(SecurityCalls.arm, {'mode': mode});

  Future<Json> disarm() => _client.call(SecurityCalls.disarm);

  /// Sets only what is given.
  Future<Json> set({
    List<SecuritySensorSetting>? sensors,
    int? entryDelaySeconds,
    int? exitDelaySeconds,
    List<String>? sirens,
    bool? notify,
  }) => _client.call(SecurityCalls.set, {
    if (sensors != null) 'sensors': [for (final s in sensors) s.toJson()],
    'entryDelaySeconds': ?entryDelaySeconds,
    'exitDelaySeconds': ?exitDelaySeconds,
    'sirens': ?sirens,
    'notify': ?notify,
  });
}
