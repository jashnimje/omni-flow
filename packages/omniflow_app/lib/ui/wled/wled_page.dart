import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../api/engine_calls.dart';
import '../../state/providers.dart';
import '../design/design.dart';
import '../devices/device_sections.dart' show deviceSections;
import 'wled_calls.dart';

/// Opens the WLED page of the thing [id].
void openWled(BuildContext context, String id) =>
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => WledPage(id: id)));

/// One WLED light strip: power and brightness in the hero, the colour of
/// the first segment, its effect with speed and intensity, its palette,
/// the presets, and every segment with its own on and off and colour.
/// Effects, palettes and presets show by name from `wled.info`.
class WledPage extends ConsumerStatefulWidget {
  const WledPage({super.key, required this.id});

  final String id;

  @override
  ConsumerState<WledPage> createState() => _WledPageState();
}

class _WledPageState extends ConsumerState<WledPage> {
  WledInfo? _info;
  ApiFailure? _infoFailure;
  var _loadingInfo = true;

  /// Speed and intensity as the user last set them, before the device says.
  int? _speed;
  int? _intensity;

  EngineApi get _api => EngineApi(ref.read(engineClientProvider));

  @override
  void initState() {
    super.initState();
    unawaited(_loadInfo());
  }

  Future<void> _loadInfo() async {
    setState(() => _loadingInfo = true);
    Json? result;
    try {
      result = await ref
          .read(engineClientProvider)
          .call(WledCalls.info, WledCalls.infoArgs(widget.id));
    } on Object {
      result = null;
    }
    if (!mounted) return;
    setState(() {
      _loadingInfo = false;
      if (result != null && result['ok'] == true) {
        _info = WledInfo(result);
        _infoFailure = null;
      } else {
        _infoFailure = result == null
            ? ApiFailure.unreachable
            : ApiFailure.of(result);
      }
    });
  }

  Future<void> _invoke(
    String capability,
    Json params, {
    bool reload = false,
  }) async {
    final reply = await _api.invoke(widget.id, capability, params);
    if (!mounted) return;
    if (!reply.ok) {
      showMessage(reply.failure!.message);
      return;
    }
    if (reload) await _loadInfo();
  }

  DeviceView? _thing() {
    final list = ref.watch(devicesProvider).value ?? const <Json>[];
    final j = list.where((j) => j['id'] == widget.id).firstOrNull;
    return j == null ? null : DeviceView(j);
  }

  @override
  Widget build(BuildContext context) {
    final thing = _thing();
    final list = ref.watch(devicesProvider);
    final state = thing?.state ?? const <String, Object?>{};
    final on = state['on'] == true;
    final bri = (state['bri'] as num?)?.toDouble() ?? 0;
    final info = _info;
    return DetailPage(
      key: const ValueKey('wled-page'),
      title: thing?.name ?? 'WLED',
      state: thing != null
          ? const OmniLoad.data()
          : list.isLoading
          ? const OmniLoad.loading()
          : const OmniLoad.empty(),
      actions: [
        OmniIconAction(
          key: const ValueKey('wled-refresh'),
          icon: OmniIcons.retry,
          label: 'Read the strip again',
          onPressed: () async {
            await _api.refreshDevice(widget.id);
            await _loadInfo();
          },
        ),
      ],
      banners: [
        if (thing != null && !thing.online)
          OmniBanner.warning(
            key: const ValueKey('wled-offline'),
            thing.offlineReason ?? 'The strip is not answering on this Wi-Fi',
          ),
        if (_infoFailure case final f?)
          OmniBanner.error(
            key: const ValueKey('wled-info-error'),
            'Effect and preset names did not load. ${f.message}',
            actionLabel: 'Try again',
            onAction: _loadInfo,
          ),
      ],
      hero: OmniHeroCard(
        key: const ValueKey('wled-hero'),
        icon: OmniIcons.light,
        title: on ? 'On, ${(bri / 255 * 100).round()}%' : 'Off',
        subtitle: [
          if (info?.leds case final n?) '$n LEDs',
          if (info?.version case final v?) 'WLED $v',
        ].join(', '),
        trailing: OmniPowerButton(
          key: const ValueKey('wled-power'),
          on: on,
          onPressed: () => _invoke(WledCalls.power, {'value': !on}),
        ),
        child: OmniLabelledSlider(
          key: const ValueKey('wled-brightness'),
          label: 'Brightness',
          value: bri / 255 * 100,
          format: (v) => '${v.round()}%',
          onChangeEnd: (v) =>
              _invoke(WledCalls.brightness, {'value': (v / 100 * 255).round()}),
        ),
      ),
      sections: thing == null ? null : (context) => deviceSections(ref, thing),
      children: (context) => [
        const OmniSectionHeader('Colour'),
        Center(
          child: OmniColourWheel(
            key: const ValueKey('wled-colour'),
            value: switch (wledColour(state['col'])) {
              (final r, final g, final b) => Color.fromARGB(255, r, g, b),
              null => null,
            },
            onPick: (c) => _invoke(WledCalls.rgb, {
              'r': (c.r * 255).round(),
              'g': (c.g * 255).round(),
              'b': (c.b * 255).round(),
            }),
          ),
        ),
        const SizedBox(height: OmniSpace.md),
        ..._effectRows(context, state, info),
        ..._presetRows(state, info),
        ..._segmentRows(context, info),
      ],
    );
  }

