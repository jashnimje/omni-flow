import 'dart:convert';

import '../manifest/capability.dart';
import '../manifest/driver_manifest.dart';

/// Starting points for a rule. Each spec is a rule with placeholders,
/// `"<key>"`, that the app (or [fillTemplate]) replaces with the user's
/// picks. A placeholder that is a whole string takes the value with its
/// type, and a step naming a list placeholder becomes one step per item.
///
/// Placeholder kinds: `person` (a person id), `tag` (a tag id), `sensor`
/// (`thing.key` of a reading), `toggle` (`thing.action` of an on/off
/// capability), `toggles` (a list of those), `time` (`HH:MM`),
/// `duration` (milliseconds) and `sun` (a sun window, `{after, before}`). The board part templates also take `event`
/// (`thing.key` of an event), `level` and `color_temp` (`thing.action` of a
/// brightness or white warmth capability), `number`, `text`, and `flag`, a
/// global variable the rule keeps for itself, which [fillTemplate] names
/// when no value is given.
///
/// An optional placeholder may be left out. Every step or condition that
/// names one that was left out is dropped, and a list of them left empty by
/// that (an `onlyIf` with only a time window) goes too.
class RuleTemplate {
  const RuleTemplate({
    required this.id,
    required this.name,
    required this.description,
    required this.placeholders,
    required this.spec,
    required this.category,
    required this.icon,
    required this.color,
  });

  final String id;
  final String name;
  final String description;
  final List<TemplatePlaceholder> placeholders;
  final Map<String, Object?> spec;

  /// The gallery group it shows in, one of [templateCategories].
  final String category;

  /// Its icon and colour, from the automation icons and colours.
  final String icon;
  final String color;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'description': description,
    'category': category,
    'icon': icon,
    'color': color,
    'placeholders': [for (final p in placeholders) p.toJson()],
    'spec': spec,
  };
}

class TemplatePlaceholder {
  const TemplatePlaceholder(
    this.key,
    this.label,
    this.kind, {
    this.fallback,
    this.optional = false,
  });

  final String key;
  final String label;
  final String kind;

  /// The value used when none is given.
  final Object? fallback;

  /// Whether it may be left out, which drops what names it.
  final bool optional;

  bool get isList => kind == 'toggles';

  Map<String, Object?> toJson() => {
    'key': key,
    'label': label,
    'kind': kind,
    'default': ?fallback,
    if (optional) 'optional': true,
  };
}

const _person = TemplatePlaceholder('person', 'Who', 'person');

