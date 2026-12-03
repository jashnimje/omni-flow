import 'package:omniflow_engine/omniflow_engine.dart'
    show ruleMissing, stepsFilled, typedValue;

import '../api/engine_calls.dart' show Json;

/// The rule form of an automation in the object form the engine stores
/// (`normalizeRule` in the engine's `dag/rules.dart`), as `automation.save`
/// takes it and `automation.get` returns it: when any of [when] happens,
/// and all of [onlyIf] hold, run [then] in order. The engine compiles and
/// checks it. The builder edits this object in place and rebuilds.
///
/// ```json
/// {"id"?: "evening", "name": "Evening", "when": [Trigger],
///  "onlyIf": [Condition], "then": [Step], "mode"?: ..., "cooldownSeconds"?: n}
/// ```
class RuleSpec {
  RuleSpec({
    this.name = '',
    List<RuleTrigger>? when,
    List<RuleCondition>? onlyIf,
    List<RuleStep>? then,
    Json? extra,
  }) : when = when ?? [],
       onlyIf = onlyIf ?? [],
       then = then ?? [],
       extra = extra ?? {};

  factory RuleSpec.fromJson(Json json) => RuleSpec(
    name: '${json['name'] ?? ''}',
    when: [for (final t in _maps(json['when'])) RuleTrigger.fromJson(t)],
    onlyIf: [for (final c in _maps(json['onlyIf'])) RuleCondition.fromJson(c)],
    then: RuleStep.listFromJson(json['then']),
    extra: {
      for (final e in json.entries)
        if (!const {'name', 'when', 'onlyIf', 'then'}.contains(e.key))
          e.key: e.value,
    },
  );

  String name;
  final List<RuleTrigger> when;
  final List<RuleCondition> onlyIf;
  final List<RuleStep> then;

  /// The root keys the builder does not edit (`id`, `mode`,
  /// `cooldownSeconds`, `enabled`), kept so saving does not drop them.
  final Json extra;

  /// Whether the engine would take it as a whole rule: a trigger and a
  /// step, and every group filled ([ruleMissing] says what is not).
  bool get complete => ruleMissing(toJson()) == null;

  /// What still keeps it from being saved, in the engine's words, or null.
  String? get missing => ruleMissing(toJson());

  /// Whether [then] is all keep steps.
  bool get onlyKeeps => then.isNotEmpty && then.every((s) => s is KeepStep);

  /// Whether the first failed step stops the rest. Without it every step
  /// runs and failures go to the run log.
  bool get stopOnError => extra['stopOnError'] == true;
  set stopOnError(bool stop) =>
      stop ? extra['stopOnError'] = true : extra.remove('stopOnError');

  /// Whether a trigger asks the person before the rule runs. Running it
  /// by hand never asks.
  bool get askFirst => extra['askFirst'] == true;
  set askFirst(bool ask) => _flag('askFirst', ask);

  /// Whether a run that completes is announced as "name ran".
  bool get notifyOnRun => extra['notifyOnRun'] == true;
  set notifyOnRun(bool notify) => _flag('notifyOnRun', notify);

  /// One of [automationColors], or null for the default look.
  String? get color => extra['color'] as String?;
  set color(String? value) =>
      value == null ? extra.remove('color') : extra['color'] = value;

  /// One of [automationIconNames], or null for the default look.
  String? get icon => extra['icon'] as String?;
  set icon(String? value) =>
      value == null ? extra.remove('icon') : extra['icon'] = value;

  void _flag(String key, bool on) => on ? extra[key] = true : extra.remove(key);

  /// How a start that comes while it is still running is handled: one of
  /// [RunModes.all], or null for the engine's default (single, or parallel
  /// with a keep step).
  String? get mode => extra['mode'] as String?;
  set mode(String? value) =>
      value == null ? extra.remove('mode') : extra['mode'] = value;

  /// The least time between two runs, in seconds, or 0 for none.
  int get cooldownSeconds => (extra['cooldownSeconds'] as num?)?.toInt() ?? 0;
  set cooldownSeconds(int seconds) => seconds <= 0
      ? extra.remove('cooldownSeconds')
      : extra['cooldownSeconds'] = seconds;

  Json toJson() => {
    ...extra,
    'name': name,
    'when': [for (final t in when) t.toJson()],
    if (onlyIf.isNotEmpty) 'onlyIf': [for (final c in onlyIf) c.toJson()],
    'then': [for (final s in then) s.toJson()],
  };
}

/// The run modes the engine takes (`RunMode` in its `dag/flow.dart`).
abstract final class RunModes {
  static const single = 'single';
  static const restart = 'restart';
  static const queued = 'queued';
  static const parallel = 'parallel';
  static const all = [single, restart, queued, parallel];

