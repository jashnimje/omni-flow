import 'dart:convert';
import 'dart:io';

import 'api_error.dart';
import 'command_args.dart';
import 'engine_core.dart';
import 'house_things.dart' as house_things;
import '../dag/rules.dart' show normalizeRule, ruleIdFor;
import '../dag/templates.dart';
import '../devices/device.dart';
import '../devices/device_service.dart' show stateKeyOf;
import '../manifest/capability.dart';
import '../manifest/driver_manifest.dart';
import '../manifest/validation.dart';
import '../storage/database.dart';

/// What a shared automation file says it is.
const automationFileKind = 'omniflow.automation';

/// What a shared template file says it is.
const templateFileKind = 'omniflow.template';

/// The newest file version this engine reads and the one it writes.
const shareFileVersion = 1;

/// The gallery group the user's own templates show in.
const userTemplateCategory = 'Your templates';

/// The placeholder kinds a saved or imported template may use: the ones
/// the app can fill from the user's things and times.
const userTemplateKinds = {
  'person',
  'tag',
  'sensor',
  'toggle',
  'toggles',
  'time',
  'duration',
  'number',
  'text',
};

/// The keys of a rule, scene or flow whose value names a thing by
/// `thing.key`.
const _refKeys = {'on', 'do', 'state', 'toggle', 'target'};

/// The keys of a flow node's config that name a thing by its id alone.
const _idKeys = {'thing', 'deviceId'};

final _thingKey = RegExp(r'^([a-z][a-z0-9_]*)\.([a-z][a-z0-9_]*)$');
final _bareId = RegExp(r'^[a-z][a-z0-9_]*$');
final _token = RegExp(r'<([a-z][a-z0-9_]*)>');

/// One automation, and the user's saved templates, as files to share.
///
/// - `automation.export {id}`: `{file, text, fileName}`. The file is
///   `{kind: omniflow.automation, version, form, name, spec, things}`:
///   the automation in the form it was written in, and for each thing it
///   names that thing's name and kind, so a home that lacks one can say
///   which. Nothing else of the home goes in: no addresses, no secrets, no
///   whether it is on or approved.
/// - `automation.import {text, things?, check?, replace?}`: checks the file
///   and saves its automation untrusted, as an agent's save is, so a risky
///   step waits for approval. `things` points a thing of the file at one of
///   this home's (`{"desk_lamp": "lamp"}`). With `check: true` it saves
///   nothing and says what it would save and which things are missing.
/// - `automation.template.save {id, name?, description?}`: a template made
///   from the rule [id], with a placeholder for each thing and time it
///   names, each defaulting to what the rule had.
/// - `automation.template.remove {id}`, `automation.template.export {id}`
///   and `automation.template.import {text}`. An imported template is
///   untrusted: what is saved from it is saved as an import is.
class AutomationShare {
  AutomationShare(this._core, Directory home, {required this.call})
    : templates = UserTemplates(File('${home.absolute.path}/templates.json'));

  final EngineCore _core;

  /// The engine's command table, so an import saves as any save does.
  final Future<Map<String, Object?>> Function(String, Map<String, Object?>)
  call;

  final UserTemplates templates;

  Map<String, CommandHandler> get commands => {
    'automation.export': export,
    'automation.import': import,
    'automation.template.save': saveTemplate,
    'automation.template.remove': removeTemplate,
    'automation.template.export': exportTemplate,
    'automation.template.import': importTemplate,
  };

  Future<Map<String, Object?>> _ok(
    String command,
    Map<String, Object?> args, {
    String specPath = 'spec',
  }) async {
    final result = await call(command, args);
    if (result['ok'] == true) return {...result}..remove('ok');
    final error = result['error'] as Map;
    throw ApiError(
      '${error['type']}',
      '${error['message']}',
      issues: [
        for (final i in (error['issues'] as List? ?? const []))
          if (i is Map)
            ValidationIssue('$specPath.${i['path']}', '${i['message']}'),
      ],
    );
  }

