import 'package:flutter/material.dart';

import '../../api/engine_calls.dart' show Json;
import '../../api/light_calls.dart';
import '../../rules/rule_spec.dart';
import '../../rules/things.dart';
import '../automations/form_parts.dart' show LabelledField, showFormSheet;
import '../design/design.dart';
import 'light_parts.dart';

/// Whether a step the app keeps as it came is a fade step.
bool isFadeStep(Json json) => json['fade'] is Map;

/// What a fade changes besides the brightness.
enum _Shade { brightness, white, colour }

/// The rule step "fade these lights to a brightness, a white or a colour
/// over N minutes", new or changing [current]. The engine words it and
/// runs it; this only fills it in.
Future<RuleStep?> fadeStepForm(
  BuildContext context,
  List<Thing> things, {
  UnknownStep? current,
}) {
  final lights = [
    for (final t in things)
      if (canFade(t)) t,
  ];
  final was = (current?.json['fade'] as Map?) ?? const {};
  final picked = <String>{
    for (final id in was['lights'] as List? ?? const [])
      if (id is String) id,
    if (was['light'] case final String id) id,
  };
  var shade = was['color'] != null
      ? _Shade.colour
      : was['kelvin'] != null
      ? _Shade.white
      : _Shade.brightness;
  var brightness = ((was['brightness'] as num?) ?? 20).toDouble();
  var kelvin = ((was['kelvin'] as num?) ?? 2700).toDouble();
  var colour = was['color'] as String? ?? '#ff8800';
  final minutes = TextEditingController(text: '${was['minutes'] ?? 30}');

  int? minutesValue() {
    final m = int.tryParse(minutes.text.trim());
    return m != null && m >= 1 && m <= 1440 ? m : null;
  }

  return showFormSheet<RuleStep>(
    context,
    owns: [minutes],
    title: current == null ? 'Fade a light' : 'Change the fade',
    subtitle:
        'It changes a little at a time, and stops if someone changes '
        'the light',
    result: () {
      final m = minutesValue();
      if (picked.isEmpty || m == null) return null;
      return UnknownStep(
        LightCalls.fadeStep(
          lights: [
            for (final t in lights)
              if (picked.contains(t.id)) t.id,
          ],
          brightness: brightness.round(),
          kelvin: shade == _Shade.white ? kelvin.round() : null,
          color: shade == _Shade.colour ? colour : null,
          minutes: m,
        ),
      );
    },
    whyNot: () =>
        picked.isEmpty ? 'Pick a light' : 'Minutes are 1 to 1440 (24 hours)',
    build: (context, setState) => [
      if (lights.isEmpty)
        const OmniEmptyState(
          icon: OmniIcons.light,
          title: 'No light to fade',
          message:
              'A fade needs a light with a brightness, a white or a '
              'colour. Add one from Devices.',
          compact: true,
        )
      else
        LightChecklist(
          lights: lights,
          picked: picked,
          onChanged: (next) => setState(() {
            picked
              ..clear()
              ..addAll(next);
          }),
        ),
      const SizedBox(height: OmniSpace.md),
      OmniSegmented<_Shade>(
        segments: const [
          OmniSegment(
            _Shade.brightness,
            'Brightness',
            key: ValueKey('fade-kind-brightness'),
          ),
          OmniSegment(_Shade.white, 'White', key: ValueKey('fade-kind-white')),
          OmniSegment(
            _Shade.colour,
            'Colour',
            key: ValueKey('fade-kind-colour'),
          ),
        ],
        selected: shade,
        onChanged: (s) => setState(() => shade = s),
      ),
      OmniLabelledSlider(
        key: const ValueKey('fade-brightness'),
        label: 'Brightness at the end',
        value: brightness,
        step: 1,
        format: (v) => v.round() == 0 ? 'Off' : '${v.round()}%',
        onChangeEnd: (v) => setState(() => brightness = v),
      ),
      const SizedBox(height: OmniSpace.md),
      if (shade == _Shade.white)
        OmniLabelledSlider(
          key: const ValueKey('fade-kelvin'),
          label: whiteName(kelvin.round()),
          value: kelvin,
          min: 2200,
          max: 6500,
          step: 100,
          fill: LightWhite.kelvin,
          labelOnFill: LightWhite.onWarm,
          format: (v) => '${v.round()} K',
          onChangeEnd: (v) => setState(() => kelvin = v),
        ),
      if (shade == _Shade.colour)
        SwatchRow(
          selected: colour,
          keyPrefix: 'fade-colour',
          onPick: (hex) => setState(() => colour = hex),
        ),
      if (shade != _Shade.brightness) const SizedBox(height: OmniSpace.md),
      LabelledField(
        key: const ValueKey('fade-minutes'),
        label: 'Over how many minutes',
        hint: '1 to 1440',
        suffix: 'min',
        number: true,
        controller: minutes,
        onChanged: (_) => setState(() {}),
      ),
    ],
  );
}