const ruleTemplates = <RuleTemplate>[
  RuleTemplate(
    id: 'arrive_home',
    name: 'Arrive home',
    category: 'Arrive and leave',
    icon: 'home',
    color: '#34D399',
    description: 'When you get home, turn things on.',
    placeholders: [
      _person,
      TemplatePlaceholder('things', 'Turn on', 'toggles'),
    ],
    spec: {
      'name': 'Arrive home',
      'when': [
        {
          'on': '<person>.home',
          'change': {'to': true},
        },
      ],
      'then': [
        {
          'do': '<things>',
          'params': {'value': true},
        },
      ],
    },
  ),
  RuleTemplate(
    id: 'leave_home_all_off',
    name: 'Leave home, all off',
    category: 'Arrive and leave',
    icon: 'lock',
    color: '#94A3B8',
    description: 'When you leave, turn everything you pick off.',
    placeholders: [
      _person,
      TemplatePlaceholder('things', 'Turn off', 'toggles'),
    ],
    spec: {
      'name': 'Leave home, all off',
      'when': [
        {
          'on': '<person>.home',
          'change': {'to': false},
        },
      ],
      'then': [
        {
          'do': '<things>',
          'params': {'value': false},
        },
      ],
    },
  ),
  RuleTemplate(
    id: 'motion_light',
    name: 'Motion light',
    category: 'Away and safety',
    icon: 'lightbulb',
    color: '#FACC15',
    description:
        'When motion is seen, turn a light on, and off again after a while. '
        'New motion starts the wait again.',
    placeholders: [
      TemplatePlaceholder('motion', 'Motion sensor', 'sensor'),
      TemplatePlaceholder('light', 'Light', 'toggle'),
      TemplatePlaceholder('delay', 'Off after', 'duration', fallback: 120000),
    ],
    spec: {
      'name': 'Motion light',
      'when': [
        {
          'on': '<motion>',
          'change': {'to': true},
        },
      ],
      'then': [
        {
          'do': '<light>',
          'params': {'value': true},
        },
        {'wait': '<delay>'},
        {
          'do': '<light>',
          'params': {'value': false},
        },
      ],
      'mode': 'restart',
    },
  ),
  RuleTemplate(
    id: 'tag_toggle',
    name: 'Tag toggle',
    category: 'Buttons and tags',
    icon: 'bolt',
    color: '#00F5D4',
    description: 'Scan an NFC tag to switch something on or off.',
    placeholders: [
      TemplatePlaceholder('tag', 'Tag', 'tag'),
      TemplatePlaceholder('target', 'Switch', 'toggle'),
    ],
    spec: {
      'name': 'Tag toggle',
      'when': [
        {'on': '<tag>.scanned', 'event': true},
      ],
      'then': [
        {'toggle': '<target>'},
      ],
    },
  ),
  RuleTemplate(
    id: 'bedtime',
    name: 'Bedtime',
    category: 'Morning and night',
    icon: 'moon',
    color: '#A78BFA',
    description: 'At bedtime, turn things off and say good night.',
    placeholders: [
      TemplatePlaceholder('time', 'At', 'time', fallback: '23:00'),
      TemplatePlaceholder('things', 'Turn off', 'toggles'),
    ],
    spec: {
      'name': 'Bedtime',
      'when': [
        {'time': '<time>'},
      ],
      'then': [
        {
          'do': '<things>',
          'params': {'value': false},
        },
        {
          'notify': {'title': 'Good night'},
        },
      ],
    },
  ),
  RuleTemplate(
    id: 'ask_before_tv',
    name: 'Ask before the TV turns on',
    category: 'Watch and listen',
    icon: 'tv',
    color: '#4D9DFF',
    description:
        'When you get home, ask first, and turn the TV on only if you say '
        'Run.',
    placeholders: [_person, TemplatePlaceholder('tv', 'TV', 'toggle')],
    spec: {
      'name': 'Ask before the TV turns on',
      'askFirst': true,
      'icon': 'tv',
      'color': '#4D9DFF',
      'when': [
        {
          'on': '<person>.home',
          'change': {'to': true},
        },
      ],
      'then': [
        {
          'do': '<tv>',
          'params': {'value': true},
        },
      ],
    },
  ),
  RuleTemplate(
    id: 'bluetooth_connected',
    name: 'Notify when Bluetooth connects',
    category: 'Arrive and leave',
    icon: 'car',
    color: '#FB923C',
    description:
        'When the phone connects to a Bluetooth device, such as the car, '
        'show its name.',
    placeholders: [],
    spec: {
      'name': 'Notify when Bluetooth connects',
      'icon': 'car',
      'color': '#FB923C',
      'when': [
        {'on': 'phone.bluetooth_connected', 'event': true},
      ],
      'then': [
        {
          'notify': {'title': 'Connected to {{msg.payload.name}}'},
        },
      ],
    },
  ),
  RuleTemplate(
    id: 'web_value_notify',
    name: 'Read a web value into a notification',
    category: 'Web and data',
    icon: 'bell',
    color: '#F472B6',
    description:
        'At a time each day, read a value from a web address and show it. '
        'Change the address and the value to read in the rule.',
    placeholders: [
      TemplatePlaceholder('time', 'At', 'time', fallback: '08:00'),
    ],
    spec: {
      'name': 'Read a web value into a notification',
      'icon': 'bell',
      'color': '#F472B6',
      'when': [
        {'time': '<time>'},
      ],
      'then': [
        {
          'try': [
            {
              'http': {'url': 'https://example.com/status.json'},
            },
            {
              'get': {'from': '{{%reply.body}}', 'path': 'value'},
            },
            {
              'notify': {'title': 'Today: {{%value}}'},
            },
          ],
          'otherwise': [
            {
              'notify': {'title': 'The web value could not be read'},
            },
          ],
        },
      ],
    },
  ),
  // The security mode arms itself once the house is empty. Offered on the
  // security page, so it is added only when the user picks it.
  RuleTemplate(
    id: 'security_arm_when_away',
    name: 'Arm security when everyone leaves',
    category: 'Away and safety',
    icon: 'lock',
    color: '#94A3B8',
    description:
        'When the last person leaves, arm security, away. It waits the exit '
        'delay first.',
    placeholders: [],
    spec: {
      'name': 'Arm security when everyone leaves',
      'icon': 'lock',
      'color': '#94A3B8',
      'when': [
        {'people': 'last_leaves'},
      ],
      'onlyIf': [
        {'state': 'security.state', 'op': '==', 'value': 'disarmed'},
      ],
      'then': [
        {'do': 'security.arm_away'},
      ],
    },
  ),
];

