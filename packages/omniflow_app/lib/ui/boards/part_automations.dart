import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:omniflow_engine/omniflow_engine.dart'
    show clockWords, ruleIdFor;

import '../../api/engine_calls.dart';
import '../../api/home_location_calls.dart';
import '../../rules/things.dart';
import '../../state/clock.dart';
import '../../state/providers.dart';
import '../automations/automations_state.dart' show ruleThingsProvider;
import '../automations/form_parts.dart' show ChoiceRow;
import '../design/design.dart';
import 'board_pins.dart';
import 'pin_parts.dart';

/// The ready-made automations offered once a part is wired, each built on
/// one of the engine's part templates.
enum PartOffer {
  motionLight(
    "Turn a light on when there's movement",
    'Off again once there is none',
    OmniIcons.light,
    'Light on with movement',
  ),
  buttonToggle(
    'Press to toggle a light',
    'Each press turns it on or off',
    OmniIcons.light,
    'Toggle a light',
  ),
  contactOpened(
    'Tell me when it opens',
    'A notification on this phone',
    OmniIcons.notifications,
    'When it opens',
  );

  const PartOffer(this.title, this.subtitle, this.icon, this.pageTitle);

  final String title;
  final String subtitle;
  final IconData icon;

  /// The form's title, short enough for the bar.
  final String pageTitle;

  static List<PartOffer> forPart(PinPart? part) => switch (part) {
    PinPart.motion => const [motionLight],
    PinPart.button => const [buttonToggle],
    PinPart.contact => const [contactOpened],
    _ => const [],
  };
}

/// How long a motion light stays on.
enum KeepOn {
  /// On while the sensor reads motion, then off after the minutes with none.
  whileMoving,

  /// On for the minutes, whatever the sensor does.
  forMinutes,
}

/// When a motion light may turn on.
enum LightWindow { sun, night, always }

/// A light the automation can switch, with what else it can set.
class _Light {
  _Light(this.thing, this.toggle);

  final Thing thing;
  final Json toggle;

  Json? get level => _first('level', 'brightness');
  Json? get warmth => _first('color_temp', 'color_temp');

  Json? _first(String type, String preferred) {
    final caps = [
      for (final c in thing.capabilities)
        if (c['type'] == type) c,
    ];
    return caps.where((c) => c['id'] == preferred).firstOrNull ??
        caps.firstOrNull;
  }

  String ref(Json capability) => '${thing.id}.${capability['id']}';

  /// The min and max of [capability]'s value, when it says.
  (num, num)? range(Json capability) {
    final value = (capability['params'] as Map?)?['value'];
    if (value case {'min': final num min, 'max': final num max}) {
      return (min, max);
    }
    return null;
  }
}

/// Every device with an on and off switch, the ones that dim first.
List<_Light> _lightsOf(List<Thing> things) {
  final lights = [
    for (final t in things)
      if (t.group == 'Devices')
        for (final toggle in [
          t.toggles.where((c) => c['id'] == 'power').firstOrNull ??
              t.toggles.firstOrNull,
        ])
          if (toggle != null) _Light(t, toggle),
  ];
  lights.sort((a, b) {
    final dims = (b.level != null ? 1 : 0) - (a.level != null ? 1 : 0);
    return dims != 0 ? dims : a.thing.name.compareTo(b.thing.name);
  });
  return lights;
}

/// Opens the form for [offer] on [pin] of board [boardId]. True when an
/// automation was saved.
Future<bool?> openPartOffer(
  BuildContext context, {
  required String boardId,
  required NamedPin pin,
  required PartOffer offer,
}) => Navigator.of(context).push<bool>(
  MaterialPageRoute(
    builder: (_) =>
        PartAutomationPage(boardId: boardId, pin: pin, offer: offer),
  ),
);

/// The form of one ready-made automation: the light it switches, and for a
/// motion light when, how bright and warm, and how long it stays on. Save
/// fills the engine's template and saves the rule.
class PartAutomationPage extends ConsumerStatefulWidget {
  const PartAutomationPage({
    super.key,
    required this.boardId,
    required this.pin,
    required this.offer,
  });

  final String boardId;
  final NamedPin pin;
  final PartOffer offer;

  @override
  ConsumerState<PartAutomationPage> createState() => _PartAutomationState();
}

class _PartAutomationState extends ConsumerState<PartAutomationPage> {
  String? _lightId;
  LightWindow? _window;
  HomeLocationView? _home;
  var _keep = KeepOn.whileMoving;
  var _minutes = 2.0;
  var _brightness = 60.0;
  double? _warmth;
  late final _title = TextEditingController(text: '${widget.pin.label} opened');
  var _saving = false;
  String? _error;

  bool get _motion => widget.offer == PartOffer.motionLight;