  /// The modes a rule with a keep step may use.
  static const forKeeps = [parallel, queued];
}

/// The colours an automation can take (`color` in a rule spec).
const automationColors = [
  '#00F5D4',
  '#4D9DFF',
  '#A78BFA',
  '#F472B6',
  '#FB923C',
  '#FACC15',
  '#34D399',
  '#94A3B8',
];

/// The icons an automation can take (`icon` in a rule spec).
const automationIconNames = [
  'bolt',
  'home',
  'sunrise',
  'moon',
  'tv',
  'lightbulb',
  'movie',
  'music',
  'fan',
  'lock',
  'car',
  'bell',
  'heart',
  'star',
  'leaf',
  'fire',
];

/// Whether [steps] has a step, and each group in it is filled, by the
/// engine's own check.
bool stepsComplete(List<RuleStep> steps) =>
    stepsFilled([for (final s in steps) s.toJson()]);

List<Json> _maps(Object? list) => [
  for (final m in (list as List? ?? const []))
    if (m is Map) Map<String, Object?>.from(m),
];

const weekDays = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];

enum OnMode { change, event, crosses }

/// What starts a rule:
///
/// - `{"on": "thing.key", "change": {"to"?: v}}`: the state key changed.
/// - `{"on": "thing.key", "event": true, "match"?: {...}}`: the thing raised
///   the event `key`.
/// - `{"on": "thing.key", "crosses": {"above" | "below": n}}`.
/// - `{"time": "HH:MM", "days"?: ["mon", ...]}`.
/// - `{"interval": seconds}`.
/// - `{"manual": true}`: only when run by hand.
sealed class RuleTrigger {
  const RuleTrigger();

  factory RuleTrigger.fromJson(Json json) {
    if (json['time'] case final String at) {
      return TimeTrigger(at, days: [...?(json['days'] as List?)?.cast()]);
    }
    if (json['sun'] case final String event) {
      return SunTrigger(
        event,
        offsetMinutes: (json['offset'] as num?)?.toInt() ?? 0,
        days: [...?(json['days'] as List?)?.cast()],
      );
    }
    if (json['interval'] case final num seconds) {
      return IntervalTrigger(
        seconds.toInt(),
        offsetSeconds: (json['offset'] as num?)?.toInt() ?? 0,
        between: (json['between'] as List?)?.cast<String>(),
      );
    }
    if (json['mqtt'] case final String topic) {
      return MqttTrigger.fromJson(topic, json);
    }
    if (json['webhook'] case final String id) return WebhookTrigger(id);
    if (json['manual'] == true) return const ManualTrigger();
    if (json['people'] case final String kind) return PeopleTrigger(kind);
    if (json['on'] == null && json['event'] == EngineStartTrigger.event) {
      return const EngineStartTrigger();
    }
    return OnTrigger.fromJson(json);
  }

  Json toJson();
}

/// The household as one: `first_arrives` (the first person gets home) or
/// `last_leaves` (the last person leaves).
class PeopleTrigger extends RuleTrigger {
  PeopleTrigger(this.kind);

  static const firstArrives = 'first_arrives';
  static const lastLeaves = 'last_leaves';

  String kind;

  @override
  Json toJson() => {'people': kind};
}

/// Once, when OmniFlow starts running automations.
class EngineStartTrigger extends RuleTrigger {
  const EngineStartTrigger();

  static const event = 'engine_started';

  @override
  Json toJson() => {'event': event};
}

class OnTrigger extends RuleTrigger {
  OnTrigger({
    required this.thing,
    required this.key,
    this.mode = OnMode.change,
    this.to,
    this.hasTo = false,
    this.match,
    this.above,
    this.below,
    this.forMs,
  });

  factory OnTrigger.fromJson(Json json) {
    final (thing, key) = splitRef('${json['on'] ?? ''}');
    if (json['event'] == true) {
      return OnTrigger(
        thing: thing,
        key: key,
        mode: OnMode.event,
        match: (json['match'] as Map?)?.cast(),
      );
    }
    if (json['crosses'] case final Map crosses) {
      return OnTrigger(
        thing: thing,
        key: key,
        mode: OnMode.crosses,
        above: crosses['above'] as num?,
        below: crosses['below'] as num?,
        forMs: (json['for'] as num?)?.toInt(),
      );
    }
    final change = json['change'] is Map ? json['change'] as Map : const {};
    return OnTrigger(
      thing: thing,
      key: key,
      to: change['to'],
      hasTo: change.containsKey('to'),
      forMs: (json['for'] as num?)?.toInt(),
    );
  }

