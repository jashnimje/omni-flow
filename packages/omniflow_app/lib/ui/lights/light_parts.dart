import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../rules/things.dart';
import '../../service/permissions.dart';
import '../design/design.dart';

/// The icons of the light pages.
abstract final class LightIcons {
  static const mic = Symbols.mic_rounded;
  static const music = Symbols.music_note_rounded;
  static const scenes = Symbols.animation_rounded;
  static const fade = Symbols.gradient_rounded;
  static const stop = Symbols.stop_rounded;
  static const step = Symbols.radio_button_checked_rounded;
}

/// One chunk of sound from the microphone: 16-bit little-endian mono.
typedef MicChunk = ({int rate, Uint8List samples});

/// The phone's microphone, opened only while [listen]'s stream has a
/// listener. On Android it is MicLevelBridge.kt.
abstract interface class MicSource {
  /// Whether the person allowed the microphone.
  Future<bool> granted();

  /// Asks for the microphone, and is whether it is allowed now.
  Future<bool> ask();

  /// The sound while listened to. Cancelling closes the microphone.
  Stream<MicChunk> listen();
}

/// MicLevelBridge's `omniflow/mic` and `omniflow/mic_samples` channels,
/// with the permission asked on `omniflow/permissions`.
class AndroidMic implements MicSource {
  const AndroidMic();

  static const _methods = MethodChannel('omniflow/mic');
  static const _samples = EventChannel('omniflow/mic_samples');

  @override
  Future<bool> granted() async {
    try {
      return await _methods.invokeMethod<bool>('granted') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<bool> ask() => const Permissions().call('microphone');

  @override
  Stream<MicChunk> listen() => _samples.receiveBroadcastStream().map((e) {
    final m = e as Map;
    return (rate: m['rate'] as int, samples: m['samples'] as Uint8List);
  });
}

final micSourceProvider = Provider<MicSource>((ref) => const AndroidMic());

/// Whether [t] takes a colour.
bool isColourLight(Thing t) =>
    t.capabilities.any((c) => c['type'] == 'color_rgb');

/// Whether a fade can drive [t]: a brightness, a dimmer, a white or a
/// colour.
bool canFade(Thing t) => t.capabilities.any(
  (c) =>
      (c['type'] == 'level' &&
          const {'brightness', 'dimmer', 'color_temp'}.contains(c['id'])) ||
      c['type'] == 'color_temp' ||
      c['type'] == 'color_rgb',
);

/// The colours a step or a fade picks from, with their names.
const lightSwatches = <(String, String)>[
  ('#ff0000', 'Red'),
  ('#ff8800', 'Orange'),
  ('#ffd000', 'Yellow'),
  ('#00ff00', 'Green'),
  ('#00ffff', 'Cyan'),
  ('#0000ff', 'Blue'),
  ('#8800ff', 'Purple'),
  ('#ff00aa', 'Pink'),
];

Color colourOfHex(String hex) =>
    Color(0xff000000 | int.parse(hex.substring(1), radix: 16));

String swatchName(String hex) =>
    lightSwatches.where((s) => s.$1 == hex).firstOrNull?.$2 ?? hex;

/// A white temperature in words, the engine's whiteWords scale.
String whiteName(int kelvin) => kelvin < 3500
    ? 'Warm white'
    : kelvin > 5000
    ? 'Cool white'
    : 'Neutral white';

/// A row of colour swatches, the picked one ringed.
class SwatchRow extends StatelessWidget {
  const SwatchRow({
    super.key,
    required this.selected,
    required this.onPick,
    this.keyPrefix = 'swatch',
  });

  final String? selected;
  final ValueChanged<String> onPick;
  final String keyPrefix;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: OmniSpace.md),
    child: Wrap(
      spacing: OmniSpace.sm,
      runSpacing: OmniSpace.sm,
      children: [
        for (final (hex, name) in lightSwatches)
          Semantics(
            button: true,
            selected: hex == selected,
            label: name,
            child: InkWell(
              key: ValueKey('$keyPrefix-$hex'),
              customBorder: const CircleBorder(),
              onTap: () => onPick(hex),
              child: Container(
                width: OmniSpace.target,
                height: OmniSpace.target,
                decoration: BoxDecoration(
                  color: colourOfHex(hex),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: hex == selected
                        ? OmniPalette.of(context).text
                        : OmniPalette.of(context).line,
                    width: hex == selected ? 3 : 1,
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

/// The lights to use, each a row with a check: [lights] are the ones the
/// person can pick.
class LightChecklist extends StatelessWidget {
  const LightChecklist({
    super.key,
    required this.lights,
    required this.picked,
    required this.onChanged,
    this.enabled = true,
  });

  final List<Thing> lights;
  final Set<String> picked;
  final ValueChanged<Set<String>> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final t in lights)
        OmniListRow(
          key: ValueKey('light-pick-${t.id}'),
          title: t.name,
          subtitle: t.json['room'] as String?,
          icon: OmniIcons.light,
          enabled: enabled,
          trailing: Checkbox(
            value: picked.contains(t.id),
            onChanged: enabled ? (_) => _flip(t.id) : null,
          ),
          onTap: enabled ? () => _flip(t.id) : null,
        ),
    ],
  );

  void _flip(String id) {
    final next = {...picked};
    next.contains(id) ? next.remove(id) : next.add(id);
    onChanged(next);
  }
}

/// [ms] as a short time: "500 ms", "2 s", "1.5 s", "2 min".
String shortTime(int ms) {
  if (ms < 1000) return '$ms ms';
  if (ms % 60000 == 0) return '${ms ~/ 60000} min';
  final s = ms / 1000;
  return s == s.roundToDouble()
      ? '${s.round()} s'
      : '${s.toStringAsFixed(1)} s';
}