/// What a light turned on by a part sets as well, when its placeholders are
/// given: the brightness and the white warmth.
const _lightSettings = [
  {
    'do': '<level>',
    'params': {'value': '<brightness>'},
  },
  {
    'do': '<warmth_control>',
    'params': {'value': '<warmth>'},
  },
];

const _lightPlaceholders = [
  TemplatePlaceholder('light', 'Light', 'toggle'),
  TemplatePlaceholder('from', 'From', 'time', optional: true),
  TemplatePlaceholder('to', 'Until', 'time', optional: true),
  // The dark hours by the sun, which move with the seasons, instead of
  // fixed times: {after: sunset, before: sunrise}.
  TemplatePlaceholder('sun', 'While', 'sun', optional: true),
  TemplatePlaceholder('level', 'Brightness of', 'level', optional: true),
  TemplatePlaceholder('brightness', 'Brightness', 'number', optional: true),
  TemplatePlaceholder(
    'warmth_control',
    'White warmth of',
    'color_temp',
    optional: true,
  ),
  TemplatePlaceholder('warmth', 'White warmth', 'number', optional: true),
];

/// The automations offered once a part is wired to a board: a motion
/// sensor's light, a button's toggle and a door contact's alert. They are
/// not in the gallery, since each starts from the part just added.
const partTemplates = <RuleTemplate>[
  // The light stays on for as long as the sensor reads motion, and goes off
  // once it has read none for the whole delay: the held trigger starts its
  // wait again at every new motion. The flag remembers that this rule
  // turned the light on, so a light someone switched on by hand, or one
  // outside the time window, is never turned off by it.
  RuleTemplate(
    id: 'motion_light_while',
    name: 'Light on while there is movement',
    category: 'Away and safety',
    icon: 'lightbulb',
    color: '#FACC15',
    description:
        'When motion is seen, turn a light on. It stays on while there is '
        'movement, and goes off once there has been none for a while.',
    placeholders: [
      TemplatePlaceholder('motion', 'Motion sensor', 'sensor'),
      ..._lightPlaceholders,
      TemplatePlaceholder('delay', 'Off after', 'duration', fallback: 120000),
      TemplatePlaceholder('lit', 'Turned the light on', 'flag'),
    ],
    spec: {
      'name': 'Light on while there is movement',
      'icon': 'lightbulb',
      'color': '#FACC15',
      'when': [
        {
          'on': '<motion>',
          'change': {'to': true},
        },
        {
          'on': '<motion>',
          'change': {'to': false},
          'for': '<delay>',
        },
      ],
      'then': [
        {
          'if': [
            {'state': '<motion>', 'value': true},
            {
              'between': ['<from>', '<to>'],
            },
            {'sun': '<sun>'},
          ],
          'then': [
            {
              'do': '<light>',
              'params': {'value': true},
            },
            ..._lightSettings,
            {
              'set': {'var': '<lit>', 'value': true},
            },
          ],
          'else': [
            {
              'if': [
                {'state': '<motion>', 'value': false},
                {'var': '<lit>', 'value': true},
              ],
              'then': [
                {
                  'do': '<light>',
                  'params': {'value': false},
                },
                {
                  'set': {'var': '<lit>', 'value': false},
                },
              ],
            },
          ],
        },
      ],
      'mode': 'queued',
    },
  ),
  RuleTemplate(
    id: 'motion_light_for',
    name: 'Light on for a while after movement',
    category: 'Away and safety',
    icon: 'lightbulb',
    color: '#FACC15',
    description:
        'When motion is seen, turn a light on for a set time, then off. '
        'Movement while it is on does not make it longer.',
    placeholders: [
      TemplatePlaceholder('motion', 'Motion sensor', 'sensor'),
      ..._lightPlaceholders,
      TemplatePlaceholder('delay', 'On for', 'duration', fallback: 120000),
    ],
    spec: {
      'name': 'Light on for a while after movement',
      'icon': 'lightbulb',
      'color': '#FACC15',
      'when': [
        {
          'on': '<motion>',
          'change': {'to': true},
        },
      ],
      'onlyIf': [
        {
          'between': ['<from>', '<to>'],
        },
        {'sun': '<sun>'},
      ],
      'then': [
        {
          'do': '<light>',
          'params': {'value': true},
        },
        ..._lightSettings,
        {'wait': '<delay>'},
        {
          'do': '<light>',
          'params': {'value': false},
        },
      ],
      'mode': 'single',
    },
  ),
  RuleTemplate(
    id: 'button_toggle',
    name: 'Press to toggle a light',
    category: 'Buttons and tags',
    icon: 'bolt',
    color: '#00F5D4',
    description: 'Each press of the button turns the light on or off.',
    placeholders: [
      TemplatePlaceholder('button', 'Button', 'event'),
      TemplatePlaceholder('light', 'Light', 'toggle'),
    ],
    spec: {
      'name': 'Press to toggle a light',
      'icon': 'bolt',
      'color': '#00F5D4',
      'when': [
        {'on': '<button>', 'event': true},
      ],
      'then': [
        {'toggle': '<light>'},
      ],
    },
  ),
  RuleTemplate(
    id: 'contact_opened',
    name: 'Tell me when it opens',
    category: 'Away and safety',
    icon: 'bell',
    color: '#FB923C',
    description: 'When the door or window opens, show a notification.',
    placeholders: [
      TemplatePlaceholder('contact', 'Door or window', 'sensor'),
      TemplatePlaceholder('title', 'Says', 'text', fallback: 'It opened'),
    ],
    spec: {
      'name': 'Tell me when it opens',
      'icon': 'bell',
      'color': '#FB923C',
      'when': [
        {
          'on': '<contact>',
          'change': {'to': false},
        },
      ],
      'then': [
        {
          'notify': {'title': '<title>'},
        },
      ],
    },
  ),
];