  /// How long the state must hold before it fires, or null for at once.
  /// Only a change to a value or a crossing has a state to hold.
  int? forMs;

  /// Whether this trigger has a state that can be held for a time.
  bool get canHold =>
      mode == OnMode.crosses || (mode == OnMode.change && hasTo);

  String thing;
  String key;
  OnMode mode;

  /// The value a change must reach, when [hasTo]. A change to null is a
  /// real choice, so presence is kept apart from the value.
  Object? to;
  bool hasTo;
  Map<String, Object?>? match;
  num? above;
  num? below;

  String get ref => '$thing.$key';

  @override
  Json toJson() => {
    'on': ref,
    ...switch (mode) {
      OnMode.change => {
        'change': {if (hasTo) 'to': to},
      },
      OnMode.event => {'event': true, 'match': ?match},
      OnMode.crosses => {
        'crosses': above != null ? {'above': above} : {'below': below},
      },
    },
    if (canHold) 'for': ?forMs,
  };
}

class TimeTrigger extends RuleTrigger {
  TimeTrigger(this.at, {List<String>? days}) : days = days ?? [];

  String at;
  final List<String> days;

  @override
  Json toJson() => {'time': at, if (days.isNotEmpty) 'days': days};
}

/// At sunrise or sunset at home, moved by [offsetMinutes] (before when
/// negative), on [days] or every day.
class SunTrigger extends RuleTrigger {
  SunTrigger(this.event, {this.offsetMinutes = 0, List<String>? days})
    : days = days ?? [];

  /// `sunrise` or `sunset`.
  String event;
  int offsetMinutes;
  final List<String> days;

  @override
  Json toJson() => {
    'sun': event,
    if (offsetMinutes != 0) 'offset': offsetMinutes,
    if (days.isNotEmpty) 'days': days,
  };
}

/// Every [seconds]. With [offsetSeconds] or [between] it is lined up on
/// the clock: "every hour at :05", "every 15 min from 09:00 to 18:00".
class IntervalTrigger extends RuleTrigger {
  IntervalTrigger(this.seconds, {this.offsetSeconds = 0, this.between});

  int seconds;
  int offsetSeconds;

  /// `[start, end]` as `HH:MM`, or null for all day.
  List<String>? between;

  @override
  Json toJson() => {
    'interval': seconds,
    if (offsetSeconds > 0) 'offset': offsetSeconds,
    'between': ?between,
  };
}

/// A message on a broker topic: `{"mqtt": "home/+/temp", "broker"?: id,
/// "payload"?: "exact text", "path"?: "state.temp", "value"?: v}`. `+` is
/// one level of the topic and `#` the rest. With [path] the message is
/// read as JSON and the value there must be [value] (or only exist, when
/// [hasValue] is false); with [payload] the text must be it.
class MqttTrigger extends RuleTrigger {
  MqttTrigger(
    this.topic, {
    this.broker,
    this.payload,
    this.path,
    this.value,
    this.hasValue = false,
  });

  factory MqttTrigger.fromJson(String topic, Json json) => MqttTrigger(
    topic,
    broker: json['broker'] as String?,
    payload: json['payload'] as String?,
    path: json['path'] as String?,
    value: json['value'],
    hasValue: json.containsKey('value'),
  );

  String topic;

  /// The broker's id, or null for the default broker.
  String? broker;
  String? payload;
  String? path;
  Object? value;
  bool hasValue;

  @override
  Json toJson() => {
    'mqtt': topic,
    'broker': ?broker,
    'payload': ?payload,
    'path': ?path,
    if (path != null && hasValue) 'value': value,
  };
}

/// Another service calls the hub's webhook [id]: `{"webhook": id}`. It
/// runs only on the hub, which is the one that listens.
class WebhookTrigger extends RuleTrigger {
  WebhookTrigger(this.id);

  String id;

  @override
  Json toJson() => {'webhook': id};
}

class ManualTrigger extends RuleTrigger {
  const ManualTrigger();

  @override
  Json toJson() => {'manual': true};
}

/// What must hold for a rule to go on:
///
/// - `{"state": "thing.key" | "var": "$Name" | "msg": "key", "op": "==",
///   "value": v}`, where `v` is a literal or `{"state" | "var" | "msg": ...}`
/// - `{"between": ["HH:MM", "HH:MM"]}`, across midnight when the first is
///   later
/// - `{"days": ["sat", "sun"]}`
/// - `{"not": ...}`, `{"anyOf": [...]}`, `{"allOf": [...]}`, kept as written
sealed class RuleCondition {
  const RuleCondition();

