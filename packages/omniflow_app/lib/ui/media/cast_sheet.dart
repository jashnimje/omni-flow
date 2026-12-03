import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
// The integrator exports guessMediaMime from omniflow_engine.dart.
// ignore: implementation_imports
import 'package:omniflow_engine/src/media/media_types.dart' show guessMediaMime;

import '../../api/media_calls.dart';
import '../../state/providers.dart'
    show callEngine, engineClientProvider, errorMessage;
import '../automations/form_parts.dart' show LabelledField;
import '../design/design.dart';
import 'media_icons.dart';
import 'now_playing_card.dart';

/// What can be cast from this phone.
enum CastKind { photo, video, music }

/// What the cast sheet needs from the phone: a file the user picks.
abstract interface class CastHands {
  /// The path of a [kind] of file the user picked, or null.
  Future<String?> pickFile(CastKind kind);
}

/// Picks with the system file picker.
class PhoneCastHands implements CastHands {
  const PhoneCastHands();

  @override
  Future<String?> pickFile(CastKind kind) async {
    final files = await FilePicker.pickFiles(
      type: switch (kind) {
        CastKind.photo => FileType.image,
        CastKind.video => FileType.video,
        CastKind.music => FileType.audio,
      },
    );
    return files.firstOrNull?.path;
  }
}

/// Casts a photo, video or music file from this phone, or a link, to a TV
/// or speaker: [deviceId] when given, else one picked from `cast.targets`.
Future<void> showCastSheet(
  BuildContext context, {
  String? deviceId,
  CastHands hands = const PhoneCastHands(),
}) => SheetTemplate.show<void>(
  context,
  builder: (_) => CastSheet(deviceId: deviceId, hands: hands),
);

class CastSheet extends ConsumerStatefulWidget {
  const CastSheet({super.key, this.deviceId, required this.hands});

  final String? deviceId;
  final CastHands hands;

  @override
  ConsumerState<CastSheet> createState() => _CastSheetState();
}

class _CastSheetState extends ConsumerState<CastSheet> {
  List<CastTargetView>? _targets;
  String? _error;
  CastTargetView? _target;
  final _link = TextEditingController();
  var _busy = false;

