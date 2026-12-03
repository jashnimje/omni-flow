import 'api_error.dart';
import 'command_args.dart';
import 'engine_core.dart';
import 'house_things.dart' show houseModeThing, securityThing;
import 'history_words.dart';
import 'houses.dart' show houseThingId;
import '../dag/canonical.dart';
import '../devices/device_service.dart';
import '../storage/database.dart';

/// The history key of a device that stopped answering (`false`) or
/// answers again (`true`). No driver state has it, so it reads apart from
/// state changes.
const historyOnlineKey = 'online';

/// The state key a TV or phone read sets false when the device did not
/// answer, and true when it did.
const reachableKey = 'reachable';

/// The bucket sizes `device.history.series` takes. `week` and `month` are
/// made of the daily buckets, `raw` is the changes themselves.
const seriesBuckets = ['auto', 'raw', 'hour', 'day', 'week', 'month'];

/// The longest range a series read covers.
const seriesLongest = Duration(days: 1830);

/// Writes every device state change to the capped history, and answers
/// `device.history`. A device that stops answering and comes back is
/// written too, once per transition, under [historyOnlineKey], except
/// while the phone running the engine is away from its house.
class DeviceHistoryLog {
  DeviceHistoryLog(this._core);

  final EngineCore _core;

  /// The state each device had at its last change, to tell what changed.
  final _last = <String, Map<String, Object?>>{};

  /// The devices last written as not answering, with when, so a poll that
  /// fails again is not a second entry and only a later answer is back.
  final _down = <String, DateTime>{};

  DriftHistoryStore get _store => DriftHistoryStore(_core.db);

  /// Reads each device's state and whether its newest answering entry
  /// says it stopped, so a restart does not write the same one again.
  Future<void> seed() async {
    for (final d in await DriftDeviceStore(_core.db).all()) {
      _last[d.id] = d.state;
      final newest = (await _store.recent(
        d.id,
        key: historyOnlineKey,
        limit: 1,
      )).firstOrNull;
      if (newest != null && newest.value == false) _down[d.id] = newest.at;
    }
  }

  void forget(String deviceId) {
    _last.remove(deviceId);
    _down.remove(deviceId);
  }

  /// The engine events that say a device did not answer: an MQTT watch
  /// that failed (`device.offline`) and a hub poll that failed
  /// (`device.pollFailed`).
  void observe(Map<String, Object?> event) {
    final kind = event['event'];
    // The house mode and the security mode are no device row, so their
    // changes are written here for the logbook.
    if (kind == 'home.modeChanged') {
      final house = event['house'] is String
          ? event['house'] as String
          : _core.houses.defaultId;
      _write(houseThingId(houseModeThing, house), [
        HistoryEntry(
          DateTime.now().toUtc(),
          'mode',
          event['name'] ?? event['mode'],
          by: event['by'] is String ? event['by'] as String : null,
        ),
      ]);
      return;
    }
    if (kind == 'security.changed' && event['state'] is String) {
      final house = event['house'] is String
          ? event['house'] as String
          : _core.houses.defaultId;
      final thing = event['thing'] is String
          ? event['thing'] as String
          : houseThingId(securityThing, house);
      _write(thing, [
        HistoryEntry(
          DateTime.now().toUtc(),
          'state',
          event['state'],
          by: event['by'] is String ? event['by'] as String : null,
        ),
      ]);
      return;
    }
    if (kind != 'device.offline' && kind != 'device.pollFailed') return;
    final id = event['device'];
    if (id is String) _stopped(id, DateTime.now().toUtc());
  }

  /// Nothing is written while the phone this engine runs on is away from
  /// the device's house: out of its Wi-Fi every device there stops
  /// answering, and that is the phone being out, not the device.
  void _stopped(String id, DateTime at) {
    if (_down.containsKey(id) || _core.hostAwayFromThing(id)) return;
    _down[id] = at;
    _write(id, [HistoryEntry(at, historyOnlineKey, false)]);
  }

