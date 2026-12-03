import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../api/media_calls.dart';
import '../../state/providers.dart'
    show callEngine, engineClientProvider, errorMessage;
import '../design/design.dart';
import 'media_icons.dart';

/// What plays on a TV, speaker or media player: artwork, title and
/// artist, a position slider that seeks, the transport keys and volume.
/// It asks the engine every [pollEvery] while it is shown and stops when
/// it goes, and shows only the controls the device's `features` allow.
/// [player] names one of a media server's players.
class NowPlayingCard extends ConsumerStatefulWidget {
  const NowPlayingCard({
    super.key,
    required this.id,
    this.player,
    this.pollEvery = const Duration(seconds: 2),
  });

  final String id;
  final String? player;
  final Duration pollEvery;

  @override
  ConsumerState<NowPlayingCard> createState() => _NowPlayingCardState();
}

class _NowPlayingCardState extends ConsumerState<NowPlayingCard> {
  MediaStateView? _state;
  String? _error;
  Timer? _poll;

  /// Where the finger holds the position slider, so a poll does not move
  /// it under the finger.
  double? _seeking;

  /// One state request at a time, so a slow device does not pile them up.
  var _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
    _poll = Timer.periodic(widget.pollEvery, (_) => _load());
  }

  @override
  void didUpdateWidget(NowPlayingCard old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id || old.player != widget.player) {
      _state = null;
      _load();
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    if (_busy) return;
    _busy = true;
    try {
      final r = await ref
          .read(engineClientProvider)
          .call(
            MediaCalls.state,
            MediaCalls.idArgs(widget.id, player: widget.player),
          );
      if (!mounted) return;
      setState(() {
        if (r['ok'] == true) {
          _state = MediaStateView(r);
          _error = null;
        } else {
          _error = errorMessage(r);
        }
      });
    } finally {
      _busy = false;
    }
  }

  Future<void> _control(String action, {int? positionMs}) async {
    await callEngine(
      ref,
      MediaCalls.control,
      MediaCalls.controlArgs(
        widget.id,
        action,
        positionMs: positionMs,
        player: widget.player,
      ),
    );
    await _load();
  }

  Future<void> _volume({int? level, bool? muted}) async {
    await callEngine(
      ref,
      MediaCalls.volume,
      MediaCalls.volumeArgs(
        widget.id,
        level: level,
        muted: muted,
        player: widget.player,
      ),
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final state = _state;
    if (state == null) {
      return OmniCard(
        key: ValueKey('now-playing-${widget.id}'),
        child: _error == null
            ? const SizedBox(height: OmniSpace.rowTwoLine)
            : Text(_error!, style: OmniText.captionOf(context)),
      );
    }
    final np = state.nowPlaying;
    final palette = OmniPalette.of(context);
    final duration = np.durationMs ?? 0;
    final canSeek = state.can('seek') && duration > 0;
    final position = (_seeking ?? (np.positionMs ?? 0).toDouble()).clamp(
      0.0,
      duration.toDouble(),
    );
    return OmniCard(
      key: ValueKey('now-playing-${widget.id}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              _Artwork(url: np.artUrl),
              const SizedBox(width: OmniSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      np.title ?? _stateWords(np),
                      key: const ValueKey('np-title'),
                      style: OmniText.bodyStrong.copyWith(color: palette.text),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (_subtitle(np) case final s?)
                      Text(
                        s,
                        key: const ValueKey('np-artist'),
                        style: OmniText.captionOf(context),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    if (np.title != null)
                      Text(_stateWords(np), style: OmniText.captionOf(context)),
                  ],
                ),
              ),
            ],
          ),
          if (canSeek) ...[
            const SizedBox(height: OmniSpace.sm),
            Slider(
              key: const ValueKey('np-seek'),
              value: position,
              max: duration.toDouble(),
              semanticFormatterCallback: (v) => _clock(v.round()),
              onChanged: (v) => setState(() => _seeking = v),
              onChangeEnd: (v) async {
                await _control('seek', positionMs: v.round());
                if (mounted) setState(() => _seeking = null);
              },
            ),
            Row(
              children: [
                Text(
                  _clock(position.round()),
                  style: OmniText.number.copyWith(color: palette.muted),
                ),
                const Spacer(),
                Text(
                  _clock(duration),
                  style: OmniText.number.copyWith(color: palette.muted),
                ),
              ],
            ),
          ] else if (np.positionMs != null && np.positionMs! > 0)
            Padding(
              padding: const EdgeInsets.only(top: OmniSpace.sm),
              child: Text(
                _clock(np.positionMs!),
                style: OmniText.number.copyWith(color: palette.muted),
              ),
            ),
          if (state.can('control')) ...[
            const SizedBox(height: OmniSpace.sm),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                OmniIconAction(
                  key: const ValueKey('np-previous'),
                  icon: MediaIcons.previous,
                  label: 'Previous',
                  onPressed: () => _control('previous'),
                ),
                if (np.playing)
                  OmniIconAction(
                    key: const ValueKey('np-pause'),
                    icon: MediaIcons.pause,
                    label: 'Pause',
                    color: palette.accent,
                    onPressed: () => _control('pause'),
                  )
                else
                  OmniIconAction(
                    key: const ValueKey('np-play'),
                    icon: MediaIcons.play,
                    label: 'Play',
                    color: palette.accent,
                    onPressed: () => _control('play'),
                  ),
                OmniIconAction(
                  key: const ValueKey('np-next'),
                  icon: MediaIcons.next,
                  label: 'Next',
                  onPressed: () => _control('next'),
                ),
                OmniIconAction(
                  key: const ValueKey('np-stop'),
                  icon: MediaIcons.stop,
                  label: 'Stop',
                  onPressed: () => _control('stop'),
                ),
              ],
            ),
          ],
          if (state.can('volume')) ...[
            const SizedBox(height: OmniSpace.sm),
            Row(
              children: [
                Expanded(
                  child: OmniLabelledSlider(
                    key: const ValueKey('np-volume'),
                    label: 'Volume',
                    value: (np.volume ?? 0).toDouble(),
                    step: 1,
                    onChangeEnd: (v) => _volume(level: v.round()),
                  ),
                ),
                const SizedBox(width: OmniSpace.sm),
                OmniIconAction(
                  key: const ValueKey('np-mute'),
                  icon: np.muted == true ? MediaIcons.muted : MediaIcons.volume,
                  label: np.muted == true ? 'Unmute' : 'Mute',
                  selected: np.muted == true,
                  onPressed: () => _volume(muted: !(np.muted ?? false)),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  static String? _subtitle(NowPlayingView np) {
    final parts = [?np.artist, ?np.album];
    if (parts.isEmpty) return np.app;
    return parts.join(' · ');
  }

  static String _stateWords(NowPlayingView np) => switch (np.state) {
    'playing' => 'Playing',
    'paused' => 'Paused',
    'stopped' => 'Stopped',
    'buffering' => 'Loading',
    'off' => 'Off',
    _ => 'Nothing playing',
  };

  /// [ms] as `m:ss`, or `h:mm:ss` from an hour.
  static String _clock(int ms) {
    final total = ms ~/ 1000;
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = (total % 60).toString().padLeft(2, '0');
    return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$s' : '$m:$s';
  }
}

/// The cover, or a music note while there is none or it does not load.
class _Artwork extends StatelessWidget {
  const _Artwork({this.url});

  final String? url;

  static const size = 72.0;

  @override
  Widget build(BuildContext context) {
    final palette = OmniPalette.of(context);
    final placeholder = Container(
      width: size,
      height: size,
      color: palette.raised,
      alignment: Alignment.center,
      child: Icon(MediaIcons.music, color: palette.muted, size: 32),
    );
    final link = url;
    final uri = link == null ? null : Uri.tryParse(link);
    final loadable =
        uri != null && (uri.scheme == 'http' || uri.scheme == 'https');
    return ClipRRect(
      key: const ValueKey('np-art'),
      borderRadius: BorderRadius.circular(OmniRadii.iconBox),
      child: loadable
          ? Image.network(
              link!,
              width: size,
              height: size,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => placeholder,
            )
          : placeholder,
    );
  }
}