  Future<List<Device>> _devices() => DriftDeviceStore(_core.db).all();

  Set<String> _builtIns() => {
    ...house_things.builtInThings.keys,
    ..._core.builtInThings.keys,
  };

  Future<Map<String, Object?>> export(Map<String, Object?> args) async {
    final id = stringArg(args, 'id');
    final got = await _ok('automation.get', {
      'id': id,
      'house': ?args['house'],
    });
    final form = '${got['source']}';
    final spec = _cleanSpec(
      form,
      Map<String, Object?>.from(got['spec'] as Map),
    );
    final devices = {for (final d in await _devices()) d.id: d};
    final things = <String, Object?>{
      for (final ref in thingRefs(spec).toList()..sort())
        if (devices[ref] case final d?)
          ref: {'name': d.name, 'kind': _kindOf(d)},
    };
    final file = {
      'kind': automationFileKind,
      'version': shareFileVersion,
      'form': form,
      'name': got['name'] ?? spec['name'],
      'spec': spec,
      if (things.isNotEmpty) 'things': things,
    };
    return {
      'file': file,
      'text': const JsonEncoder.withIndent('  ').convert(file),
      'fileName': '$id.omniflow.json',
    };
  }

  String _kindOf(Device d) =>
      _core.registry[d.driverId]?.category ?? d.driverId;

  /// [spec] without what belongs to this home's copy alone: whether it is
  /// on, and a flow's trust mark.
  static Map<String, Object?> _cleanSpec(
    String form,
    Map<String, Object?> spec,
  ) => {
    for (final e in spec.entries)
      if (!const {'enabled', 'trusted', '_trusted', 'approved'}.contains(e.key))
        e.key: e.value,
  };

  Future<Map<String, Object?>> import(Map<String, Object?> args) async {
    final file = _envelope(args, automationFileKind);
    final issues = IssueCollector();
    final form = file['form'];
    if (form is! String || !FlowRecord.sources.contains(form)) {
      issues.add('form', 'must be one of ${FlowRecord.sources.join(', ')}');
    }
    final rawSpec = file['spec'];
    if (rawSpec is! Map) issues.add('spec', 'must be an object');
    final rawThings = file['things'];
    if (rawThings != null && rawThings is! Map) {
      issues.add('things', 'must be an object of names by thing id');
    }
    final mapping = args['things'];
    if (mapping != null &&
        (mapping is! Map ||
            mapping.entries.any(
              (e) => e.value is! String || !_bareId.hasMatch('${e.value}'),
            ))) {
      issues.add('things', 'must map each thing id of the file to a thing id');
    }
    _throwIf(issues, 'This file');
    var spec = Map<String, Object?>.from(rawSpec as Map);
    if (mapping is Map && mapping.isNotEmpty) {
      spec = Map<String, Object?>.from(
        renameThings(spec, {
          for (final e in mapping.entries) '${e.key}': '${e.value}',
        }) as Map,
      );
    }
    final named = rawThings is Map ? rawThings : const {};
    final have = {for (final d in await _devices()) d.id, ..._builtIns()};
    final missing = [
      for (final ref in thingRefs(spec).toList()..sort())
        if (!have.contains(ref))
          {
            'id': ref,
            if (named[ref] case final Map n) ...{
              if (n['name'] is String) 'name': n['name'],
              if (n['kind'] is String) 'kind': n['kind'],
            },
          },
    ];
    final name = file['name'] is String ? file['name'] : spec['name'];
    if (args['check'] == true) {
      return {'form': form, 'name': name, 'spec': spec, 'missing': missing};
    }
    if (missing.isNotEmpty) {
      String called(Map<String, Object?> m) =>
          m['name'] is String ? '${m['name']}' : '${m['id']}';
      throw ApiError(
        'invalid',
        'This automation uses ${missing.length == 1 ? 'a thing' : 'things'} '
            'this home does not have: ${missing.map(called).join(', ')}. '
            'Pick one of yours for each, or add them first',
        issues: [
          for (final m in missing)
            ValidationIssue(
              'things.${m['id']}',
              'this home has no ${called(m)}',
            ),
        ],
      );
    }
    if (args['replace'] != true) spec = await _freeId(form as String, spec);
    final saved = await _ok('automation.save', {
      'form': form,
      'spec': spec,
      // An import is someone else's automation: its risky steps wait for
      // the user's approval, as an agent's do.
      'trusted': false,
      if (args['replace'] == true) 'replace': true,
      'house': ?args['house'],
    });
    return {
      ...saved,
      'form': form,
      'name': saved['name'] ?? name,
      'waitsForApproval': saved['approved'] == false,
    };
  }