  /// The keys of [e]'s state that differ from the last change, as entries,
  /// and a device that answers again after it stopped.
  void record(DeviceStateChanged e) {
    final id = e.device.id;
    final before = _last[id] ?? const {};
    final after = e.device.state;
    _last[id] = after;
    final at = DateTime.now().toUtc();
    // A TV or phone read that got no answer still saves its state, with
    // `reachable` false, and is not seen.
    if (after[reachableKey] == false) {
      // What it saved is a guess (a TV in deep standby is off), not a
      // change it reported.
      _stopped(id, at);
      return;
    } else if (_down[id] case final down?
        when e.device.lastSeen?.isAfter(down) ?? false) {
      _down.remove(id);
      _write(id, [HistoryEntry(at, historyOnlineKey, true)]);
    }
    // A driver whose pushes carry chatter (a WiZ heartbeat's rssi and
    // timestamps every few seconds) lists in `statePush.historyKeys` the
    // keys worth a history entry. The rest stay in state only.
    final only = _core.registry[e.device.driverId]?.statePush?['historyKeys'];
    final entries = [
      // A key that left the state (a WiZ speed once the bulb is out of
      // its scene) is not a change of its own.
      for (final key in after.keys)
        if (key != reachableKey &&
            (only is! List || only.contains(key)) &&
            canonicalJson(before[key]) != canonicalJson(after[key]))
          HistoryEntry(at, key, after[key], by: e.by),
    ];
    _write(id, entries);
  }

  void _write(String id, List<HistoryEntry> entries) {
    if (entries.isEmpty) return;
    final now = DateTime.now().toUtc();
    final prune = _prunedAt == null || now.difference(_prunedAt!) > _pruneEvery;
    if (prune) _prunedAt = now;
    // Written one after another, so a read waits only for these writes.
    final write = _writes.then((_) async {
      await _store.add(id, entries);
      if (prune) await DriftRollupStore(_core.db).prune(now);
    });
    _writes = write.catchError((Object _) {});
    _core.track(write);
  }

  Future<void> _writes = Future.value();

  /// When old buckets were last dropped. Once an hour is enough, as the
  /// retention is counted in days.
  DateTime? _prunedAt;
  static const _pruneEvery = Duration(hours: 1);

  /// Waits for the writes queued so far.
  Future<void> settle() => _writes;

  /// `{id, key?, limit?, since?, before?}`: the newest changes first, only
  /// those after `since` and before `before`. Times are whole seconds, so
  /// a pager that asks `before` one second past its oldest entry and skips
  /// the entries of that second it already has misses none.
  Future<Map<String, Object?>> history(Map<String, Object?> args) async {
    final id = stringArg(args, 'id');
    await _core.device(id);
    final limit = optIntArg(args, 'limit') ?? 100;
    if (limit < 1 || limit > _store.cap) {
      throw ApiError('invalid', 'limit must be 1 to ${_store.cap}');
    }
    await _writes;
    return {
      'entries': [
        for (final e in await _store.recent(
          id,
          key: optStringArg(args, 'key'),
          limit: limit,
          since: optDateArg(args, 'since'),
          before: optDateArg(args, 'before'),
        ))
          e.toJson(),
      ],
    };
  }
}

/// The bucket an `auto` series read takes for a range of [span]: by the
/// hour up to a week and a day, by the day up to three months, by the week
/// up to a year and a month, else by the month.
String autoSeriesBucket(Duration span) => span <= const Duration(days: 8)
    ? 'hour'
    : span <= const Duration(days: 92)
    ? 'day'
    : span <= const Duration(days: 400)
    ? 'week'
    : 'month';

/// The local Monday that starts [day]'s week.
DateTime weekStart(DateTime day) {
  final d = day.toLocal();
  return DateTime(d.year, d.month, d.day - (d.weekday - 1));
}

/// The first of [day]'s local month.
DateTime monthStart(DateTime day) {
  final d = day.toLocal();
  return DateTime(d.year, d.month);
}