  factory RuleCondition.fromJson(Json json) {
    if (json['between'] case [final String start, final String end]) {
      return BetweenCondition(start, end);
    }
    if (json['days'] case final List days) {
      return DaysCondition(days.cast());
    }
    if (json['people'] case final String kind) return PeopleCondition(kind);
    if (json['sun'] case final Map sun) {
      return SunCondition.fromJson(Map<String, Object?>.from(sun));
    }
    for (final kind in GroupCondition.kinds) {
      if (json[kind] case final List list) {
        return GroupCondition(kind, [
          for (final c in _maps(list)) RuleCondition.fromJson(c),
        ]);
      }
    }
    if (json['not'] case final Map inner) {
      return NotCondition(
        RuleCondition.fromJson(Map<String, Object?>.from(inner)),
      );
    }
    for (final source in CompareCondition.sources) {
      if (json[source] case final String ref) {
        return CompareCondition(
          source,
          ref,
          '${json['op'] ?? '=='}',
          json['value'],
        );
      }
    }
    return UnknownCondition(json);
  }

  Json toJson();
}

class CompareCondition extends RuleCondition {
  CompareCondition(this.source, this.ref, this.op, this.value);

  static const sources = ['state', 'var', 'msg'];

  /// `state` (a thing's current state, [ref] `thing.key`), `var` or `msg`.
  String source;
  String ref;
  String op;
  Object? value;

  @override
  Json toJson() => {source: ref, 'op': op, 'value': value};
}

class BetweenCondition extends RuleCondition {
  BetweenCondition(this.start, this.end);

  String start;
  String end;

  @override
  Json toJson() => {
    'between': [start, end],
  };
}

class DaysCondition extends RuleCondition {
  DaysCondition(List<String> days) : days = [...days];

  final List<String> days;

  @override
  Json toJson() => {'days': days};
}

/// The household: `all_away` (everyone is away) or `anyone_home`.
class PeopleCondition extends RuleCondition {
  PeopleCondition(this.kind);

  static const allAway = 'all_away';
  static const anyoneHome = 'anyone_home';

  String kind;

  @override
  Json toJson() => {'people': kind};
}

/// Between one sun event and the next of the other kind, at home: after
/// sunset and before sunrise (dark), or after sunrise and before sunset
/// (daylight). Each end moves by its offset in minutes, earlier when
/// negative. `{"sun": {"after": "sunset", "before": "sunrise",
/// "afterOffset"?: -30, "beforeOffset"?: 0}}`.
class SunCondition extends RuleCondition {
  SunCondition({
    this.after = 'sunset',
    this.afterOffset = 0,
    this.beforeOffset = 0,
  });

  factory SunCondition.fromJson(Json json) {
    final after = json['after'] is String
        ? json['after'] as String
        : json['before'] == 'sunset'
        ? 'sunrise'
        : 'sunset';
    return SunCondition(
      after: after,
      afterOffset: (json['afterOffset'] as num?)?.toInt() ?? 0,
      beforeOffset: (json['beforeOffset'] as num?)?.toInt() ?? 0,
    );
  }

  /// `sunset` for the dark hours, `sunrise` for daylight.
  String after;
  int afterOffset;
  int beforeOffset;

  String get before => after == 'sunset' ? 'sunrise' : 'sunset';

  /// Whether it holds while it is dark.
  bool get dark => after == 'sunset';

  @override
  Json toJson() => {
    'sun': {
      'after': after,
      'before': before,
      if (afterOffset != 0) 'afterOffset': afterOffset,
      if (beforeOffset != 0) 'beforeOffset': beforeOffset,
    },
  };
}

/// A group of conditions: `anyOf` (one is enough) or `allOf` (all must
/// hold), each a list of conditions that may hold groups of their own.
class GroupCondition extends RuleCondition {
  GroupCondition(this.kind, [List<RuleCondition>? conditions])
    : conditions = conditions ?? [];

  static const anyOf = 'anyOf';
  static const allOf = 'allOf';
  static const kinds = [anyOf, allOf];

  String kind;
  final List<RuleCondition> conditions;

  bool get isAny => kind == anyOf;

  @override
  Json toJson() => {
    kind: [for (final c in conditions) c.toJson()],
  };
}

/// Holds when [inner] does not: `{"not": Condition}`.
class NotCondition extends RuleCondition {
  NotCondition(this.inner);

  RuleCondition inner;

  @override
  Json toJson() => {'not': inner.toJson()};
}

/// A condition the builder shows but does not edit, from a newer engine,
/// kept as it came.
class UnknownCondition extends RuleCondition {
  const UnknownCondition(this.json);

  final Json json;

