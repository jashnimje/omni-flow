import 'dart:async';

import 'api_error.dart';
import 'command_args.dart';
import 'engine_core.dart';
import 'house_things.dart' show securityThing;
import 'houses.dart' show firstHouseId, houseThingId;
import 'mode_commands.dart' show HomeFile;
import '../dag/conditions.dart' show valuesEqual;
import '../devices/board.dart' show boardPinsOf, manifestFor;
import '../devices/device.dart';
import '../devices/device_service.dart' show stateKeyOf;
import '../manifest/capability.dart';
import '../storage/database.dart';

/// The states of the security mode, as rules read them from
/// `security.state`.
abstract final class SecurityStates {
  static const disarmed = 'disarmed';

  /// Armed away was asked for: everyone has [SecuritySettings.exitDelay] to
  /// leave before sensors count.
  static const exitDelay = 'exit_delay';
  static const armedAway = 'armed_away';
  static const armedHome = 'armed_home';

  /// A sensor tripped while armed: [SecuritySettings.entryDelay] to disarm
  /// before the alarm goes off.
  static const entryDelay = 'entry_delay';
  static const triggered = 'triggered';

  static const all = [
    disarmed,
    exitDelay,
    armedAway,
    armedHome,
    entryDelay,
    triggered,
  ];
}

/// The two ways to arm.
const securityArmModes = ['away', 'home'];

/// The kinds of sensor the page groups its choices by.
const securitySensorKinds = ['motion', 'door', 'binary'];

/// The longest entry or exit delay, in seconds.
const securityDelayMax = 600;

/// What the security mode reads time from. Tests swap in their own, so a
/// 30 second delay passes at once.
abstract class SecurityClock {
  const SecurityClock();

  DateTime now();
  Timer after(Duration delay, void Function() callback);

  static const SecurityClock system = _SystemClock();
}

class _SystemClock extends SecurityClock {
  const _SystemClock();

  @override
  DateTime now() => DateTime.now();

  @override
  Timer after(Duration delay, void Function() callback) =>
      Timer(delay, callback);
}

/// One sensor the security mode watches: the state it reads (`thing.key`),
/// the value that means it tripped (a motion sensor's true, a door
/// contact's false, which reads true while closed), the modes it counts in,
/// and whether it sets the alarm off at once instead of starting the entry
/// delay.
class SecuritySensor {
  const SecuritySensor({
    required this.ref,
    this.trips = true,
    this.away = true,
    this.home = false,
    this.instant = false,
  });

  final String ref;
  final Object? trips;
  final bool away;
  final bool home;
  final bool instant;

  String get thing => ref.substring(0, ref.indexOf('.'));
  String get key => ref.substring(ref.indexOf('.') + 1);

  bool countsIn(String mode) => mode == 'home' ? home : away;

  Map<String, Object?> toJson() => {
    'ref': ref,
    'trips': trips,
    'away': away,
    'home': home,
    'instant': instant,
  };

  static final _ref = RegExp(r'^[a-z][a-z0-9_]*\.[A-Za-z0-9_]+$');

  /// [json] as a sensor, or throws `invalid` saying what is wrong.
  static SecuritySensor parse(Object? json, String at) {
    if (json is String) json = {'ref': json};
    if (json is! Map) throw ApiError('invalid', '$at must be an object');
    final ref = json['ref'];
    if (ref is! String || !_ref.hasMatch(ref)) {
      throw ApiError('invalid', '$at.ref must be thing.key, like hall.motion');
    }
    for (final k in const ['away', 'home', 'instant']) {
      if (json[k] != null && json[k] is! bool) {
        throw ApiError('invalid', '$at.$k must be true or false');
      }
    }
    final trips = json['trips'];
    if (trips != null && trips is! bool && trips is! String && trips is! num) {
      throw ApiError('invalid', '$at.trips must be a value the sensor reads');
    }
    return SecuritySensor(
      ref: ref,
      trips: json.containsKey('trips') ? trips : true,
      away: json['away'] != false,
      home: json['home'] == true,
      instant: json['instant'] == true,
    );
  }
}