/// The template [id], from the gallery or the part templates, or null.
RuleTemplate? templateById(String id) =>
    [...ruleTemplates, ...partTemplates].where((t) => t.id == id).firstOrNull;

/// The groups the template gallery shows, in order.
const templateCategories = [
  'Arrive and leave',
  'Morning and night',
  'Watch and listen',
  'Away and safety',
  'Buttons and tags',
  'Web and data',
];

class TemplateFillException implements Exception {
  TemplateFillException(this.message);

  final String message;
}

final _placeholder = RegExp(r'<([a-z][a-z0-9_]*)>');

/// The actions that turn a thing on and off when it has no on/off switch,
/// such as a TV's wake and sleep.
typedef PowerActions = ({String on, String off});

/// [template]'s spec with [values] in place of its placeholders.
///
/// [powerActionsOf] names, for a `thing.action` picked as a switch, the
/// actions that turn that thing on and off instead. A step that sets such a
/// target to true or false becomes a plain step on its on or off action.
Map<String, Object?> fillTemplate(
  RuleTemplate template,
  Map<String, Object?> values, {
  PowerActions? Function(String target)? powerActionsOf,
}) {
  final filled = <String, Object?>{};
  final left = <String>{};
  for (final p in template.placeholders) {
    final value = values[p.key] ?? p.fallback;
    if (value == null && p.kind == 'flag') {
      filled[p.key] = _flagName(template, values);
      continue;
    }
    if (value == null && p.optional) {
      left.add(p.key);
      continue;
    }
    if (value == null) throw TemplateFillException('needs ${p.key}');
    if (p.isList && (value is! List || value.isEmpty)) {
      throw TemplateFillException('${p.key} must be a list of one or more');
    }
    filled[p.key] = value;
  }
  for (final key in values.keys) {
    if (!filled.containsKey(key) && !left.contains(key)) {
      throw TemplateFillException('${template.id} has no placeholder $key');
    }
  }

  bool namesLeft(String s) =>
      _placeholder.allMatches(s).any((m) => left.contains(m.group(1)));

  Object? fill(Object? v) {
    switch (v) {
      case String s:
        return namesLeft(s) ? _left : _fillString(s, filled);
      case Map m:
        final out = <String, Object?>{};
        for (final e in m.entries) {
          final f = fill(e.value);
          if (identical(f, _left)) return _left;
          if (identical(f, _emptied)) continue;
          out['${e.key}'] = f;
        }
        return out;
      case List l:
        final out = <Object?>[];
        var dropped = false;
        for (final item in l) {
          if (_listKeyIn(item, template.placeholders) case final key?) {
            for (final each in filled[key] as List) {
              out.add(fill(_replaceWhole(item, '<$key>', each)));
            }
            continue;
          }
          final f = fill(item);
          // A value list (a time window's two times) is whole or not at all.
          if (identical(f, _left) && item is! Map) return _left;
          if (identical(f, _left)) {
            dropped = true;
          } else {
            out.add(f);
          }
        }
        return dropped && out.isEmpty ? _emptied : out;
    }
    return v;
  }

  Object? power(Object? v) => switch (v) {
    Map m
        when m['do'] is String &&
            m['params'] is Map &&
            (m['params'] as Map)['value'] is bool =>
      switch (powerActionsOf?.call(m['do'] as String)) {
        final actions? => {
          for (final e in m.entries)
            if (e.key != 'params') '${e.key}': e.value,
          'do': _onThing(
            m['do'] as String,
            (m['params'] as Map)['value'] == true ? actions.on : actions.off,
          ),
        },
        null => {for (final e in m.entries) '${e.key}': power(e.value)},
      },
    Map m => {for (final e in m.entries) '${e.key}': power(e.value)},
    List l => [for (final item in l) power(item)],
    _ => v,
  };

  return Map<String, Object?>.from(power(fill(template.spec)) as Map);
}