  @override
  Json toJson() => json;
}

/// One step of a rule:
///
/// - `{"do": "thing.capability", "params"?: {...}}`
/// - `{"toggle": "thing.capability"}`
/// - `{"wait": ms}`
/// - `{"waitFor": {"on": ..., "change" | "event" | "crosses": ...,
///   "timeoutMs": n, "onTimeout"?: [Step]}}`: the steps after it run when
///   it matches, `onTimeout` when the time runs out, and then the rule ends
/// - `{"if": [Condition], "then": [Step], "else"?: [Step]}`
/// - `{"together": [[Step], [Step], ...]}`: two or more branches at once
/// - `{"notify": {"title": "...", "body"?: "..."}}`
/// - `{"set": {"var": "$Name", "value": v}}`
/// - `{"run": "automation id"}`
sealed class RuleStep {
  const RuleStep();

  static List<RuleStep> listFromJson(Object? list) => [
    for (final s in _maps(list)) RuleStep.fromJson(s),
  ];

  factory RuleStep.fromJson(Json json) {
    if (json['do'] case final String ref) {
      final (thing, capability) = splitRef(ref);
      return DoStep(
        thing,
        capability,
        params: Map<String, Object?>.from(json['params'] as Map? ?? const {}),
        extra: {
          for (final e in json.entries)
            if (e.key != 'do' && e.key != 'params') e.key: e.value,
        },
      );
    }
    if (json['ask'] case final Map ask) {
      return AskStep.fromJson(Map<String, Object?>.from(ask));
    }
    if (json['get'] case final Map get) {
      final m = Map<String, Object?>.from(get);
      return GetStep(
        '${m.remove('from') ?? ''}',
        path: '${m.remove('path') ?? ''}',
        as: m.remove('as') as String?,
        extra: m,
      );
    }
    if (json['text'] case final Map text) {
      final m = Map<String, Object?>.from(text);
      return TextStep(
        '${m.remove('value') ?? ''}',
        op: m.remove('op') as String?,
        as: m.remove('as') as String?,
        extra: m,
      );
    }
    if (json['math'] case final Map math) {
      final m = Map<String, Object?>.from(math);
      return MathStep(
        '${m.remove('expr') ?? ''}',
        as: m.remove('as') as String?,
        extra: m,
      );
    }
    if (json['date'] case final Map date) {
      final m = Map<String, Object?>.from(date);
      return DateStep(
        '${m.remove('format') ?? 'HH:mm'}',
        offsetMinutes: (m.remove('offsetMinutes') as num?)?.toInt(),
        as: m.remove('as') as String?,
        extra: m,
      );
    }
    if (json['forEach'] case final Map each) {
      final m = Map<String, Object?>.from(each);
      return ForEachStep(
        over: m.remove('in'),
        as: m.remove('as') as String?,
        steps: listFromJson(m.remove('do')),
        max: (m.remove('max') as num?)?.toInt(),
        extra: m,
      );
    }
    if (json['toggle'] case final String ref) {
      final (thing, capability) = splitRef(ref);
      return ToggleStep(thing, capability);
    }
    if (json['wait'] case final num ms) return WaitStep(ms.toInt());
    if (json['waitFor'] case final Map wait) {
      final w = Map<String, Object?>.from(wait);
      return WaitForStep(
        OnTrigger.fromJson(w),
        timeoutMs: (w['timeoutMs'] as num? ?? 60000).toInt(),
        onTimeout: listFromJson(w['onTimeout']),
      );
    }
    if (json.containsKey('if')) {
      final conditions = json['if'] is Map ? [json['if']] : json['if'];
      return IfStep(
        conditions: [
          for (final c in _maps(conditions)) RuleCondition.fromJson(c),
        ],
        then: listFromJson(json['then']),
        otherwise: listFromJson(json['else']),
      );
    }
    if (json['together'] case final List branches) {
      return TogetherStep([for (final b in branches) listFromJson(b)]);
    }
    if (json['try'] case final List tried) {
      return TryStep(
        steps: listFromJson(tried),
        otherwise: listFromJson(json['otherwise']),
      );
    }
    if (json['repeat'] case final Map repeat) {
      final r = Map<String, Object?>.from(repeat);
      final until = r['until'] is Map ? [r['until']] : r['until'];
      return RepeatStep(
        steps: listFromJson(r['do']),
        times: (r['times'] as num?)?.toInt(),
        everyMs: (r['every'] as num?)?.toInt() ?? 0,
        until: [for (final c in _maps(until)) RuleCondition.fromJson(c)],
      );
    }
    if (json['http'] case final Map h) {
      final m = Map<String, Object?>.from(h);
      return HttpStep(
        '${m.remove('url') ?? ''}',
        method: '${m.remove('method') ?? 'GET'}',
        body: m.remove('body'),
        extra: m,
      );
    }
    if (json['notify'] case final String title) return NotifyStep(title);
    if (json['notify'] case final Map n) {
      final payload = Map<String, Object?>.from(n);
      return NotifyStep(
        '${payload.remove('title') ?? ''}',
        // A body that is not text stays in extra, as it came.
        body: payload['body'] is String
            ? payload.remove('body') as String
            : null,
        extra: payload,
      );
    }
    if (json['set'] case final Map s) return SetStep('${s['var']}', s['value']);
    if (json['run'] case final String id) return RunStep(id);
    if (json['publish'] case final Map publish) {
      return PublishStep.fromJson(Map<String, Object?>.from(publish));
    }
    if (json['keep'] case final Map keep) {
      final k = Map<String, Object?>.from(keep);
      final (thing, capability) = splitRef('${k['target'] ?? ''}');
      return KeepStep(
        thing,
        capability,
        value: k['value'],
        whileConditions: [
          for (final c in _maps(k['while'])) RuleCondition.fromJson(c),
        ],
        release: k['release'],
        hasRelease: k.containsKey('release'),
      );
    }
    return UnknownStep(json);
  }

