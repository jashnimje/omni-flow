import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../api/light_calls.dart';
import '../../rules/things.dart';
import '../../state/providers.dart';
import '../automations/form_parts.dart' show LabelledField, showFormSheet;
import '../design/design.dart';
import 'light_parts.dart';

/// Lights, Moving scenes: the user's own colour sequences, each played once
/// or in a loop on chosen colour lights. A row plays or stops its scene,
/// and opens it to change.
class MovingScenesPage extends ConsumerStatefulWidget {
  const MovingScenesPage({super.key});

  @override
  ConsumerState<MovingScenesPage> createState() => _MovingScenesPageState();
}

class _MovingScenesPageState extends ConsumerState<MovingScenesPage> {
  List<EffectView>? _effects;
  String? _error;
  StreamSubscription<Object?>? _ended;

  @override
  void initState() {
    super.initState();
    _load();
    _ended = ref
        .read(engineClientProvider)
        .events
        .where((e) => e['event'] == LightCalls.effectEnded)
        .listen((_) => _load());
  }

  @override
  void dispose() {
    _ended?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final r = await ref.read(engineClientProvider).call(LightCalls.effectList);
    if (!mounted) return;
    setState(() {
      if (r['ok'] == true) {
        _effects = EffectView.listOf(r);
        _error = null;
      } else {
        _error = errorMessage(r);
      }
    });
  }

  Future<void> _open([EffectView? effect]) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => MovingSceneEditor(effect: effect)),
    );
    if (saved == true) await _load();
  }

  Future<void> _play(EffectView e) async {
    await callEngine(
      ref,
      e.isPlaying ? LightCalls.effectStop : LightCalls.effectStart,
      {'id': e.id},
    );
    await _load();
  }

  static String _about(EffectView e) => [
    '${e.steps.length} ${e.steps.length == 1 ? 'step' : 'steps'}',
    e.loop ? 'loops' : 'plays once',
    '${e.lights.length} ${e.lights.length == 1 ? 'light' : 'lights'}',
    if (e.isPlaying) 'playing',
  ].join(' · ');

  @override
  Widget build(BuildContext context) {
    final effects = _effects;
    return ListPage(
      title: 'Moving scenes',
      actions: [
        OmniIconAction(
          key: const ValueKey('scenes-add'),
          icon: OmniIcons.add,
          label: 'Make a moving scene',
          onPressed: _open,
        ),
      ],
      state: OmniLoad.flags(
        loading: effects == null && _error == null,
        error: _error,
        isEmpty: effects?.isEmpty ?? false,
        onRetry: _load,
      ),
      empty: OmniEmptyState(
        key: const ValueKey('scenes-empty'),
        icon: LightIcons.scenes,
        title: 'No moving scene yet',
        message:
            'A moving scene changes your colour lights from one colour to '
            'the next, holding each for a while, once or again and again.',
        action: OmniButton(
          key: const ValueKey('scenes-empty-add'),
          label: 'Make a moving scene',
          icon: OmniIcons.add,
          onPressed: _open,
          expand: false,
        ),
      ),
      children: (context) => [
        for (final e in effects ?? const <EffectView>[])
          OmniListRow(
            key: ValueKey('scene-${e.id}'),
            leading: _StepDots(e.steps),
            title: e.name,
            subtitle: _about(e),
            dot: e.isPlaying ? StatusKind.online : null,
            trailing: IconButton(
              key: ValueKey('scene-play-${e.id}'),
              tooltip: e.isPlaying ? 'Stop ${e.name}' : 'Play ${e.name}',
              icon: Icon(e.isPlaying ? LightIcons.stop : OmniIcons.play),
              onPressed: () => _play(e),
            ),
            onTap: () => _open(e),
          ),
      ],
    );
  }
}

/// The first few colours of a scene, side by side.
class _StepDots extends StatelessWidget {
  const _StepDots(this.steps);

  final List<EffectStepView> steps;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: OmniSpace.target,
    height: OmniSpace.target,
    child: Wrap(
      spacing: 2,
      runSpacing: 2,
      alignment: WrapAlignment.center,
      runAlignment: WrapAlignment.center,
      children: [
        for (final s in steps.take(4))
          Container(
            width: 20,
            height: 20,
            decoration: BoxDecoration(
              color: stepColour(s),
              shape: BoxShape.circle,
              border: Border.all(color: OmniPalette.of(context).line),
            ),
          ),
      ],
    ),
  );
}