  String _nameOf(List<WledNamed>? names, Object? id, String fallback) {
    if (id is! num) return fallback;
    return names?.where((n) => n.id == id.toInt()).firstOrNull?.name ??
        '$fallback ${id.toInt()}';
  }

  List<Widget> _effectRows(BuildContext context, Json state, WledInfo? info) {
    final fx = (state['fx'] as num?)?.toInt() ?? 0;
    final pal = (state['pal'] as num?)?.toInt() ?? 0;
    final speed = _speed ?? (state['sx'] as num?)?.toInt() ?? 128;
    final intensity = _intensity ?? (state['ix'] as num?)?.toInt() ?? 128;
    return [
      const OmniSectionHeader('Effect'),
      OmniListRow(
        key: const ValueKey('wled-effect'),
        icon: OmniIcons.autoAwesome,
        title: 'Effect',
        value: _nameOf(info?.effects, fx, 'Effect'),
        chevron: true,
        enabled: info != null,
        onTap: info == null
            ? null
            : () async {
                final picked = await showPickerSheet<int>(
                  context,
                  title: 'Effect',
                  selected: fx,
                  sections: [
                    PickerSection([
                      for (final e in info.effects)
                        PickerItem(
                          key: ValueKey('wled-effect-${e.id}'),
                          value: e.id,
                          title: e.name,
                        ),
                    ]),
                  ],
                );
                if (picked != null) {
                  await _invoke(
                    WledCalls.effect,
                    WledCalls.effectParams(picked),
                  );
                }
              },
      ),
      OmniLabelledSlider(
        key: const ValueKey('wled-speed'),
        label: 'Speed',
        value: speed / 255 * 100,
        format: (v) => '${v.round()}%',
        onChangeEnd: (v) {
          final sx = (v / 100 * 255).round();
          setState(() => _speed = sx);
          _invoke(WledCalls.effect, WledCalls.effectParams(fx, speed: sx));
        },
      ),
      const SizedBox(height: OmniSpace.sm),
      OmniLabelledSlider(
        key: const ValueKey('wled-intensity'),
        label: 'Intensity',
        value: intensity / 255 * 100,
        format: (v) => '${v.round()}%',
        onChangeEnd: (v) {
          final ix = (v / 100 * 255).round();
          setState(() => _intensity = ix);
          _invoke(WledCalls.effect, WledCalls.effectParams(fx, intensity: ix));
        },
      ),
      const SizedBox(height: OmniSpace.sm),
      OmniListRow(
        key: const ValueKey('wled-palette'),
        icon: OmniIcons.color,
        title: 'Palette',
        value: _nameOf(info?.palettes, pal, 'Palette'),
        chevron: true,
        enabled: info != null,
        onTap: info == null
            ? null
            : () async {
                final picked = await showPickerSheet<int>(
                  context,
                  title: 'Palette',
                  selected: pal,
                  sections: [
                    PickerSection([
                      for (final p in info.palettes)
                        PickerItem(
                          key: ValueKey('wled-palette-${p.id}'),
                          value: p.id,
                          title: p.name,
                        ),
                    ]),
                  ],
                );
                if (picked != null) {
                  await _invoke(WledCalls.palette, {'value': picked});
                }
              },
      ),
    ];
  }

