import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../api/media_calls.dart';
import '../../api/sonos_calls.dart';
import '../../state/providers.dart'
    show callEngine, engineClientProvider, errorMessage, showMessage;
import '../automations/form_parts.dart' show LabelledField;
import '../design/design.dart';
import 'cast_sheet.dart' show CastHands, CastKind, PhoneCastHands;
import 'media_icons.dart';
import 'now_playing_card.dart';

/// One Sonos speaker: what plays, its group (join another or leave), its
/// favourites and playlists, and announcements of a sound file or typed
/// words that put back what was playing.
class SonosPage extends ConsumerStatefulWidget {
  const SonosPage({
    super.key,
    required this.id,
    this.hands = const PhoneCastHands(),
  });

  final String id;

  /// Picks the sound file to announce.
  final CastHands hands;

  @override
  ConsumerState<SonosPage> createState() => _SonosPageState();
}

class _SonosPageState extends ConsumerState<SonosPage> {
  SonosGroupsView? _groups;
  String? _groupsError;
  List<MediaItemView>? _favourites;
  List<MediaItemView>? _playlists;
  final _words = TextEditingController();
  double _announceVolume = 30;
  var _announcing = false;

  @override
  void initState() {
    super.initState();
    _loadGroups();
    _loadLists();
  }

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  Future<void> _loadGroups() async {
    final r = await ref
        .read(engineClientProvider)
        .call(SonosCalls.groups, SonosCalls.idArgs(widget.id));
    if (!mounted) return;
    setState(() {
      if (r['ok'] == true) {
        _groups = SonosCalls.groupsOf(r);
        _groupsError = null;
      } else {
        _groupsError = errorMessage(r);
      }
    });
  }

  Future<void> _loadLists() async {
    final client = ref.read(engineClientProvider);
    Future<List<MediaItemView>> list(String parent) async {
      final r = await client.call(
        MediaCalls.browse,
        MediaCalls.browseArgs(widget.id, parent: parent),
      );
      return r['ok'] == true ? MediaCalls.itemsOf(r) : const [];
    }

    final favourites = await list('FV:2');
    final playlists = await list('SQ:');
    if (!mounted) return;
    setState(() {
      _favourites = favourites;
      _playlists = playlists;
    });
  }

  String get _name {
    for (final g in _groups?.groups ?? const <SonosGroupView>[]) {
      for (final m in g.members) {
        if (m.thing == widget.id) return m.name;
      }
    }
    return widget.id;
  }

  Future<void> _join() async {
    final groups = _groups;
    if (groups == null) return;
    final mine = groups.mine?.id;
    final choices = [
      for (final g in groups.groups)
        if (g.id != mine)
          if (g.members.where((m) => m.thing != null).firstOrNull
              case final member?)
            PickerItem(
              key: ValueKey('sonos-join-${g.id}'),
              value: member.thing!,
              title: g.members.map((m) => m.name).join(', '),
              icon: MediaIcons.group,
            ),
    ];
    if (choices.isEmpty) {
      showMessage('No other group has a speaker added to OmniFlow');
      return;
    }
    final to = await showPickerSheet<String>(
      context,
      title: 'Play with',
      subtitle: '$_name joins the group you pick',
      sections: [PickerSection(choices)],
    );
    if (to == null) return;
    final r = await callEngine(
      ref,
      SonosCalls.join,
      SonosCalls.joinArgs(widget.id, to),
    );
    if (r['ok'] == true) await _loadGroups();
  }

  Future<void> _leave() async {
    final r = await callEngine(
      ref,
      SonosCalls.leave,
      SonosCalls.idArgs(widget.id),
    );
    if (r['ok'] == true) await _loadGroups();
  }

  Future<void> _play(MediaItemView item) =>
      callEngine(ref, MediaCalls.play, MediaCalls.playArgs(widget.id, item.id));

  Future<void> _announce({String? path, String? speech}) async {
    setState(() => _announcing = true);
    final r = await callEngine(
      ref,
      SonosCalls.announce,
      SonosCalls.announceArgs(
        widget.id,
        path: path,
        speech: speech,
        volume: _announceVolume.round(),
      ),
    );
    if (!mounted) return;
    setState(() => _announcing = false);
    if (r['ok'] == true && speech != null) _words.clear();
  }