  /// Set once something plays: whether it is a file this phone serves.
  bool? _servingFile;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final r = await ref.read(engineClientProvider).call(MediaCalls.castTargets);
    if (!mounted) return;
    setState(() {
      if (r['ok'] != true) {
        _error = errorMessage(r);
        return;
      }
      _error = null;
      final targets = MediaCalls.targetsOf(r);
      _targets = targets;
      final id = widget.deviceId;
      if (id != null) {
        _target =
            targets.where((t) => t.id == id).firstOrNull ??
            CastTargetView({'id': id});
      }
    });
  }

  Future<void> _castFile(CastKind kind) async {
    final path = await widget.hands.pickFile(kind);
    if (path == null || !mounted) return;
    final mime =
        guessMediaMime(path) ??
        switch (kind) {
          CastKind.photo => 'image/jpeg',
          CastKind.video => 'video/mp4',
          CastKind.music => 'audio/mpeg',
        };
    await _cast(path: path, mime: mime);
  }

  Future<void> _castLink() async {
    final url = _link.text.trim();
    final link = Uri.tryParse(url);
    await _cast(
      url: url,
      mime: guessMediaMime(link?.path ?? '') ?? 'video/mp4',
    );
  }

  Future<void> _cast({String? path, String? url, required String mime}) async {
    final target = _target!;
    setState(() => _busy = true);
    final r = await callEngine(
      ref,
      MediaCalls.cast,
      MediaCalls.castArgs(target.id, path: path, url: url, mime: mime),
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (r['ok'] == true) _servingFile = r['serving'] == true;
    });
  }

  Future<void> _stop() async {
    final target = _target!;
    setState(() => _busy = true);
    await callEngine(ref, MediaCalls.castStop, MediaCalls.idArgs(target.id));
    if (mounted) Navigator.of(context).pop();
  }

  static bool _isLink(String text) {
    final u = Uri.tryParse(text.trim());
    return u != null &&
        (u.scheme == 'http' || u.scheme == 'https') &&
        u.host.isNotEmpty;
  }

  @override
  Widget build(BuildContext context) {
    final target = _target;
    if (target == null) return _pickTarget(context);
    if (_servingFile != null) return _casting(context, target);
    return SheetTemplate(
      title: 'Cast to ${target.name}',
      subtitle: 'A photo, video or song from this phone, or a link',
      state: OmniLoad.flags(loading: _busy),
      children: (context) => [
        for (final (kind, icon, title) in const [
          (CastKind.photo, MediaIcons.photo, 'A photo'),
          (CastKind.video, MediaIcons.video, 'A video'),
          (CastKind.music, MediaIcons.music, 'Music'),
        ])
          OmniListRow(
            key: ValueKey('cast-pick-${kind.name}'),
            icon: icon,
            title: title,
            subtitle: 'Pick a file on this phone',
            chevron: true,
            onTap: () => _castFile(kind),
          ),
        const SizedBox(height: OmniSpace.md),
        const OmniSectionHeader('Or a link'),
        StatefulBuilder(
          builder: (context, setLinkState) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LabelledField(
                key: const ValueKey('cast-link'),
                label: 'Link to a photo, video or stream',
                hint: 'https://',
                controller: _link,
                onChanged: (_) => setLinkState(() {}),
              ),
              Row(
                children: [
                  OmniButton.ghost(
                    key: const ValueKey('cast-paste'),
                    label: 'Paste',
                    icon: MediaIcons.link,
                    expand: false,
                    onPressed: () async {
                      final text = (await Clipboard.getData(
                        Clipboard.kTextPlain,
                      ))?.text;
                      if (text != null) {
                        setLinkState(() => _link.text = text.trim());
                      }
                    },
                  ),
                  const SizedBox(width: OmniSpace.sm),
                  Expanded(
                    child: OmniButton(
                      key: const ValueKey('cast-link-play'),
                      label: 'Play link',
                      icon: MediaIcons.cast,
                      onPressed: _isLink(_link.text) ? _castLink : null,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _pickTarget(BuildContext context) {
    final targets = _targets;
    return SheetTemplate(
      title: 'Cast to',
      subtitle: 'A TV or speaker on your network',
      state: OmniLoad.flags(
        loading: targets == null && _error == null,
        error: _error,
        isEmpty: targets?.isEmpty ?? false,
        onRetry: _load,
      ),
      empty: const OmniEmptyState(
        key: ValueKey('cast-empty'),
        icon: MediaIcons.cast,
        title: 'Nothing to cast to yet',
        message:
            'Add a Chromecast, a Sonos speaker or a TV that plays links, '
            'and it shows here.',
        compact: true,
      ),
      children: (context) => [
        for (final t in targets ?? const <CastTargetView>[])
          OmniListRow(
            key: ValueKey('cast-target-${t.id}'),
            icon: t.backend == 'sonos' ? OmniIcons.speaker : OmniIcons.tv,
            title: t.name,
            subtitle: switch (t.backend) {
              'cast' => 'Chromecast',
              'sonos' => 'Sonos',
              'dlna' => 'Media player',
              _ => null,
            },
            chevron: true,
            onTap: () => setState(() => _target = t),
          ),
      ],
    );
  }

  Widget _casting(BuildContext context, CastTargetView target) => SheetTemplate(
    title: 'Casting to ${target.name}',
    primaryLabel: 'Stop casting',
    primaryKey: const ValueKey('cast-stop'),
    onPrimary: _busy ? null : _stop,
    secondaryLabel: 'Cast something else',
    onSecondary: () => setState(() => _servingFile = null),
    children: (context) => [
      if (_servingFile == true)
        Padding(
          padding: const EdgeInsets.only(bottom: OmniSpace.md),
          child: Text(
            '${target.name} can fetch this file from this phone until you '
            'stop casting',
            key: const ValueKey('cast-serving'),
            style: OmniText.captionOf(context),
          ),
        ),
      NowPlayingCard(id: target.id),
    ],
  );
}