/// `device.history.series {id, key, from?, to?, bucket?}`: one key's
/// history from `from` to `to` (a day to now by default), oldest first, as
/// buckets of `hour`, `day`, `week` or `month` (`auto` picks by the range)
/// or the `raw` changes. Each bucket has its `start`, how many changes it
/// holds (`samples`), and for numbers (true and false read as 1 and 0) its
/// `min`, `max` and `mean`, with the newest value `last`. `latest` is the
/// newest value of the key, and `label` and `unit` come from the
/// capability that reports it.
Future<Map<String, Object?>> historySeries(
  EngineCore core,
  Map<String, Object?> args,
) async {
  final id = stringArg(args, 'id');
  final device = await core.device(id);
  final key = stringArg(args, 'key');
  final to = (optDateArg(args, 'to') ?? DateTime.now()).toUtc();
  final from =
      (optDateArg(args, 'from') ?? to.subtract(const Duration(days: 1)))
          .toUtc();
  if (!from.isBefore(to)) throw ApiError('invalid', 'from must be before to');
  if (to.difference(from) > seriesLongest) {
    throw ApiError('invalid', 'a series covers at most five years');
  }
  final asked = optStringArg(args, 'bucket') ?? 'auto';
  if (!seriesBuckets.contains(asked)) {
    throw ApiError(
      'invalid',
      'bucket must be one of ${seriesBuckets.join(', ')}',
    );
  }
  final bucket = asked == 'auto'
      ? autoSeriesBucket(to.difference(from))
      : asked;
  await core.history.settle();
  final raw = DriftHistoryStore(core.db);
  final rollups = DriftRollupStore(core.db);
  final List<Map<String, Object?>> points;
  if (bucket == 'raw') {
    points = [
      for (final e in (await raw.recent(
        id,
        key: key,
        limit: raw.cap,
        since: from.subtract(const Duration(seconds: 1)),
        before: to,
      )).reversed)
        {'at': e.at.toUtc().toIso8601String(), 'value': e.value, 'by': ?e.by},
    ];
  } else if (bucket == 'hour' || bucket == 'day') {
    points = [
      for (final r in await rollups.read(
        id,
        key,
        RollupSpan.parse(bucket)!,
        from: from,
        to: to,
      ))
        r.toJson(),
    ];
  } else {
    final group = bucket == 'week' ? weekStart : monthStart;
    final days = await rollups.read(
      id,
      key,
      RollupSpan.day,
      from: group(from),
      to: to,
    );
    final merged = <DateTime, Rollup>{};
    for (final d in days) {
      final start = group(d.start);
      final had = merged[start];
      merged[start] = had == null
          ? d.startingAt(start)
          : Rollup.merge(had, d, start);
    }
    points = [for (final r in merged.values) r.toJson()];
  }
  final newest = (await raw.recent(id, key: key, limit: 1)).firstOrNull;
  final kept = newest == null ? await rollups.newest(id, key) : null;
  final cap = capabilityForKey(core.registry[device.driverId], key);
  return {
    'id': id,
    'key': key,
    'bucket': bucket,
    'from': from.toIso8601String(),
    'to': to.toIso8601String(),
    'label': ?cap?.label,
    'unit': ?unitOf(cap),
    'numeric': points.any((p) => p['min'] != null || p['value'] is num),
    'points': points,
    if (newest != null)
      'latest': {
        'at': newest.at.toUtc().toIso8601String(),
        'value': newest.value,
      }
    else if (kept != null)
      'latest': {
        'at': kept.lastAt.toUtc().toIso8601String(),
        'value': kept.last,
      },
  };
}

/// Who changed a device through the core API rather than an automation.
const changedByUser = 'user';

/// Who changed a device when an agent sent the command through
/// `agent.call`. Habits and away lighting learn only from the user's own
/// changes, so an agent's are kept apart.
const changedByAgent = 'agent';

/// The caller `args` names: the agent when `agent.call` forced `by`, else
/// the user. Nothing else can be claimed.
String callerOf(Map<String, Object?> args) =>
    args['by'] == changedByAgent ? changedByAgent : changedByUser;