  Future<void> _announceFile() async {
    final path = await widget.hands.pickFile(CastKind.music);
    if (path != null) await _announce(path: path);
  }

  @override
  Widget build(BuildContext context) {
    final groups = _groups;
    final mine = groups?.mine;
    final together = mine != null && mine.members.length > 1;
    return DetailPage(
      title: _name,
      banners: [
        if (_announcing)
          const OmniBanner.info(
            'Playing the announcement. What was playing comes back after it',
            key: ValueKey('sonos-announcing'),
          ),
      ],
      hero: NowPlayingCard(id: widget.id),
      children: (context) => [
        const OmniSectionHeader('Group'),
        if (_groupsError case final error?)
          OmniBanner.error(
            error,
            actionLabel: 'Try again',
            onAction: _loadGroups,
          )
        else if (groups == null)
          const SizedBox(height: OmniSpace.row)
        else ...[
          OmniListRow(
            key: const ValueKey('sonos-group'),
            icon: MediaIcons.group,
            title: together
                ? mine.members.map((m) => m.name).join(', ')
                : 'Plays on its own',
            subtitle: together
                ? 'Playing together, led by '
                      '${mine.members.where((m) => m.coordinator).firstOrNull?.name ?? mine.name}'
                : null,
            subtitleLines: 2,
          ),
          const SizedBox(height: OmniSpace.sm),
          Row(
            children: [
              Expanded(
                child: OmniButton.ghost(
                  key: const ValueKey('sonos-join'),
                  label: 'Join a group',
                  icon: MediaIcons.group,
                  onPressed: _join,
                ),
              ),
              if (together) ...[
                const SizedBox(width: OmniSpace.sm),
                Expanded(
                  child: OmniButton.ghost(
                    key: const ValueKey('sonos-leave'),
                    label: 'Leave the group',
                    onPressed: _leave,
                  ),
                ),
              ],
            ],
          ),
        ],
        const SizedBox(height: OmniSpace.md),
        ..._list(
          'Favourites',
          _favourites,
          MediaIcons.favourite,
          'No Sonos favourites yet. Add them in the Sonos app.',
        ),
        const SizedBox(height: OmniSpace.md),
        ..._list(
          'Playlists',
          _playlists,
          MediaIcons.playlist,
          'No saved Sonos playlists.',
        ),
        const SizedBox(height: OmniSpace.md),
        const OmniSectionHeader('Announce'),
        Text(
          'Plays on the whole group, then puts back what was playing.',
          style: OmniText.captionOf(context),
        ),
        const SizedBox(height: OmniSpace.sm),
        OmniLabelledSlider(
          key: const ValueKey('sonos-announce-volume'),
          label: 'Announcement volume',
          value: _announceVolume,
          step: 1,
          onChangeEnd: (v) => setState(() => _announceVolume = v),
        ),
        const SizedBox(height: OmniSpace.sm),
        StatefulBuilder(
          builder: (context, setWordsState) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LabelledField(
                key: const ValueKey('sonos-words'),
                label: 'Words to say',
                hint: 'Dinner is ready',
                controller: _words,
                onChanged: (_) => setWordsState(() {}),
              ),
              OmniButton(
                key: const ValueKey('sonos-say'),
                label: 'Say it',
                icon: MediaIcons.announce,
                onPressed: _announcing || _words.text.trim().isEmpty
                    ? null
                    : () => _announce(speech: _words.text.trim()),
              ),
            ],
          ),
        ),
        const SizedBox(height: OmniSpace.sm),
        OmniButton.ghost(
          key: const ValueKey('sonos-announce-file'),
          label: 'Play a sound file',
          icon: MediaIcons.music,
          onPressed: _announcing ? null : _announceFile,
        ),
      ],
    );
  }

  List<Widget> _list(
    String title,
    List<MediaItemView>? items,
    IconData icon,
    String empty,
  ) => [
    OmniSectionHeader(title),
    if (items == null)
      const SizedBox(height: OmniSpace.row)
    else if (items.isEmpty)
      Text(empty, style: OmniText.captionOf(context))
    else
      for (final item in items)
        OmniListRow(
          key: ValueKey('sonos-item-${item.id}'),
          icon: item.kind == 'radio' ? OmniIcons.speaker : icon,
          title: item.title,
          subtitle: item.subtitle,
          trailing: const Icon(MediaIcons.play),
          onTap: () => _play(item),
        ),
  ];
}