/// What a step shows as on screen.
Color stepColour(EffectStepView s) => s.color != null
    ? colourOfHex(s.color!)
    : Color.lerp(
        LightWhite.warm,
        LightWhite.cool,
        ((s.kelvin ?? 2700) - 2200) / 4300,
      )!;

/// A step in words: "Red, 80%", "Warm white 2700 K, 60%".
String stepWords(EffectStepView s) => s.color != null
    ? '${swatchName(s.color!)}, ${s.brightness}%'
    : '${whiteName(s.kelvin ?? 2700)} ${s.kelvin ?? 2700} K, ${s.brightness}%';

/// Makes a moving scene, or changes [effect]: its name, its steps in
/// order, whether it loops, and the colour lights it plays on.
class MovingSceneEditor extends ConsumerStatefulWidget {
  const MovingSceneEditor({super.key, this.effect});

  final EffectView? effect;

  @override
  ConsumerState<MovingSceneEditor> createState() => _MovingSceneEditorState();
}

class _MovingSceneEditorState extends ConsumerState<MovingSceneEditor> {
  late final EffectView _draft = widget.effect == null
      ? EffectView(
          steps: [
            EffectStepView(color: '#ff0000'),
            EffectStepView(color: '#0000ff'),
          ],
        )
      : EffectView.of(LightCalls.effectArgs(widget.effect!));
  late final _name = TextEditingController(text: widget.effect?.name ?? '');
  var _dirty = false;
  String? _saveError;

  bool get _isNew => widget.effect == null;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _changed(VoidCallback change) => setState(() {
    change();
    _dirty = true;
  });

  String? get _missing {
    if (_name.text.trim().isEmpty) return 'Give it a name';
    if (_draft.steps.isEmpty) return 'Add a step';
    if (_draft.lights.isEmpty) return 'Pick a colour light';
    return null;
  }

  Future<void> _save() async {
    _draft.name = _name.text.trim();
    final r = await ref
        .read(engineClientProvider)
        .call(LightCalls.effectSave, LightCalls.effectArgs(_draft));
    if (!mounted) return;
    if (r['ok'] != true) {
      setState(() => _saveError = errorMessage(r));
      return;
    }
    _dirty = false;
    Navigator.of(context).pop(true);
  }

  Future<void> _remove() async {
    final ok = await confirm(
      context,
      title: 'Delete ${widget.effect!.name}?',
      body: 'The moving scene stops if it plays, and is gone.',
      action: 'Delete',
      destructive: true,
    );
    if (!ok || !mounted) return;
    final r = await callEngine(ref, LightCalls.effectRemove, {
      'id': widget.effect!.id,
    });
    if (r['ok'] == true && mounted) Navigator.of(context).pop(true);
  }