/// What the user chose: the sensors, the delays, the sirens (on and off
/// targets, `thing.action`) and whether a notification goes out.
class SecuritySettings {
  const SecuritySettings({
    this.sensors = const [],
    this.entryDelay = const Duration(seconds: 30),
    this.exitDelay = const Duration(seconds: 60),
    this.sirens = const [],
    this.notify = true,
  });

  final List<SecuritySensor> sensors;
  final Duration entryDelay;
  final Duration exitDelay;
  final List<String> sirens;
  final bool notify;

  Map<String, Object?> toJson() => {
    'sensors': [for (final s in sensors) s.toJson()],
    'entryDelaySeconds': entryDelay.inSeconds,
    'exitDelaySeconds': exitDelay.inSeconds,
    'sirens': sirens,
    'notify': notify,
  };

  /// [json] over [base]: only the keys given change.
  static SecuritySettings parse(Object? json, [SecuritySettings? base]) {
    final from = base ?? const SecuritySettings();
    if (json is! Map) return from;
    Duration delay(String key, Duration was) {
      final v = json[key];
      if (v == null) return was;
      if (v is! int || v < 0 || v > securityDelayMax) {
        throw ApiError(
          'invalid',
          '$key must be whole seconds from 0 to $securityDelayMax',
        );
      }
      return Duration(seconds: v);
    }

    final sensors = json['sensors'];
    if (sensors != null && sensors is! List) {
      throw ApiError('invalid', 'sensors must be a list');
    }
    final sirens = json['sirens'];
    if (sirens != null &&
        (sirens is! List || sirens.any((s) => s is! String))) {
      throw ApiError('invalid', 'sirens must be a list of thing.action');
    }
    final notify = json['notify'];
    if (notify != null && notify is! bool) {
      throw ApiError('invalid', 'notify must be true or false');
    }
    final parsed = sensors == null
        ? from.sensors
        : [
            for (var i = 0; i < sensors.length; i++)
              SecuritySensor.parse(sensors[i], 'sensors[$i]'),
          ];
    final refs = <String>{};
    for (final s in parsed) {
      if (!refs.add(s.ref)) {
        throw ApiError('invalid', '${s.ref} is listed twice in sensors');
      }
    }
    return SecuritySettings(
      sensors: parsed,
      entryDelay: delay('entryDelaySeconds', from.entryDelay),
      exitDelay: delay('exitDelaySeconds', from.exitDelay),
      sirens: sirens == null ? from.sirens : List<String>.from(sirens),
      notify: notify is bool ? notify : from.notify,
    );
  }
}

/// One house's security mode, kept in that house's part of `home.json`.
///
/// Arming away waits the exit delay (`exit_delay`) and then watches the
/// sensors that count away. Arming at home watches those that count at
/// home, at once: nobody is leaving. While armed, a counted sensor going to
/// its tripped value starts the entry delay (`entry_delay`), or sets the
/// alarm off at once when it is marked instant or the entry delay is 0.
/// While the entry delay runs, an instant sensor still sets it off at once.
/// The alarm (`triggered`) turns the sirens on, sends the notification and
/// raises `security.triggered`. It stays until someone disarms, which
/// stops any delay and turns the sirens off. Sensors never count during
/// the exit delay, so walking out does not set it off.
///
/// The state is the `security` thing's `state`, so rules check
/// `security.state` and start on its `changed` and `triggered` events. A
/// restart picks the state up where it was: a delay that ran out meanwhile
/// ends as it would have, without telling the alarm again.
class HouseSecurity {
  HouseSecurity(this._core, this._file, {this.house = firstHouseId});

  /// What every security mode reads time from. Tests replace it.
  static SecurityClock clock = SecurityClock.system;

  final EngineCore _core;
  final HomeFile _file;
  final String house;