  /// [spec] with an id no stored automation has: its own, or the one its
  /// name gives, with `_2`, `_3` on the end when taken.
  Future<Map<String, Object?>> _freeId(
    String form,
    Map<String, Object?> spec,
  ) async {
    if (form == FlowRecord.link) return spec;
    final store = DriftFlowStore(_core.db);
    final name = spec['name'];
    final base = spec['id'] is String
        ? spec['id'] as String
        : name is String && name.trim().isNotEmpty
        ? ruleIdFor(name)
        : null;
    if (base == null) return spec;
    var id = base;
    for (var n = 2; await store.get(id) != null; n++) {
      id = '${base}_$n';
    }
    return {...spec, 'id': id};
  }

  /// The file [args] carries as `text` (or `file`, already decoded), when
  /// it is of [kind] at a version this engine reads.
  static Map<String, Object?> _envelope(
    Map<String, Object?> args,
    String kind,
  ) {
    Object? json = args['file'];
    if (json == null) {
      final text = stringArg(args, 'text');
      try {
        json = jsonDecode(text);
      } on FormatException {
        throw ApiError(
          'invalid',
          'This is not an OmniFlow file: it is not readable as one',
        );
      }
    }
    if (json is! Map) {
      throw ApiError('invalid', 'This is not an OmniFlow file');
    }
    final file = Map<String, Object?>.from(json);
    final other = kind == automationFileKind
        ? templateFileKind
        : automationFileKind;
    if (file['kind'] == other) {
      throw ApiError(
        'invalid',
        kind == automationFileKind
            ? 'This file is a template. Import it with the templates'
            : 'This file is an automation. Import it as an automation',
        issues: [const ValidationIssue('kind', 'is not this kind of file')],
      );
    }
    if (file['kind'] != kind) {
      throw ApiError(
        'invalid',
        'This is not an OmniFlow file',
        issues: [ValidationIssue('kind', 'must be $kind')],
      );
    }
    final version = file['version'];
    if (version is! int || version < 1) {
      throw ApiError(
        'invalid',
        'This file has no version this OmniFlow reads',
        issues: [const ValidationIssue('version', 'must be a whole number')],
      );
    }
    if (version > shareFileVersion) {
      throw ApiError(
        'invalid',
        'This file was made by a newer OmniFlow. Update this one first',
        issues: [
          ValidationIssue('version', 'must be at most $shareFileVersion'),
        ],
      );
    }
    return file;
  }

  static void _throwIf(IssueCollector issues, String what) {
    if (!issues.hasIssues) return;
    throw ApiError(
      'invalid',
      '$what is not a whole OmniFlow file',
      issues: [
        for (final i in issues.issues)
          ValidationIssue(
            i.path.startsWith(r'$.') ? i.path.substring(2) : i.path,
            i.message,
          ),
      ],
    );
  }

  // Templates.