  Json toJson();
}

/// `thing.key` split at its first dot.
(String, String) splitRef(String ref) {
  final dot = ref.indexOf('.');
  return dot < 0 ? (ref, '') : (ref.substring(0, dot), ref.substring(dot + 1));
}

class DoStep extends RuleStep {
  DoStep(this.thing, this.capability, {Json? params, Json? extra})
    : params = params ?? {},
      extra = extra ?? {};

  String thing;
  String capability;
  Json params;

  /// Other keys of the step (`as`), kept as they came.
  final Json extra;

  @override
  Json toJson() => {
    ...extra,
    'do': '$thing.$capability',
    if (params.isNotEmpty) 'params': params,
  };
}

/// The run variable a step stores its value in when it names none.
const defaultAs = {
  'ask': '%answer',
  'get': '%value',
  'text': '%text',
  'math': '%result',
  'date': '%date',
  'forEach': '%item',
  'http': '%reply',
};

/// Asks the person from a notification and waits for the answer: one of
/// [choices], or typed text when [input]. The answer goes into [as]
/// (`%answer` when null). On timeout it takes [defaultAnswer].
class AskStep extends RuleStep {
  AskStep(
    this.title, {
    this.body,
    List<String>? choices,
    this.input,
    this.defaultAnswer,
    this.timeoutMs,
    this.as,
    Json? extra,
  }) : choices = choices ?? [],
       extra = extra ?? {};

  factory AskStep.fromJson(Json ask) {
    final m = Map<String, Object?>.from(ask);
    return AskStep(
      '${m.remove('title') ?? ''}',
      body: m.remove('body') as String?,
      choices: [for (final c in (m.remove('choices') as List? ?? [])) '$c'],
      input: m.remove('input') as bool?,
      defaultAnswer: m.remove('default') as String?,
      timeoutMs: (m.remove('timeoutMs') as num?)?.toInt(),
      as: m.remove('as') as String?,
      extra: m,
    );
  }

  String title;
  String? body;
  final List<String> choices;
  bool? input;
  String? defaultAnswer;
  int? timeoutMs;
  String? as;
  final Json extra;

  /// Whether it asks for typed text instead of a choice.
  bool get asksForText => input == true || choices.isEmpty;

  @override
  Json toJson() => {
    'ask': {
      ...extra,
      'title': title,
      'body': ?body,
      if (choices.isNotEmpty) 'choices': choices,
      'input': ?input,
      'default': ?defaultAnswer,
      'timeoutMs': ?timeoutMs,
      'as': ?as,
    },
  };
}

/// Reads [path] (dotted, `[n]` for list items) out of the value [from].
class GetStep extends RuleStep {
  GetStep(this.from, {this.path = '', this.as, Json? extra})
    : extra = extra ?? {};

  String from;
  String path;
  String? as;
  final Json extra;

  @override
  Json toJson() => {
    'get': {...extra, 'from': from, 'path': path, 'as': ?as},
  };
}

/// Makes text from [value] (templates filled), changed by [op]: `none`,
/// `upper`, `lower` or `trim`.
class TextStep extends RuleStep {
  TextStep(this.value, {this.op, this.as, Json? extra}) : extra = extra ?? {};

  String value;
  String? op;
  String? as;
  final Json extra;

  @override
  Json toJson() => {
    'text': {...extra, 'value': value, 'op': ?op, 'as': ?as},
  };
}