  Future<void> _editStep(int? index) async {
    final step = await editEffectStep(
      context,
      index == null ? null : _draft.steps[index],
    );
    if (step == null) return;
    _changed(() {
      if (index == null) {
        _draft.steps.add(step);
      } else {
        _draft.steps[index] = step;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final devices = ref.watch(devicesProvider);
    final lights = [
      for (final t in thingsOf(devices.value ?? const []))
        if (isColourLight(t)) t,
    ];
    final missing = _missing;
    return FormPage(
      title: _isNew ? 'New moving scene' : 'Change ${widget.effect!.name}',
      dirty: _dirty,
      discardWhat: 'this moving scene',
      discardNew: _isNew,
      saveError: _saveError,
      missing: missing,
      onCommit: missing == null ? _save : null,
      actions: [
        if (!_isNew)
          OmniIconAction(
            key: const ValueKey('scene-delete'),
            icon: OmniIcons.delete,
            label: 'Delete',
            onPressed: _remove,
          ),
      ],
      children: (context) => [
        LabelledField(
          key: const ValueKey('scene-name'),
          label: 'Name',
          hint: 'Sunset party',
          controller: _name,
          onChanged: (_) => _changed(() {}),
          autofocus: _isNew,
        ),
        OmniSectionHeader(
          'Steps',
          actionLabel: 'Add a step',
          onAction: () => _editStep(null),
        ),
        for (var i = 0; i < _draft.steps.length; i++)
          OmniListRow(
            key: ValueKey('scene-step-$i'),
            leading: Container(
              width: OmniSpace.target,
              height: OmniSpace.target,
              decoration: BoxDecoration(
                color: stepColour(_draft.steps[i]),
                shape: BoxShape.circle,
              ),
            ),
            title: '${i + 1}. ${stepWords(_draft.steps[i])}',
            subtitle:
                'Change over ${shortTime(_draft.steps[i].fadeMs)}, hold '
                '${shortTime(_draft.steps[i].holdMs)}',
            trailing: IconButton(
              key: ValueKey('scene-step-remove-$i'),
              tooltip: 'Remove step ${i + 1}',
              icon: const Icon(OmniIcons.delete),
              onPressed: () => _changed(() => _draft.steps.removeAt(i)),
            ),
            onTap: () => _editStep(i),
          ),
        OmniListRow(
          key: const ValueKey('scene-loop'),
          icon: OmniIcons.play,
          title: 'Play again and again',
          subtitle: _draft.loop
              ? 'Back to the first step after the last'
              : 'Stops on the last step',
          trailing: Switch(
            value: _draft.loop,
            onChanged: (v) => _changed(() => _draft.loop = v),
          ),
          onTap: () => _changed(() => _draft.loop = !_draft.loop),
        ),
        const SizedBox(height: OmniSpace.md),
        const OmniSectionHeader('Lights'),
        if (lights.isEmpty)
          const OmniEmptyState(
            icon: OmniIcons.light,
            title: 'No colour light yet',
            message: 'Add a light that takes colours from Devices.',
            compact: true,
          )
        else
          LightChecklist(
            lights: lights,
            picked: _draft.lights.toSet(),
            onChanged: (next) => _changed(() {
              _draft.lights
                ..clear()
                ..addAll([
                  for (final t in lights)
                    if (next.contains(t.id)) t.id,
                ]);
            }),
          ),
      ],
    );
  }
}

/// The sheet for one step: a colour or a white, its brightness, how long
/// it takes to change to it and how long it holds.
Future<EffectStepView?> editEffectStep(
  BuildContext context,
  EffectStepView? current,
) {
  var colour = current?.color ?? (current == null ? '#ff0000' : null);
  var kelvin = (current?.kelvin ?? 2700).toDouble();
  var brightness = (current?.brightness ?? 100).toDouble();
  var holdMs = (current?.holdMs ?? 2000).toDouble();
  var fadeMs = (current?.fadeMs ?? 1000).toDouble();
  return showFormSheet<EffectStepView>(
    context,
    title: current == null ? 'Add a step' : 'Change the step',
    subtitle: 'What the lights change to, and how long it shows',
    result: () => EffectStepView(
      color: colour,
      kelvin: colour == null ? kelvin.round() : null,
      brightness: brightness.round(),
      holdMs: holdMs.round(),
      fadeMs: fadeMs.round(),
    ),
    build: (context, setState) => [
      OmniSegmented<bool>(
        segments: const [
          OmniSegment(true, 'Colour', key: ValueKey('step-kind-colour')),
          OmniSegment(false, 'White', key: ValueKey('step-kind-white')),
        ],
        selected: colour != null,
        onChanged: (c) => setState(() => colour = c ? '#ff0000' : null),
      ),
      if (colour != null)
        SwatchRow(
          selected: colour,
          keyPrefix: 'step-colour',
          onPick: (hex) => setState(() => colour = hex),
        )
      else
        OmniLabelledSlider(
          key: const ValueKey('step-kelvin'),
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
      const SizedBox(height: OmniSpace.md),
      OmniLabelledSlider(
        key: const ValueKey('step-brightness'),
        label: 'Brightness',
        value: brightness,
        min: 1,
        step: 1,
        format: (v) => '${v.round()}%',
        onChangeEnd: (v) => setState(() => brightness = v),
      ),
      const SizedBox(height: OmniSpace.md),
      OmniLabelledSlider(
        key: const ValueKey('step-fade'),
        label: 'Change over',
        value: fadeMs,
        max: 10000,
        step: 500,
        format: (v) => shortTime(v.round()),
        onChangeEnd: (v) => setState(() => fadeMs = v),
      ),
      const SizedBox(height: OmniSpace.md),
      OmniLabelledSlider(
        key: const ValueKey('step-hold'),
        label: 'Hold',
        value: holdMs,
        max: 30000,
        step: 500,
        format: (v) => shortTime(v.round()),
        onChangeEnd: (v) => setState(() => holdMs = v),
      ),
    ],
  );
}