  @override
  void initState() {
    super.initState();
    if (_motion) unawaited(_readHome());
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _readHome() async {
    final home = await HomeLocationApi(ref.read(engineClientProvider)).read();
    if (!mounted) return;
    setState(() {
      _home = home;
      _window ??= _sunKnown ? LightWindow.sun : LightWindow.night;
    });
  }

  bool get _sunKnown => _home?.sunset != null && _home?.sunrise != null;

  static String _hhmm(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  /// The window as two `HH:MM` times: today's sunset and sunrise for the
  /// sun window, shown as an example, or null for any time.
  (String, String)? get _between => switch (_window ?? LightWindow.night) {
    LightWindow.sun when _sunKnown => (
      _hhmm(_home!.sunset!),
      _hhmm(_home!.sunrise!),
    ),
    LightWindow.always => null,
    _ => ('23:00', '06:00'),
  };

  /// Whether the window follows the sun: saved as the sun condition, so it
  /// moves with the seasons, not as today's two times.
  bool get _bySun => _window == LightWindow.sun && _sunKnown;

  _Light? _light(List<_Light> lights) =>
      lights.where((l) => l.thing.id == _lightId).firstOrNull ??
      lights.firstOrNull;

  String get _source => '${widget.boardId}.${widget.pin.name}';

  (String, Json) _template(_Light? light) => switch (widget.offer) {
    PartOffer.motionLight => (
      _keep == KeepOn.whileMoving ? 'motion_light_while' : 'motion_light_for',
      {
        'motion': _source,
        'light': light!.ref(light.toggle),
        'delay': (_minutes.round() * 60000),
        if (_bySun)
          'sun': {'after': 'sunset', 'before': 'sunrise'}
        else if (_between case (final from, final to)) ...{
          'from': from,
          'to': to,
        },
        if (light.level case final level?) ...{
          'level': light.ref(level),
          'brightness': _brightness.round(),
        },
        if (light.warmth case final warmth?) ...{
          'warmth_control': light.ref(warmth),
          'warmth': (_warmth ?? _defaultWarmth(light, warmth)).round(),
        },
      },
    ),
    PartOffer.buttonToggle => (
      'button_toggle',
      {'button': '$_source.pressed', 'light': light!.ref(light.toggle)},
    ),
    PartOffer.contactOpened => (
      'contact_opened',
      {'contact': _source, 'title': _title.text.trim()},
    ),
  };

  String _name(_Light? light) => switch (widget.offer) {
    PartOffer.motionLight => '${light!.thing.name} on with motion',
    PartOffer.buttonToggle =>
      '${widget.pin.label} toggles ${light!.thing.name}',
    PartOffer.contactOpened => 'When ${widget.pin.label} opens',
  };

  /// [name], or "[name] 2" and on when an automation already has its id,
  /// so a second motion light never replaces the first.
  static Future<String> _freeName(EngineApi api, String name) async {
    final taken = {
      for (final a in (await api.automations()).value ?? const []) a.id,
    };
    var free = name;
    for (var n = 2; taken.contains(ruleIdFor(free)); n++) {
      free = '$name $n';
    }
    return free;
  }

  /// A warm white, inside what the light can do.
  static double _defaultWarmth(_Light light, Json warmth) {
    final (min, max) = light.range(warmth) ?? (2200, 6500);
    return 2700.clamp(min, max).toDouble();
  }

  Future<void> _save(_Light? light) async {
    final api = EngineApi(ref.read(engineClientProvider));
    setState(() {
      _saving = true;
      _error = null;
    });
    final (id, values) = _template(light);
    final filled = await api.fillTemplate(id, values);
    Reply<Json>? saved;
    if (filled.value case final spec?) {
      saved = await api.saveRule({
        ...spec,
        'name': await _freeName(api, _name(light)),
      }, trusted: true);
    }
    if (!mounted) return;
    final failure = filled.failure ?? saved?.failure;
    setState(() {
      _saving = false;
      _error = failure == null
          ? null
          : 'The automation was not saved. ${failure.message}';
    });
    if (failure == null && saved != null) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final lights = _lightsOf(ref.watch(ruleThingsProvider));
    final light = _light(lights);
    final needsLight = widget.offer != PartOffer.contactOpened;
    final ready =
        !_saving &&
        (!needsLight || light != null) &&
        (widget.offer != PartOffer.contactOpened ||
            _title.text.trim().isNotEmpty);
    return FormPage(
      title: widget.offer.pageTitle,
      commitLabel: _saving ? 'Saving' : 'Save',
      commitKey: const ValueKey('offer-save'),
      onCommit: ready ? () => _save(light) : null,
      missing: _saving
          ? null
          : needsLight
          ? 'Add a light first, then come back.'
          : 'Say what the notification says.',
      banners: [
        if (_error case final e?)
          OmniBanner.error(e, key: const ValueKey('offer-error')),
      ],
      children: (context) => [
        if (needsLight) ...[
          const OmniSectionHeader('Light'),
          if (lights.isEmpty)
            const OmniBanner.warning(
              key: ValueKey('offer-no-light'),
              'Nothing you have added can be switched on and off yet.',
            ),
          for (final l in lights)
            ChoiceRow(
              key: ValueKey('offer-light-${l.thing.id}'),
              title: l.thing.name,
              icon: OmniIcons.light,
              selected: identical(l, light),
              onTap: () => setState(() {
                _lightId = l.thing.id;
                _warmth = null;
              }),
            ),
        ],
        if (_motion && light != null) ..._motionFields(light),
        if (widget.offer == PartOffer.contactOpened) ...[
          const OmniSectionHeader('The notification says'),
          TextField(
            key: const ValueKey('offer-title'),
            controller: _title,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Says'),
            onChanged: (_) => setState(() {}),
          ),
        ],
      ],
    );
  }

  List<Widget> _motionFields(_Light light) {
    final hour12 = ref.watch(hour12Provider);
    String clock(String hhmm) => clockWords(hhmm, hour12: hour12);
    final between = _between;
    final minutes = _minutes.round();
    final level = light.level;
    final warmth = light.warmth;
    final warmthRange = warmth == null
        ? null
        : light.range(warmth) ?? (2200, 6500);
    return [
      const OmniSectionHeader('When'),
      OmniSegmented<LightWindow>(
        key: const ValueKey('offer-window'),
        segments: [
          if (_sunKnown)
            const OmniSegment(
              LightWindow.sun,
              'Sunset to sunrise',
              key: ValueKey('offer-window-sun'),
            ),
          const OmniSegment(
            LightWindow.night,
            '11 PM to 6 AM',
            key: ValueKey('offer-window-night'),
          ),
          const OmniSegment(
            LightWindow.always,
            'Any time',
            key: ValueKey('offer-window-always'),
          ),
        ],
        selected: _window ?? LightWindow.night,
        onChanged: (w) => setState(() => _window = w),
      ),
      if (between case (final from, final to))
        Padding(
          padding: const EdgeInsets.only(top: OmniSpace.sm),
          child: Text(
            _window == LightWindow.sun
                ? 'From sunset to sunrise, today ${clock(from)} to '
                      '${clock(to)}. It moves with the seasons.'
                : 'From ${clock(from)} to ${clock(to)}.',
            key: const ValueKey('offer-window-words'),
            style: OmniText.captionOf(context),
          ),
        ),
      if (level != null) ...[
        const SizedBox(height: OmniSpace.lg),
        OmniLabelledSlider(
          key: const ValueKey('offer-brightness'),
          label: 'Brightness',
          value: _brightness,
          min: 10,
          max: 100,
          step: 10,
          format: (v) => '${v.round()}%',
          onChanged: (v) => setState(() => _brightness = v),
          onChangeEnd: (v) => setState(() => _brightness = v),
        ),
      ],
      if (warmth != null && warmthRange != null) ...[
        const SizedBox(height: OmniSpace.md),
        OmniLabelledSlider(
          key: const ValueKey('offer-warmth'),
          label: 'White warmth',
          value: _warmth ?? _defaultWarmth(light, warmth),
          min: warmthRange.$1.toDouble(),
          max: warmthRange.$2.toDouble(),
          step: 100,
          format: (v) => '${v.round()} K',
          fill: LightWhite.kelvin,
          labelOnFill: LightWhite.onWarm,
          onChanged: (v) => setState(() => _warmth = v),
          onChangeEnd: (v) => setState(() => _warmth = v),
        ),
      ],
      const OmniSectionHeader('Stays on'),
      ChoiceRow(
        key: const ValueKey('offer-keep-while'),
        title: "Stays on while there's movement",
        subtitle:
            'Then off after $minutes min with none. Each movement starts the '
            'wait again.',
        selected: _keep == KeepOn.whileMoving,
        onTap: () => setState(() => _keep = KeepOn.whileMoving),
      ),
      ChoiceRow(
        key: const ValueKey('offer-keep-for'),
        title: 'On for $minutes min',
        subtitle: 'Then off, even if there is still movement.',
        selected: _keep == KeepOn.forMinutes,
        onTap: () => setState(() => _keep = KeepOn.forMinutes),
      ),
      OmniLabelledSlider(
        key: const ValueKey('offer-minutes'),
        label: 'How long',
        value: _minutes,
        min: 1,
        max: 30,
        step: 1,
        format: (v) => '${v.round()} min',
        onChanged: (v) => setState(() => _minutes = v),
        onChangeEnd: (v) => setState(() => _minutes = v),
      ),
    ];
  }
}