  Future<Map<String, Object?>> saveTemplate(Map<String, Object?> args) async {
    final id = stringArg(args, 'id');
    final got = await _ok('automation.get', {
      'id': id,
      'house': ?args['house'],
    });
    if (got['source'] != FlowRecord.rule) {
      throw ApiError('invalid', 'Only a rule can become a template');
    }
    final spec = _cleanSpec(
      FlowRecord.rule,
      Map<String, Object?>.from(got['spec'] as Map),
    )..remove('id');
    final devices = {for (final d in await _devices()) d.id: d};
    final made = templateFromRule(
      spec,
      thingNamed: (id) => devices[id]?.name,
      kindOf: (ref, at, compared) =>
          _refKind(devices, ref, at, compared: compared),
    );
    final name = optStringArg(args, 'name')?.trim();
    final template = RuleTemplate(
      id: await templates.freeId(
        name?.isNotEmpty == true ? name! : '${got['name']}',
      ),
      name: name?.isNotEmpty == true ? name! : '${got['name']}',
      description:
          optStringArg(args, 'description')?.trim() ??
          'Saved from ${got['name']}',
      placeholders: made.placeholders,
      spec: made.spec,
      category: userTemplateCategory,
      icon: spec['icon'] is String ? spec['icon'] as String : 'star',
      color: spec['color'] is String ? spec['color'] as String : '#94A3B8',
    );
    await templates.put(template, imported: false);
    return {'template': templates.jsonOf(template)};
  }

  /// The placeholder kind of [ref] where it sits ([at] is `on`, `state`,
  /// `do`, `toggle` or `target`), or null to keep it as it is.
  String? _refKind(
    Map<String, Device> devices,
    String ref,
    String at, {
    required bool compared,
  }) {
    final m = _thingKey.firstMatch(ref);
    if (m == null) return null;
    final device = devices[m.group(1)];
    if (device == null) return null;
    if (device.driverId == 'person') return 'person';
    if (device.driverId == 'nfc_tag') return 'tag';
    final manifest = _core.registry[device.driverId];
    final capability = _capability(manifest, m.group(2)!);
    final type = capability?.type;
    switch (at) {
      case 'do' || 'toggle' || 'target':
        return type == CapabilityType.toggle ? 'toggle' : null;
      case 'on' || 'state':
        return type == CapabilityType.toggle || compared ? 'sensor' : null;
    }
    return null;
  }

  static CapabilitySpec? _capability(DriverManifest? manifest, String key) {
    if (manifest == null) return null;
    return manifest.capability(key) ??
        manifest.capabilities
            .where((c) => stateKeyOf(c.stateJsonPath) == key)
            .firstOrNull;
  }

  Future<Map<String, Object?>> removeTemplate(Map<String, Object?> args) async {
    final id = stringArg(args, 'id');
    if (!await templates.remove(id)) {
      throw ApiError('not_found', 'There is no saved template $id');
    }
    return {'removed': id};
  }

  Future<Map<String, Object?>> exportTemplate(Map<String, Object?> args) async {
    final id = stringArg(args, 'id');
    final template = templates.byId(id);
    if (template == null) {
      throw ApiError('not_found', 'There is no saved template $id');
    }
    final file = {
      'kind': templateFileKind,
      'version': shareFileVersion,
      'template': template.toJson(),
    };
    return {
      'file': file,
      'text': const JsonEncoder.withIndent('  ').convert(file),
      'fileName': '$id.omniflow-template.json',
    };
  }

  Future<Map<String, Object?>> importTemplate(Map<String, Object?> args) async {
    final file = _envelope(args, templateFileKind);
    final parsed = parseUserTemplate(file['template']);
    final template = RuleTemplate(
      id: await templates.freeId(parsed.name),
      name: parsed.name,
      description: parsed.description,
      placeholders: parsed.placeholders,
      spec: parsed.spec,
      category: userTemplateCategory,
      icon: parsed.icon,
      color: parsed.color,
    );
    await templates.put(template, imported: true);
    return {'template': templates.jsonOf(template)};
  }
}

/// Every thing [spec] names: by `thing.key` under the keys a step,
/// trigger or condition names one with, a person under a notify's `to`,
/// and a flow node's `thing` or `deviceId`.
Set<String> thingRefs(Object? spec) {
  final found = <String>{};
  void walk(Object? v) {
    if (v is List) {
      v.forEach(walk);
      return;
    }
    if (v is! Map) return;
    for (final e in v.entries) {
      final value = e.value;
      if (_refKeys.contains(e.key) && value is String) {
        if (_thingKey.firstMatch(value) case final m?) found.add(m.group(1)!);
      } else if (_idKeys.contains(e.key) &&
          value is String &&
          _bareId.hasMatch(value)) {
        found.add(value);
      } else if (e.key == 'to' && v.containsKey('title')) {
        for (final p in value is List ? value : [value]) {
          if (p is String && _bareId.hasMatch(p)) found.add(p);
        }
      }
      walk(value);
    }
  }

  walk(spec);
  return found;
}

