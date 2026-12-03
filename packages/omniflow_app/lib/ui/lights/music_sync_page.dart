import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../api/engine_client.dart';
import '../../api/light_calls.dart';
import '../../rules/things.dart';
import '../../state/providers.dart';
import '../design/design.dart';
import 'light_parts.dart';

/// Lights, Music sync: colour lights follow the music the phone hears.
/// The microphone is open only while this page shows and music sync runs,
/// and the bar at the bottom says Listening the whole time it is. The
/// engine does all the listening: the page only passes the sound on.
class MusicSyncPage extends ConsumerStatefulWidget {
  const MusicSyncPage({super.key});

  @override
  ConsumerState<MusicSyncPage> createState() => _MusicSyncPageState();
}

class _MusicSyncPageState extends ConsumerState<MusicSyncPage>
    with WidgetsBindingObserver {
  Set<String>? _picked;
  String _mode = 'pulse';
  double _sensitivity = 50;
  StreamSubscription<MicChunk>? _mic;
  StreamSubscription<Json>? _stopped;
  var _sending = false;

  /// Kept from the start, so leaving the page can still stop music sync.
  late final EngineClient _client;
  double _level = 0;
  String? _problem;

  bool get _listening => _mic != null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _client = ref.read(engineClientProvider);
    _stopped = _client.events
        .where((e) => e['event'] == LightCalls.musicStopped)
        .listen((_) => _closeMic());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopped?.cancel();
    if (_listening) {
      _mic?.cancel();
      _mic = null;
      unawaited(_client.call(LightCalls.musicStop));
    }
    super.dispose();
  }

  /// The microphone closes when OmniFlow goes to the background.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && _listening) unawaited(_stop());
  }

  void _closeMic() {
    _mic?.cancel();
    if (!mounted) return;
    setState(() {
      _mic = null;
      _level = 0;
    });
  }

  Future<void> _start(List<Thing> lights) async {
    final mic = ref.read(micSourceProvider);
    if (!await mic.granted()) {
      if (!mounted) return;
      final go = await confirm(
        context,
        title: 'Use the microphone?',
        body:
            'Music sync listens to the microphone to turn the music into '
            'light. It listens only while this page is open and music sync '
            'is on. The sound goes only to OmniFlow, which keeps none of it.',
        action: 'Allow the microphone',
      );
      if (!go) return;
      if (!await mic.ask()) {
        if (!mounted) return;
        setState(
          () => _problem =
              'Music sync needs the microphone. Allow it in Android '
              'Settings, Apps, OmniFlow, Permissions.',
        );
        return;
      }
    }
    final picked = _picked ?? {for (final t in lights) t.id};
    final r = await callEngine(
      ref,
      LightCalls.musicStart,
      LightCalls.musicStartArgs(
        [
          for (final t in lights)
            if (picked.contains(t.id)) t.id,
        ],
        mode: _mode,
        sensitivity: _sensitivity.round(),
      ),
    );
    if (r['ok'] != true || !mounted) return;
    final client = _client;
    setState(() {
      _problem = null;
      _mic = mic.listen().listen(
        (chunk) async {
          // The newest sound matters, not a queue: a chunk that comes
          // while the last is on its way is left out.
          if (_sending) return;
          _sending = true;
          try {
            final reply = await client.call(
              LightCalls.musicFrame,
              LightCalls.frameArgs(chunk.samples, chunk.rate),
            );
            if (!mounted || !_listening) return;
            if (reply['ok'] == true) {
              setState(() => _level = MusicReading.of(reply).level);
            } else {
              _closeMic();
              showMessage(errorMessage(reply));
            }
          } finally {
            _sending = false;
          }
        },
        onError: (Object _) {
          _closeMic();
          showMessage('The microphone stopped');
        },
      );
    });
  }

  Future<void> _stop() async {
    _closeMic();
    await _client.call(LightCalls.musicStop);
  }

  /// A change while listening goes to the engine at once.
  Future<void> _retune(List<Thing> lights) async {
    if (!_listening) return;
    final picked = _picked ?? {for (final t in lights) t.id};
    await callEngine(
      ref,
      LightCalls.musicStart,
      LightCalls.musicStartArgs(
        [
          for (final t in lights)
            if (picked.contains(t.id)) t.id,
        ],
        mode: _mode,
        sensitivity: _sensitivity.round(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final devices = ref.watch(devicesProvider);
    final lights = [
      for (final t in thingsOf(devices.value ?? const []))
        if (isColourLight(t)) t,
    ];
    final picked = _picked ?? {for (final t in lights) t.id};
    final ready = lights.any((t) => picked.contains(t.id));
    return DetailPage(
      title: 'Music sync',
      state: OmniLoad.flags(
        loading: devices.isLoading && devices.value == null,
        error: devices.hasError ? '${devices.error}' : null,
      ),
      banners: [
        if (_problem != null)
          OmniBanner.warning(_problem!, key: const ValueKey('music-problem')),
      ],
      hero: OmniHeroCard(
        key: const ValueKey('music-hero'),
        icon: LightIcons.music,
        title: _listening ? 'Following the music' : 'Lights to music',
        subtitle: _listening
            ? 'Play something near the phone'
            : 'Your colour lights change with the beat of what plays',
        child: _listening
            ? Padding(
                padding: const EdgeInsets.only(top: OmniSpace.sm),
                child: LinearProgressIndicator(
                  key: const ValueKey('music-level'),
                  value: _level,
                  minHeight: OmniSpace.sm,
                ),
              )
            : null,
      ),
      bottom: _bar(lights, ready),
      children: (context) => [
        const OmniSectionHeader('Lights'),
        if (lights.isEmpty)
          const OmniEmptyState(
            key: ValueKey('music-no-lights'),
            icon: OmniIcons.light,
            title: 'No colour light yet',
            message:
                'Music sync needs a light that takes colours, such as WiZ, '
                'Hue, Tuya, Wipro or WLED. Add one from Devices.',
            compact: true,
          )
        else
          LightChecklist(
            lights: lights,
            picked: picked,
            onChanged: (next) {
              setState(() => _picked = next);
              unawaited(_retune(lights));
            },
          ),
        const SizedBox(height: OmniSpace.md),
        const OmniSectionHeader('How the lights move'),
        OmniSegmented<String>(
          segments: [
            for (final e in LightCalls.modes.entries)
              OmniSegment(e.key, e.value, key: ValueKey('music-mode-${e.key}')),
          ],
          selected: _mode,
          onChanged: (m) {
            setState(() => _mode = m);
            unawaited(_retune(lights));
          },
        ),
        Text(switch (_mode) {
          'spectrum' =>
            'The colour follows the sound, red for bass up to '
                'violet for high notes.',
          'calm' => 'Colours drift slowly and the brightness moves gently.',
          _ => 'A new colour on every beat, with a flash.',
        }, style: OmniText.captionOf(context)),
        const SizedBox(height: OmniSpace.md),
        OmniLabelledSlider(
          key: const ValueKey('music-sensitivity'),
          label: 'Sensitivity',
          value: _sensitivity,
          step: 5,
          format: (v) => '${v.round()}',
          onChangeEnd: (v) {
            setState(() => _sensitivity = v);
            unawaited(_retune(lights));
          },
        ),
        const SizedBox(height: OmniSpace.md),
        Text(
          'Music sync listens only while this page is open. Leaving the '
          'page or OmniFlow turns the microphone off and puts the lights '
          'back as they were.',
          style: OmniText.captionOf(context),
        ),
      ],
    );
  }

  Widget _bar(List<Thing> lights, bool ready) {
    if (!_listening) {
      return OmniActionBar(
        missing: ready ? null : 'Pick a colour light',
        primary: OmniButton(
          key: const ValueKey('music-start'),
          label: 'Start listening',
          icon: LightIcons.mic,
          onPressed: ready ? () => _start(lights) : null,
        ),
      );
    }
    return OmniActionBar(
      leading: Semantics(
        liveRegion: true,
        label: 'Listening on the microphone',
        child: Row(
          key: const ValueKey('music-listening'),
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(LightIcons.mic, color: OmniPalette.of(context).bad),
            const SizedBox(width: OmniSpace.sm),
            Text('Listening', style: OmniText.bodyStrong),
          ],
        ),
      ),
      primary: OmniButton.danger(
        key: const ValueKey('music-stop'),
        label: 'Stop',
        icon: LightIcons.stop,
        onPressed: _stop,
      ),
    );
  }
}