/// Works out [expr]: numbers, + - * / %, parentheses and round().
class MathStep extends RuleStep {
  MathStep(this.expr, {this.as, Json? extra}) : extra = extra ?? {};

  String expr;
  String? as;
  final Json extra;

  @override
  Json toJson() => {
    'math': {...extra, 'expr': expr, 'as': ?as},
  };
}

/// The time now plus [offsetMinutes], written in [format].
class DateStep extends RuleStep {
  DateStep(this.format, {this.offsetMinutes, this.as, Json? extra})
    : extra = extra ?? {};

  String format;
  int? offsetMinutes;
  String? as;
  final Json extra;

  @override
  Json toJson() => {
    'date': {
      ...extra,
      'format': format,
      'offsetMinutes': ?offsetMinutes,
      'as': ?as,
    },
  };
}

/// Runs [steps] once for each item of [over], with the item in [as]
/// (`%item` when null). [over] is a template that gives a list, a list, or
/// `room:<Room name>` for every device in a room.
class ForEachStep extends RuleStep {
  ForEachStep({
    this.over = '',
    this.as,
    List<RuleStep>? steps,
    this.max,
    Json? extra,
  }) : steps = steps ?? [],
       extra = extra ?? {};

  static const roomPrefix = 'room:';

  Object? over;
  String? as;
  final List<RuleStep> steps;
  int? max;
  final Json extra;

  /// The room it goes through, when [over] names one.
  String? get room => switch (over) {
    final String s when s.startsWith(roomPrefix) => s.substring(
      roomPrefix.length,
    ),
    _ => null,
  };

  @override
  Json toJson() => {
    'forEach': {
      ...extra,
      'in': over,
      'as': ?as,
      'do': [for (final s in steps) s.toJson()],
      'max': ?max,
    },
  };
}

class ToggleStep extends RuleStep {
  ToggleStep(this.thing, this.capability);

  String thing;
  String capability;

  @override
  Json toJson() => {'toggle': '$thing.$capability'};
}

class WaitStep extends RuleStep {
  WaitStep(this.ms);

  int ms;

  @override
  Json toJson() => {'wait': ms};
}

class WaitForStep extends RuleStep {
  WaitForStep(this.until, {this.timeoutMs = 60000, List<RuleStep>? onTimeout})
    : onTimeout = onTimeout ?? [];

  OnTrigger until;
  int timeoutMs;
  final List<RuleStep> onTimeout;

  @override
  Json toJson() => {
    'waitFor': {
      ...until.toJson(),
      'timeoutMs': timeoutMs,
      if (onTimeout.isNotEmpty)
        'onTimeout': [for (final s in onTimeout) s.toJson()],
    },
  };
}

class IfStep extends RuleStep {
  IfStep({
    List<RuleCondition>? conditions,
    List<RuleStep>? then,
    List<RuleStep>? otherwise,
  }) : conditions = conditions ?? [],
       then = then ?? [],
       otherwise = otherwise ?? [];

  final List<RuleCondition> conditions;
  final List<RuleStep> then;
  final List<RuleStep> otherwise;

  @override
  Json toJson() => {
    'if': [for (final c in conditions) c.toJson()],
    'then': [for (final s in then) s.toJson()],
    if (otherwise.isNotEmpty) 'else': [for (final s in otherwise) s.toJson()],
  };
}

class TogetherStep extends RuleStep {
  TogetherStep([List<List<RuleStep>>? branches])
    : branches = branches ?? [[], []];

  final List<List<RuleStep>> branches;

  @override
  Json toJson() => {
    'together': [
      for (final b in branches) [for (final s in b) s.toJson()],
    ],
  };
}

/// Runs [steps]. When a device step in them fails (an app that is not
/// installed, a light that does not answer), [otherwise] runs instead of
/// the rest of them.
class TryStep extends RuleStep {
  TryStep({List<RuleStep>? steps, List<RuleStep>? otherwise})
    : steps = steps ?? [],
      otherwise = otherwise ?? [];

  final List<RuleStep> steps;
  final List<RuleStep> otherwise;

  @override
  Json toJson() => {
    'try': [for (final s in steps) s.toJson()],
    if (otherwise.isNotEmpty)
      'otherwise': [for (final s in otherwise) s.toJson()],
  };
}

/// Runs [steps] again and again: at most [times] times, waiting [everyMs]
/// between passes, and stopping before a pass once [until] all hold.
class RepeatStep extends RuleStep {
  RepeatStep({
    List<RuleStep>? steps,
    this.times = 10,
    this.everyMs = 3000,
    List<RuleCondition>? until,
  }) : steps = steps ?? [],
       until = until ?? [];