/// [spec] with each thing of [to] (old id to new id) pointed at its new
/// id, wherever [thingRefs] finds it.
Object? renameThings(Object? spec, Map<String, String> to) {
  String ref(String value) {
    final m = _thingKey.firstMatch(value);
    final next = m == null ? null : to[m.group(1)];
    return next == null ? value : '$next.${m!.group(2)}';
  }

  Object? walk(Object? v) {
    if (v is List) return [for (final item in v) walk(item)];
    if (v is! Map) return v;
    return {
      for (final e in v.entries)
        '${e.key}': switch (e.value) {
          final String s when _refKeys.contains(e.key) => ref(s),
          final String s when _idKeys.contains(e.key) => to[s] ?? s,
          final String s when e.key == 'to' && v.containsKey('title') =>
            to[s] ?? s,
          final List l when e.key == 'to' && v.containsKey('title') => [
            for (final p in l) p is String ? to[p] ?? p : p,
          ],
          final other => walk(other),
        },
    };
  }

  return walk(spec);
}

/// A rule turned into a template: placeholders for the things and times
/// it names, each defaulting to what the rule had. [kindOf] says what
/// kind of placeholder a `thing.key` at a key is, or null to keep it.
/// `compared` is whether it is checked against or changes to true or
/// false. [thingNamed] names a thing for its label.
({List<TemplatePlaceholder> placeholders, Map<String, Object?> spec})
templateFromRule(
  Map<String, Object?> spec, {
  required String? Function(String thingId) thingNamed,
  required String? Function(String ref, String at, bool compared) kindOf,
}) {
  final placeholders = <TemplatePlaceholder>[];
  final keyOfValue = <String, String>{};
  final used = <String>{};

  String freeKey(String base) {
    var key = base;
    for (var n = 2; used.contains(key); n++) {
      key = '${base}_$n';
    }
    used.add(key);
    return key;
  }

  /// The placeholder for [value] of [kind]: the same one each time the
  /// same value of the same kind comes again.
  String placeholder(String kind, Object value, String base, String label) {
    final seen = '$kind|${jsonEncode(value)}';
    if (keyOfValue[seen] case final key?) return key;
    final key = freeKey(base);
    keyOfValue[seen] = key;
    placeholders.add(TemplatePlaceholder(key, label, kind, fallback: value));
    return key;
  }

  bool isBoolCompare(Map map) =>
      map['value'] is bool ||
      (map['change'] is Map && (map['change'] as Map)['to'] is bool) ||
      (map['params'] is Map && (map['params'] as Map)['value'] is bool);

  String labelOf(String ref) {
    final m = _thingKey.firstMatch(ref)!;
    final name = thingNamed(m.group(1)!) ?? m.group(1)!;
    return name;
  }

  Object? refValue(String ref, String at, bool compared) {
    final m = _thingKey.firstMatch(ref);
    if (m == null) return ref;
    final kind = kindOf(ref, at, compared);
    switch (kind) {
      case 'person' || 'tag':
        final thing = m.group(1)!;
        final key = placeholder(kind!, thing, kind, labelOf(ref));
        return '<$key>.${m.group(2)}';
      case 'sensor' || 'toggle':
        final key = placeholder(
          kind!,
          ref,
          kind == 'sensor' ? 'sensor' : 'switch',
          kind == 'sensor'
              ? '${labelOf(ref)}, ${m.group(2)!.replaceAll('_', ' ')}'
              : labelOf(ref),
        );
        return '<$key>';
    }
    return ref;
  }

  Object? walk(Object? v, {String? under}) {
    if (v is List) {
      if (under == 'between' && v.length == 2 && v.every((t) => t is String)) {
        return [
          '<${placeholder('time', v[0] as Object, 'from', 'From')}>',
          '<${placeholder('time', v[1] as Object, 'until', 'Until')}>',
        ];
      }
      return [for (final item in v) walk(item)];
    }
    if (v is! Map) return v;
    final compared = isBoolCompare(v);
    return {
      for (final e in v.entries)
        '${e.key}': switch (e.value) {
          final String s when _refKeys.contains(e.key) => refValue(
            s,
            '${e.key}',
            compared,
          ),
          final String s when e.key == 'time' && v.length <= 2 =>
            '<${placeholder('time', s, 'time', 'At')}>',
          final int ms when e.key == 'wait' && ms >= 1000 =>
            '<${placeholder('duration', ms, 'wait', 'Wait')}>',
          final int ms when e.key == 'for' && v.containsKey('on') =>
            '<${placeholder('duration', ms, 'hold', 'For')}>',
          final other => walk(other, under: '${e.key}'),
        },
    };
  }

  final made = Map<String, Object?>.from(walk(spec) as Map);
  return (placeholders: placeholders, spec: made);
}