  List<Widget> _presetRows(Json state, WledInfo? info) {
    final presets = info?.presets ?? const <WledNamed>[];
    if (presets.isEmpty) return const [];
    final current = (state['ps'] as num?)?.toInt();
    return [
      const OmniSectionHeader('Presets'),
      for (final p in presets)
        OmniListRow(
          key: ValueKey('wled-preset-${p.id}'),
          icon: OmniIcons.scene,
          title: p.name,
          selected: p.id == current,
          trailing: p.id == current
              ? Icon(OmniIcons.check, color: OmniPalette.of(context).accent)
              : null,
          onTap: () => _invoke(WledCalls.preset, {'value': p.id}, reload: true),
        ),
    ];
  }

  List<Widget> _segmentRows(BuildContext context, WledInfo? info) {
    final segments = info?.segments ?? const <WledSegment>[];
    if (segments.isEmpty) {
      return [
        if (_loadingInfo)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: OmniSpace.md),
            child: Center(child: CircularProgressIndicator()),
          ),
      ];
    }
    return [
      const OmniSectionHeader('Segments'),
      for (final s in segments)
        OmniListRow(
          key: ValueKey('wled-segment-${s.id}'),
          leading: _Swatch(
            key: ValueKey('wled-segment-${s.id}-colour'),
            colour: s.colour,
            label: 'Colour of ${s.name}',
            onTap: () => _pickSegmentColour(context, s),
          ),
          title: s.name,
          subtitle: s.start == null || s.stop == null
              ? null
              : 'LEDs ${s.start} to ${s.stop! - 1}',
          trailing: Switch(
            key: ValueKey('wled-segment-${s.id}-on'),
            value: s.on,
            onChanged: (v) => _invoke(
              WledCalls.segment,
              WledCalls.segmentParams(s.id, on: v),
              reload: true,
            ),
          ),
        ),
    ];
  }

  Future<void> _pickSegmentColour(BuildContext context, WledSegment s) async {
    final picked = await showOmniSheet<Color>(
      context,
      builder: (sheet) => SheetTemplate(
        title: 'Colour of ${s.name}',
        children: (context) => [
          Center(
            child: OmniColourWheel(
              key: const ValueKey('wled-segment-wheel'),
              value: switch (s.colour) {
                (final r, final g, final b) => Color.fromARGB(255, r, g, b),
                null => null,
              },
              onPick: (c) => Navigator.of(sheet).pop(c),
            ),
          ),
          const SizedBox(height: OmniSpace.lg),
        ],
      ),
    );
    if (picked == null) return;
    await _invoke(
      WledCalls.segment,
      WledCalls.segmentParams(
        s.id,
        color: wledHex(
          (picked.r * 255).round(),
          (picked.g * 255).round(),
          (picked.b * 255).round(),
        ),
      ),
      reload: true,
    );
  }
}

/// A round swatch of a segment's colour, tapped to change it.
class _Swatch extends StatelessWidget {
  const _Swatch({
    super.key,
    required this.colour,
    required this.label,
    required this.onTap,
  });

  final (int, int, int)? colour;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = OmniPalette.of(context);
    final c = colour;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: OmniTapTarget(
        onTap: onTap,
        child: Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: c == null
                ? palette.muted
                : Color.fromARGB(255, c.$1, c.$2, c.$3),
            border: Border.all(color: palette.muted),
          ),
        ),
      ),
    );
  }
}