/// The wake and sleep actions of [manifest], when its capability [id] is
/// one of them or its `power` action: what turns a TV on and off.
PowerActions? powerActionsOf(DriverManifest? manifest, String id) {
  bool isAction(String name) =>
      manifest?.capability(name)?.type == CapabilityType.action;
  if (!const {'power', 'wake', 'sleep'}.contains(id) ||
      !isAction(id) ||
      !isAction('wake') ||
      !isAction('sleep')) {
    return null;
  }
  return (on: 'wake', off: 'sleep');
}

/// What [fillTemplate] returns for a part that names a placeholder left
/// out, and for a list that dropping emptied.
const _left = _Dropped('left');
const _emptied = _Dropped('emptied');

class _Dropped {
  const _Dropped(this.why);

  final String why;
}

/// A global variable name for a `flag` placeholder: the template's id and
/// a hash of the values, so two rules from one template never share one.
String _flagName(RuleTemplate template, Map<String, Object?> values) {
  final keys = values.keys.toList()..sort();
  final text = jsonEncode([
    for (final k in keys) [k, values[k]],
  ]);
  var hash = 0x811c9dc5;
  for (final b in utf8.encode(text)) {
    hash = ((hash ^ b) * 0x01000193) & 0xffffffff;
  }
  return '\$${template.id}_${hash.toRadixString(16).padLeft(8, '0')}';
}

String _onThing(String target, String action) =>
    '${target.substring(0, target.lastIndexOf('.'))}.$action';

Object? _fillString(String s, Map<String, Object?> values) {
  final whole = _placeholder.matchAsPrefix(s);
  if (whole != null && whole.end == s.length) return values[whole.group(1)];
  return s.replaceAllMapped(
    _placeholder,
    (m) => '${values[m.group(1)] ?? m.group(0)}',
  );
}

/// The list placeholder a step names as a whole value, if any.
String? _listKeyIn(Object? item, List<TemplatePlaceholder> placeholders) {
  if (item is! Map) return null;
  for (final p in placeholders) {
    if (p.isList && item.values.contains('<${p.key}>')) return p.key;
  }
  return null;
}

Object? _replaceWhole(Object? item, String token, Object? value) => item is Map
    ? {for (final e in item.entries) e.key: e.value == token ? value : e.value}
    : item;