  final List<RuleStep> steps;
  int? times;
  int everyMs;
  final List<RuleCondition> until;

  @override
  Json toJson() => {
    'repeat': {
      'do': [for (final s in steps) s.toJson()],
      'times': ?times,
      if (everyMs > 0) 'every': everyMs,
      if (until.isNotEmpty) 'until': [for (final c in until) c.toJson()],
    },
  };
}

class SetStep extends RuleStep {
  SetStep(this.name, this.value);

  String name;
  Object? value;

  @override
  Json toJson() => {
    'set': {'var': name, 'value': value},
  };
}

/// A web request: [url] with [method], and [body] sent as JSON when it
/// is not text. Headers and anything newer are kept in [extra].
class HttpStep extends RuleStep {
  HttpStep(this.url, {this.method = 'GET', this.body, Json? extra})
    : extra = extra ?? {};

  String url;
  String method;
  Object? body;
  final Json extra;

  @override
  Json toJson() => {
    'http': {
      ...extra,
      'url': url,
      if (method != 'GET') 'method': method,
      'body': ?body,
    },
  };
}

class NotifyStep extends RuleStep {
  NotifyStep(this.title, {this.body, Json? extra}) : extra = extra ?? {};

  String title;
  String? body;

  /// Other announcement fields a rule carried, kept as they came.
  final Json extra;

  @override
  Json toJson() => {
    'notify': {...extra, 'title': title, 'body': ?body},
  };
}

class RunStep extends RuleStep {
  RunStep(this.automationId);

  String automationId;

  @override
  Json toJson() => {'run': automationId};
}

/// Sends a message on a broker topic: `{"publish": {"topic": "...",
/// "payload"?: text or JSON with {{...}} filled, "retain"?: false,
/// "qos"?: 0 | 1 | 2, "broker"?: id}}`.
class PublishStep extends RuleStep {
  PublishStep(
    this.topic, {
    this.payload,
    this.retain = false,
    this.qos = 1,
    this.broker,
  });

  factory PublishStep.fromJson(Json json) => PublishStep(
    '${json['topic'] ?? ''}',
    payload: json['payload'],
    retain: json['retain'] == true,
    qos: (json['qos'] as num?)?.toInt() ?? 1,
    broker: json['broker'] as String?,
  );

  String topic;
  Object? payload;
  bool retain;
  int qos;

  /// The broker's id, or null for the default broker.
  String? broker;

  @override
  Json toJson() => {
    'publish': {
      'topic': topic,
      'payload': ?payload,
      if (retain) 'retain': true,
      if (qos != 1) 'qos': qos,
      'broker': ?broker,
    },
  };
}

/// `{"keep": {"target": "thing.action", "value": v, "while": [Condition],
/// "release"?: v}}`: holds the target at [value] while every condition
/// holds, and sends [release] once they stop (the opposite of a boolean
/// [value] when it is left out). Keep steps go last in a rule's then.
class KeepStep extends RuleStep {
  KeepStep(
    this.thing,
    this.capability, {
    this.value = true,
    List<RuleCondition>? whileConditions,
    this.release,
    this.hasRelease = false,
  }) : whileConditions = whileConditions ?? [];

  String thing;
  String capability;
  Object? value;
  final List<RuleCondition> whileConditions;
  Object? release;
  bool hasRelease;

  @override
  Json toJson() => {
    'keep': {
      'target': '$thing.$capability',
      'value': value,
      'while': [for (final c in whileConditions) c.toJson()],
      if (hasRelease) 'release': release,
    },
  };
}

/// A step a newer engine wrote that this app cannot edit. It is kept as it
/// came, so saving the rule does not drop it.
class UnknownStep extends RuleStep {
  const UnknownStep(this.json);

  final Json json;

  @override
  Json toJson() => json;
}

/// What a person types as a value, read by the engine's [typedValue] so
/// the app, the CLI and an agent read the same words: on and yes are true,
/// off and no are false, numbers are numbers, the rest is text.
Object? wordValue(String text) => typedValue(text);

/// A typed literal from a text field, read the same way as [wordValue].
Object? literalFromText(String text) => typedValue(text);

/// A duration in ms as the largest whole unit: `90 s`, `5 min`, `2 h`.
String durationText(int ms) {
  if (ms % 3600000 == 0 && ms >= 3600000) return '${ms ~/ 3600000} h';
  if (ms % 60000 == 0 && ms >= 60000) return '${ms ~/ 60000} min';
  if (ms % 1000 == 0) return '${ms ~/ 1000} s';
  return '$ms ms';
}
