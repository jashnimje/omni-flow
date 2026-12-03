import '../devices/device_service.dart' show stateKeyOf;
import '../manifest/capability.dart';
import '../manifest/driver_manifest.dart';
import '../storage/database.dart';
import 'device_history.dart' show changedByAgent, changedByUser;

/// The capability of [manifest] that reports its state under [key].
CapabilitySpec? capabilityForKey(DriverManifest? manifest, String key) =>
    manifest?.capabilities
        .where((c) => stateKeyOf(c.stateJsonPath) == key)
        .firstOrNull;

/// The unit of [cap]'s value, or null when it has none.
String? unitOf(CapabilitySpec? cap) {
  final unit = cap?.params['value']?.unit;
  return unit == null || unit.isEmpty ? null : unit;
}

/// "80%" for a level, "3000 K" for a warmth, a number with its unit.
String formatHistoryValue(num value, String unit) {
  final n = value % 1 == 0 ? '${value.round()}' : value.toStringAsFixed(1);
  return switch (unit) {
    '' => n,
    '%' => '$n%',
    _ => '$n $unit',
  };
}

/// " by you", " by Good night" or nothing, for who made a change.
String byWords(String? by, Map<String, String> automations) => switch (by) {
  changedByUser => ' by you',
  changedByAgent => ' by an agent',
  final String id when automations[id] != null => ' by ${automations[id]}',
  _ => '',
};

/// A device change as it reads in Activity and the logbook ("Turned on by
/// you", "Brightness 60% by Good night", "Stopped answering"), or null
/// when it has no plain description: a key no capability names, or no
/// value. [automations] names each automation by id.
String? historyWords(
  HistoryEntry e,
  DriverManifest? manifest,
  Map<String, String> automations,
) {
  if (e.key == 'online') {
    return switch (e.value) {
      false => 'Stopped answering',
      true => 'Answering again',
      _ => null,
    };
  }
  final cap = capabilityForKey(manifest, e.key);
  if (cap == null) return null;
  final label = cap.label.trim().isEmpty ? null : cap.label.trim();
  final unit = unitOf(cap) ?? '';
  final what = switch ((cap.type, e.value)) {
    (CapabilityType.toggle, true) => 'Turned on',
    (CapabilityType.toggle, false) => 'Turned off',
    (_, null) => null,
    _ when label == null => null,
    (CapabilityType.colorTemp, final num n) =>
      'Warmth ${formatHistoryValue((unit == 'mired' && n > 0 ? 1000000 / n : n).round(), 'K')}',
    (_, final num n) => '$label ${formatHistoryValue(n, unit)}',
    // A label that already says on ("Screen on") reads as "Screen off"
    // when false, never "Screen on on".
    (_, final bool b) => '${_withoutOn(label)} ${b ? 'on' : 'off'}',
    (_, final String t) when t.trim().isNotEmpty => '$label ${t.trim()}',
    _ => null,
  };
  return what == null ? null : '$what${byWords(e.by, automations)}';
}

/// A person's change in plain words: "Got home", "Left home", "At Work".
/// [places] names each place by id. Null for the keys that only say how
/// the engine knew.
String? personWords(HistoryEntry e, Map<String, String> places) =>
    switch ((e.key, e.value)) {
      ('home', true) => 'Got home',
      ('home', false) => 'Left home',
      ('place', final String p) when p.isNotEmpty => 'At ${places[p] ?? p}',
      _ => null,
    };

/// A security mode state in plain words.
String? securityWords(Object? state) => switch (state) {
  'disarmed' => 'Turned off',
  'exit_delay' => 'Arming',
  'armed_away' => 'On, away',
  'armed_home' => 'On, at home',
  'entry_delay' => 'Someone came in, waiting to be turned off',
  'triggered' => 'Alarm went off',
  _ => null,
};

/// A run's outcome in plain words.
String runWords(String outcome, {String? reason}) => switch (outcome) {
  'completed' => 'Ran',
  'failed' => 'Did not finish',
  'cancelled' => 'Stopped before the end',
  'dropped' => switch (reason) {
    'cooldown' => 'Skipped, it ran a moment ago',
    'running' => 'Skipped, it was still running',
    _ => 'Skipped',
  },
  _ => 'Ran',
};

String _withoutOn(String label) => label.toLowerCase().endsWith(' on')
    ? label.substring(0, label.length - 3)
    : label;