  /// The id rules of [house] know the security thing by.
  String get thing => houseThingId(securityThing, house);

  static const _key = 'security';

  var settings = const SecuritySettings();
  var _state = SecurityStates.disarmed;

  /// The mode armed or being armed in: away or home. Null when disarmed.
  String? _mode;
  DateTime? _since;

  /// When the running delay ends.
  DateTime? _until;

  /// The sensor that started the entry delay or the alarm.
  String? _trippedBy;
  Timer? _timer;
  StreamSubscription<Map<String, Object?>>? _sub;

  /// Whether each sensor read tripped at its last change, so only a change
  /// to tripped counts.
  final _tripped = <String, bool>{};

  String get state => _state;

  Future<void> open() async {
    final saved = (await _file.read())[_key];
    if (saved is Map) {
      try {
        settings = SecuritySettings.parse(saved['settings']);
      } on ApiError {
        settings = const SecuritySettings();
      }
      final status = saved['status'];
      if (status is Map && SecurityStates.all.contains(status['state'])) {
        _state = status['state'] as String;
        _mode = securityArmModes.contains(status['mode'])
            ? status['mode'] as String
            : null;
        _since = DateTime.tryParse('${status['since']}');
        _until = DateTime.tryParse('${status['until']}');
        _trippedBy = status['trippedBy'] is String
            ? status['trippedBy'] as String
            : null;
      }
    }
    if (_state != SecurityStates.disarmed && _mode == null) {
      _state = SecurityStates.disarmed;
    }
    await _readSensors();
    _seed();
    _resume();
    _sub = _core.events.listen(_observe);
  }

  Future<void> close() async {
    _timer?.cancel();
    _timer = null;
    await _sub?.cancel();
    _sub = null;
  }

  /// A delay that was running when the engine closed: ended as it would
  /// have, or waited out for the time left.
  void _resume() {
    final until = _until;
    if (until == null) return;
    final left = until.difference(clock.now());
    if (_state == SecurityStates.exitDelay) {
      if (left <= Duration.zero) {
        _core.track(_armed());
      } else {
        _schedule(left, _armed);
      }
    } else if (_state == SecurityStates.entryDelay) {
      if (left <= Duration.zero) {
        _core.track(_trigger(_trippedBy));
      } else {
        _schedule(left, () => _trigger(_trippedBy));
      }
    }
  }

  void _schedule(Duration delay, Future<void> Function() then) {
    _timer?.cancel();
    _timer = clock.after(delay, () => _core.track(then()));
  }

  void _seed() => _core.flows.deviceStates[thing] = _stateJson();

  Map<String, Object?> _stateJson() => {
    'state': _state,
    'mode': _mode,
    'since': _since?.toUtc().toIso8601String(),
    'until': _until?.toUtc().toIso8601String(),
    'trippedBy': _trippedBy,
  };

  /// Reads whether each sensor is tripped now, so arming next to an open
  /// window, or a restart, is not a change to tripped.
  Future<void> _readSensors() async {
    _tripped.clear();
    final store = DriftDeviceStore(_core.db);
    for (final s in settings.sensors) {
      final device = await store.get(s.thing);
      _tripped[s.ref] =
          device != null && valuesEqual(device.state[s.key], s.trips);
    }
  }

  Future<void> _save() => _file.update({
    _key: {'settings': settings.toJson(), 'status': _stateJson()},
  });

  /// Moves to [next], keeping [mode] (null when disarming), saves it and
  /// says so.
  Future<void> _move(
    String next, {
    String? mode,
    DateTime? until,
    String? trippedBy,
    required String by,
  }) async {
    final previous = _state;
    _state = next;
    _mode = next == SecurityStates.disarmed ? null : mode ?? _mode;
    _since = clock.now();
    _until = until;
    _trippedBy = trippedBy;
    _seed();
    await _save();
    if (previous == next) return;
    _core.emit({
      'event': 'security.changed',
      'house': house,
      'state': next,
      'previous': previous,
      'words': stateWords(next, _mode),
      'by': by,
    });
    _core.raiseEvent(thing, 'changed', {'state': next, 'previous': previous});
  }