/// A template from a file, checked: its name, placeholders of the kinds
/// [userTemplateKinds] lists, and a spec that is a rule once filled, every
/// `<key>` in it a placeholder.
RuleTemplate parseUserTemplate(Object? json) {
  final issues = IssueCollector();
  if (json is! Map) {
    throw ApiError(
      'invalid',
      'This template file holds no template',
      issues: [const ValidationIssue('template', 'must be an object')],
    );
  }
  final map = Map<String, Object?>.from(json);
  final name = map['name'];
  if (name is! String || name.trim().isEmpty) {
    issues.add('template.name', 'is required');
  }
  final placeholders = <TemplatePlaceholder>[];
  final rawPlaceholders = map['placeholders'];
  if (rawPlaceholders is! List) {
    issues.add('template.placeholders', 'must be a list');
  } else {
    for (var i = 0; i < rawPlaceholders.length; i++) {
      final p = rawPlaceholders[i];
      final at = 'template.placeholders[$i]';
      if (p is! Map) {
        issues.add(at, 'must be an object');
        continue;
      }
      final key = p['key'];
      final kind = p['kind'];
      if (key is! String || !_bareId.hasMatch(key)) {
        issues.add('$at.key', 'must be lower snake case');
        continue;
      }
      if (kind is! String || !userTemplateKinds.contains(kind)) {
        issues.add(
          '$at.kind',
          'must be one of ${userTemplateKinds.join(', ')}',
        );
        continue;
      }
      placeholders.add(
        TemplatePlaceholder(
          key,
          p['label'] is String ? p['label'] as String : key,
          kind,
          fallback: p['default'],
          optional: p['optional'] == true,
        ),
      );
    }
  }
  final spec = map['spec'];
  if (spec is! Map) {
    issues.add('template.spec', 'must be an object');
  }
  if (issues.hasIssues) _issues(issues);
  final keys = {for (final p in placeholders) p.key};
  final named = {
    for (final m in _token.allMatches(jsonEncode(spec))) m.group(1)!,
  };
  for (final unknown in named.difference(keys)) {
    issues.add('template.spec', 'names <$unknown>, which is no placeholder');
  }
  if (issues.hasIssues) _issues(issues);
  final template = RuleTemplate(
    id: 'imported',
    name: (name as String).trim(),
    description: map['description'] is String
        ? map['description'] as String
        : '',
    placeholders: placeholders,
    spec: Map<String, Object?>.from(spec as Map),
    category: userTemplateCategory,
    icon: map['icon'] is String ? map['icon'] as String : 'star',
    color: map['color'] is String ? map['color'] as String : '#94A3B8',
  );
  // Filled with stand-ins of each kind, it must read as a rule.
  final standIns = {
    for (final p in placeholders)
      if (!p.optional || p.fallback != null)
        p.key: switch (p.kind) {
          'person' => 'someone',
          'tag' => 'a_tag',
          'sensor' => 'a_thing.state',
          'toggle' => 'a_thing.power',
          'toggles' => ['a_thing.power'],
          'time' => '12:00',
          'duration' => 60000,
          'number' => 1,
          _ => 'text',
        },
  };
  try {
    normalizeRule(fillTemplate(template, standIns));
  } on TemplateFillException catch (e) {
    throw ApiError(
      'invalid',
      'This template does not fill: ${e.message}',
      issues: [ValidationIssue('template.spec', e.message)],
    );
  } on ValidationException catch (e) {
    throw ApiError(
      'invalid',
      'This template is not a whole rule',
      issues: [
        for (final i in e.issues)
          ValidationIssue('template.spec.${i.path}', i.message),
      ],
    );
  }
  return template;
}