  /// `{mode: away | home}`. Arming while armed in the other mode switches
  /// to it. The alarm going off has to be disarmed first.
  Future<Map<String, Object?>> arm(String mode, {String by = 'user'}) async {
    if (!securityArmModes.contains(mode)) {
      throw ApiError('invalid', 'mode must be away or home');
    }
    if (_state == SecurityStates.triggered ||
        _state == SecurityStates.entryDelay) {
      throw ApiError(
        'invalid',
        '${stateWords(_state, _mode)}. Disarm it first',
      );
    }
    if (settings.sensors.isEmpty) {
      throw ApiError(
        'invalid',
        'Choose the sensors that count first, in Security settings',
      );
    }
    if (_mode == mode && _state != SecurityStates.disarmed) return json();
    _timer?.cancel();
    await _readSensors();
    final exit = settings.exitDelay;
    if (mode == 'away' && exit > Duration.zero) {
      await _move(
        SecurityStates.exitDelay,
        mode: mode,
        until: clock.now().add(exit),
        by: by,
      );
      _schedule(exit, _armed);
    } else {
      await _move(
        mode == 'away' ? SecurityStates.armedAway : SecurityStates.armedHome,
        mode: mode,
        by: by,
      );
    }
    return json();
  }

  Future<void> _armed() async {
    if (_state != SecurityStates.exitDelay) return;
    await _readSensors();
    await _move(
      _mode == 'home' ? SecurityStates.armedHome : SecurityStates.armedAway,
      by: 'security',
    );
  }

  /// Stops any delay and the alarm, and turns the sirens off.
  Future<Map<String, Object?>> disarm({String by = 'user'}) async {
    _timer?.cancel();
    _timer = null;
    final wasAlarm = _state == SecurityStates.triggered;
    await _move(SecurityStates.disarmed, by: by);
    if (wasAlarm) await _sirens(false);
    return json();
  }

  void _observe(Map<String, Object?> e) {
    if (e['event'] != 'device.stateChanged') return;
    final device = e['device'];
    if (device is! Map) return;
    final id = device['id'];
    final state = device['state'];
    if (id is! String || state is! Map) return;
    for (final s in settings.sensors) {
      if (s.thing != id || !state.containsKey(s.key)) continue;
      final now = valuesEqual(state[s.key], s.trips);
      final was = _tripped[s.ref] ?? false;
      _tripped[s.ref] = now;
      if (now && !was) _core.track(_sensorTripped(s));
    }
  }

  Future<void> _sensorTripped(SecuritySensor s) async {
    final mode = _mode;
    if (mode == null || !s.countsIn(mode)) return;
    final armed =
        _state == SecurityStates.armedAway ||
        _state == SecurityStates.armedHome;
    if (_state == SecurityStates.entryDelay) {
      if (s.instant) {
        _timer?.cancel();
        await _trigger(s.ref);
      }
      return;
    }
    if (!armed) return;
    final entry = settings.entryDelay;
    if (s.instant || entry == Duration.zero) {
      await _trigger(s.ref);
      return;
    }
    await _move(
      SecurityStates.entryDelay,
      until: clock.now().add(entry),
      trippedBy: s.ref,
      by: 'security',
    );
    final name = await _sensorName(s.ref);
    if (settings.notify) {
      _announce(
        '$name opened while armed',
        'Disarm within ${entry.inSeconds} s or the alarm goes off',
        s.thing,
      );
    }
    _schedule(entry, () => _trigger(s.ref));
  }