Never _issues(IssueCollector issues) => throw ApiError(
  'invalid',
  'This template file is not a whole template',
  issues: [
    for (final i in issues.issues)
      ValidationIssue(
        i.path.startsWith(r'$.') ? i.path.substring(2) : i.path,
        i.message,
      ),
  ],
);

/// The user's saved templates, in `templates.json` in the engine home.
class UserTemplates {
  UserTemplates(this._file);

  final File _file;
  final _templates = <String, RuleTemplate>{};
  final _imported = <String>{};

  List<RuleTemplate> get all => _templates.values.toList();

  RuleTemplate? byId(String id) => _templates[id];

  bool isImported(String id) => _imported.contains(id);

  /// [t] as `automation.templates` lists it: marked as the user's, and
  /// `imported` when it came from a file, so what is saved from it is
  /// saved untrusted.
  Map<String, Object?> jsonOf(RuleTemplate t) => {
    ...t.toJson(),
    'user': true,
    if (_imported.contains(t.id)) 'imported': true,
  };

  /// Reads the file. A damaged one reads as empty and is kept until the
  /// next save.
  Future<void> load() async {
    _templates.clear();
    _imported.clear();
    Object? json;
    try {
      json = jsonDecode(await _file.readAsString());
    } on FileSystemException {
      return;
    } on FormatException {
      return;
    }
    final list = json is Map ? json['templates'] : null;
    if (list is! List) return;
    for (final item in list) {
      if (item is! Map || item['id'] is! String) continue;
      try {
        final parsed = parseUserTemplate(item);
        final id = item['id'] as String;
        _templates[id] = RuleTemplate(
          id: id,
          name: parsed.name,
          description: parsed.description,
          placeholders: parsed.placeholders,
          spec: parsed.spec,
          category: userTemplateCategory,
          icon: parsed.icon,
          color: parsed.color,
        );
        if (item['imported'] == true) _imported.add(id);
      } on ApiError {
        // One damaged template does not hide the others.
      }
    }
  }

  /// An id for a template called [name] that neither a built-in template
  /// nor a saved one has.
  Future<String> freeId(String name) async {
    final base = 'my_${ruleIdFor(name)}';
    var id = base;
    for (
      var n = 2;
      _templates.containsKey(id) || templateById(id) != null;
      n++
    ) {
      id = '${base}_$n';
    }
    return id;
  }

  Future<void> put(RuleTemplate t, {required bool imported}) async {
    _templates[t.id] = t;
    imported ? _imported.add(t.id) : _imported.remove(t.id);
    await _save();
  }

  Future<bool> remove(String id) async {
    if (_templates.remove(id) == null) return false;
    _imported.remove(id);
    await _save();
    return true;
  }

  Future<void> _save() async {
    await _file.parent.create(recursive: true);
    final temp = File('${_file.path}.tmp');
    await temp.writeAsString(
      jsonEncode({
        'templates': [
          for (final t in _templates.values)
            {...t.toJson(), if (_imported.contains(t.id)) 'imported': true},
        ],
      }),
      flush: true,
    );
    await temp.rename(_file.path);
  }
}