  Future<void> _trigger(String? ref) async {
    if (_state == SecurityStates.triggered ||
        _state == SecurityStates.disarmed) {
      return;
    }
    await _move(SecurityStates.triggered, trippedBy: ref, by: 'security');
    final name = ref == null ? 'A sensor' : await _sensorName(ref);
    _core.raiseEvent(thing, 'triggered', {
      'sensor': ref,
      'thing': ref?.substring(0, ref.indexOf('.')),
      'name': name,
    });
    if (settings.notify) {
      _announce(
        'Alarm: $name',
        'The alarm went off. Open OmniFlow to disarm it',
        ref?.substring(0, ref.indexOf('.')),
      );
    }
    await _sirens(true);
  }

  void _announce(String title, String body, String? thing) => _core.emit({
    'event': 'flow.announce',
    'type': 'notify',
    'title': title,
    'body': body,
    'alert': 'security',
    'thing': ?thing,
  });

  /// Turns every siren on or off. One that does not answer is told and the
  /// rest still go.
  Future<void> _sirens(bool on) async {
    for (final target in settings.sirens) {
      final dot = target.indexOf('.');
      if (dot < 1) continue;
      try {
        await _core.devices.invoke(
          target.substring(0, dot),
          target.substring(dot + 1),
          {'value': on},
          allowPairing: false,
          by: 'security',
        );
      } catch (e) {
        _core.emit({
          'event': 'security.sirenFailed',
          'house': house,
          'siren': target,
          'on': on,
          'message': '$e',
        });
      }
    }
  }

  Future<String> _sensorName(String ref) async {
    final device = await DriftDeviceStore(_core.db)
        .get(ref.substring(0, ref.indexOf('.')));
    return device?.name ?? ref;
  }

  /// `security.set`: the settings given change, after checking every
  /// sensor and siren is a real thing of this house that has it.
  Future<Map<String, Object?>> set(Map<String, Object?> args) async {
    final next = SecuritySettings.parse(args, settings);
    final candidates = {for (final c in await sensorChoices()) c['ref']: c};
    for (final s in next.sensors) {
      if (!candidates.containsKey(s.ref)) {
        throw ApiError(
          'invalid',
          '${s.ref} is not a sensor of a thing in this house',
        );
      }
    }
    final sirens = {for (final c in await sirenChoices()) c['ref']};
    for (final s in next.sirens) {
      if (!sirens.contains(s)) {
        throw ApiError(
          'invalid',
          '$s is not something in this house that turns on and off',
        );
      }
    }
    settings = next;
    await _readSensors();
    await _save();
    return json();
  }

  bool _inHouse(Device d) =>
      (_core.houses.thingHouses[d.id] ?? _core.houses.defaultId) == house;

  /// Every state of a thing in this house that reads as tripped or not:
  /// `{ref, thing, name, key, label, kind, trips}`, with `kind` motion,
  /// door or binary and `trips` the value that means tripped.
  Future<List<Map<String, Object?>>> sensorChoices() async {
    final out = <Map<String, Object?>>[];
    for (final d in await DriftDeviceStore(_core.db).all()) {
      if (!_inHouse(d)) continue;
      final manifest = manifestFor(_core.registry, d);
      if (manifest == null) continue;
      final kinds = {for (final p in boardPinsOf(d, manifest)) p.name: p.kind};
      for (final c in manifest.capabilities) {
        if (c.type != CapabilityType.sensor) continue;
        final key = stateKeyOf(c.stateJsonPath) ?? c.id;
        final kind = _kindOf(c, kinds[c.id], d.state[key]);
        if (kind == null) continue;
        out.add({
          'ref': '${d.id}.$key',
          'thing': d.id,
          'name': d.name,
          'key': key,
          'label': c.label,
          'kind': kind,
          'trips': _tripsOn(kind, c, kinds[c.id]),
        });
      }
    }
    return out;
  }

  static final _motionWords = RegExp(r'motion|occupancy|presence|pir');
  static final _doorWords = RegExp(r'contact|door|window|reed|open');

  /// A door contact reads true while closed, so it trips on false. Any
  /// other sensor trips on true.
  static bool _tripsOn(String kind, CapabilitySpec c, String? pinKind) {
    if (kind != 'door') return true;
    final words = '${c.id} ${c.label}'.toLowerCase();
    return !(pinKind == 'contact' ||
        words.contains('contact') ||
        words.contains('closed'));
  }

  static String? _kindOf(CapabilitySpec c, String? pinKind, Object? value) {
    if (pinKind == 'motion') return 'motion';
    if (pinKind == 'contact') return 'door';
    final words = '${c.id} ${c.label}'.toLowerCase();
    if (_motionWords.hasMatch(words)) return 'motion';
    if (_doorWords.hasMatch(words)) return 'door';
    if (value is bool || pinKind != null) return 'binary';
    if (c.values.length == 2) return 'binary';
    return null;
  }

  /// What can sound or light up as a siren: every on and off switch of a
  /// thing in this house, `{ref, thing, name, label}`.
  Future<List<Map<String, Object?>>> sirenChoices() async => [
    for (final d in await DriftDeviceStore(_core.db).all())
      if (_inHouse(d))
        for (final c
            in manifestFor(_core.registry, d)?.capabilities ??
                const <CapabilitySpec>[])
          if (c.type == CapabilityType.toggle)
            {
              'ref': '${d.id}.${c.id}',
              'thing': d.id,
              'name': d.name,
              'label': c.label,
            },
  ];

  /// The state, as the page and the CLI show it.
  Map<String, Object?> json() {
    final until = _until;
    return {
      'house': house,
      'state': _state,
      'mode': _mode,
      'words': stateWords(_state, _mode),
      'since': _since?.toUtc().toIso8601String(),
      if (until != null) ...{
        'until': until.toUtc().toIso8601String(),
        'secondsLeft': until
            .difference(clock.now())
            .inSeconds
            .clamp(0, securityDelayMax),
      },
      'trippedBy': _trippedBy,
      'settings': settings.toJson(),
    };
  }

  /// `security.get`: the state, the settings, and what can be chosen.
  Future<Map<String, Object?>> get(Map<String, Object?> _) async => {
    ...json(),
    'sensorChoices': await sensorChoices(),
    'sirenChoices': await sirenChoices(),
  };

  /// `security.arm_away`, `security.arm_home` and `security.disarm` from a
  /// flow.
  Future<Map<String, Object?>?> invoke(
    String capability,
    Map<String, Object?> params, {
    String? by,
  }) => switch (capability) {
    'arm_away' => arm('away', by: by ?? 'automation'),
    'arm_home' => arm('home', by: by ?? 'automation'),
    'disarm' => disarm(by: by ?? 'automation'),
    _ => throw ApiError('invalid', 'security has no action $capability'),
  };

  Map<String, CommandHandler> get commands => {
    'security.get': get,
    'security.set': set,
    'security.arm': (args) => arm(stringArg(args, 'mode')),
    'security.disarm': (_) => disarm(),
  };

  /// What a backup keeps: the settings, never the state, so a restore
  /// never arms or sets off a home.
  Map<String, Object?> backupJson() => settings.toJson();

  /// Takes the settings a backup holds. The sensors and sirens are kept as
  /// written, since the things they name are restored with it.
  Future<void> restore(Object? saved) async {
    if (saved is! Map) return;
    try {
      settings = SecuritySettings.parse(saved, settings);
    } on ApiError {
      return;
    }
    await _readSensors();
    await _save();
  }
}

/// [state] in plain words: "Off", "Armed, away".
String stateWords(String state, String? mode) => switch (state) {
  SecurityStates.exitDelay => 'Arming. Leave before the time runs out',
  SecurityStates.armedAway => 'Armed, away',
  SecurityStates.armedHome => 'Armed, at home',
  SecurityStates.entryDelay => 'Someone came in. Disarm now',
  SecurityStates.triggered => 'The alarm is going off',
  _ => 'Off',
};
