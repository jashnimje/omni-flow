import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../api/engine_calls.dart' show Json;
import '../../../api/media_calls.dart';
import '../../../state/providers.dart'
    show engineClientProvider, errorMessage, showMessage;
import '../../design/design.dart';
import '../media_icons.dart';
import '../now_playing_card.dart';
import 'library_calls.dart';
import 'plex_link_sheet.dart';

/// A Plex or Jellyfin server's libraries, or Kodi's: open folders, search,
/// pick the player to play on, and start an item there, with what plays
/// on that player and its controls on top. The system back goes up one
/// folder before it leaves the page.
class LibraryPage extends ConsumerStatefulWidget {
  const LibraryPage({super.key, required this.id, this.name});

  final String id;

  /// The server's name, for the title. `Library` when not given.
  final String? name;

  @override
  ConsumerState<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends ConsumerState<LibraryPage> {
  String? _backend;
  List<MediaPlayerView>? _players;
  String? _player;

  /// The folders opened, the top first.
  final _path = <MediaItemView>[];
  List<MediaItemView>? _items;
  String? _error;
  String? _errorType;
  String? _query;
  final _search = TextEditingController();

  /// Bumped on every load, so an answer to an older one is dropped.
  var _generation = 0;

  @override
  void initState() {
    super.initState();
    _loadState();
    _loadPlayers();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<Json> _call(String command, Json args) =>
      ref.read(engineClientProvider).call(command, args);

  Future<void> _loadState() async {
    final r = await _call(MediaCalls.state, MediaCalls.idArgs(widget.id));
    if (!mounted || r['ok'] != true) return;
    setState(() => _backend = MediaStateView(r).backend);
  }

  Future<void> _loadPlayers() async {
    final r = await _call(MediaCalls.players, MediaCalls.idArgs(widget.id));
    if (!mounted || r['ok'] != true) return;
    final players = MediaCalls.playersOf(r);
    setState(() {
      _players = players;
      if (_player != null && players.any((p) => p.id == _player)) return;
      final playing = players.where((p) => p.state == 'playing').toList();
      _player = players.length == 1
          ? players.single.id
          : playing.length == 1
          ? playing.single.id
          : null;
    });
  }

  Future<void> _load() async {
    final generation = ++_generation;
    setState(() {
      _items = null;
      _error = null;
      _errorType = null;
    });
    final r = await _call(
      MediaCalls.browse,
      MediaCalls.browseArgs(
        widget.id,
        parent: _query == null ? _path.lastOrNull?.id : null,
        query: _query,
      ),
    );
    if (!mounted || generation != _generation) return;
    setState(() {
      if (r['ok'] == true) {
        _items = MediaCalls.itemsOf(r);
      } else {
        _error = errorMessage(r);
        _errorType = LibraryCalls.errorType(r);
      }
    });
  }

  void _open(MediaItemView folder) {
    _path.add(folder);
    _clearSearch(reload: false);
    _load();
  }

  void _up() {
    if (_query != null) {
      _clearSearch();
      return;
    }
    _path.removeLast();
    _load();
  }

  void _clearSearch({bool reload = true}) {
    _search.clear();
    if (_query == null) return;
    _query = null;
    if (reload) _load();
  }

  void _searchFor(String text) {
    final query = text.trim();
    if (query.isEmpty) {
      _clearSearch();
      return;
    }
    _query = query;
    _load();
  }

  Future<void> _choosePlayer() async {
    await _loadPlayers();
    if (!mounted) return;
    final players = _players ?? const <MediaPlayerView>[];
    final picked = await showPickerSheet<String>(
      context,
      title: 'Play on',
      subtitle: players.isEmpty
          ? 'Open ${_brand ?? 'the app'} on a TV or phone and it shows here'
          : null,
      selected: _player,
      sections: [
        PickerSection([
          for (final p in players)
            PickerItem(
              key: ValueKey('library-player-${p.id}'),
              value: p.id,
              title: p.name,
              subtitle: _playerWords(p),
              icon: OmniIcons.tv,
            ),
        ]),
      ],
    );
    if (picked != null && mounted) setState(() => _player = picked);
  }

  Future<void> _play(MediaItemView item) async {
    if (_player == null && (_players?.length ?? 0) != 1) {
      await _choosePlayer();
      if (_player == null || !mounted) return;
    }
    final r = await _call(
      MediaCalls.play,
      MediaCalls.playArgs(widget.id, item.id, player: _player),
    );
    if (!mounted) return;
    if (r['ok'] == true) {
      showMessage('Playing ${item.title} on ${_playerName ?? 'the player'}');
    } else {
      showMessage(errorMessage(r));
    }
  }

  Future<void> _link() async {
    if (await linkPlex(context, widget.id) && mounted) {
      showMessage('Plex account linked');
      await _loadPlayers();
      await _load();
    }
  }

  String? get _brand => switch (_backend) {
    'plex' => 'Plex',
    'jellyfin' => 'Jellyfin',
    'kodi' => 'Kodi',
    _ => null,
  };

  String? get _playerName =>
      _players?.where((p) => p.id == _player).firstOrNull?.name;

  static String? _playerWords(MediaPlayerView p) {
    final state = switch (p.state) {
      'playing' => 'Playing',
      'paused' => 'Paused',
      'idle' => 'Nothing playing',
      _ => null,
    };
    final parts = [?p.product, ?state];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  static IconData _icon(MediaItemView item) => switch (item.kind) {
    'movie' || 'video' || 'episode' => MediaIcons.video,
    'show' || 'season' => OmniIcons.tv,
    'track' || 'album' || 'artist' => MediaIcons.music,
    'playlist' => MediaIcons.playlist,
    'photo' => MediaIcons.photo,
    _ => MediaIcons.folder,
  };

  static String? _itemWords(MediaItemView item) {
    final ms = item.durationMs;
    final length = ms == null || ms <= 0 ? null : _length(ms);
    final subtitle = item.subtitle == item.title ? null : item.subtitle;
    final parts = [?subtitle, ?length];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  static String _length(int ms) {
    final minutes = (ms / 60000).round();
    if (minutes < 1) return '${(ms / 1000).round()} s';
    if (minutes < 60) return '$minutes min';
    final h = minutes ~/ 60;
    final m = minutes % 60;
    return m == 0 ? '$h h' : '$h h $m min';
  }

  Widget? _art(MediaItemView item) {
    final url = item.artUrl;
    final uri = url == null ? null : Uri.tryParse(url);
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
      return null;
    }
    final palette = OmniPalette.of(context);
    final fallback = Container(
      width: 40,
      height: 40,
      color: palette.raised,
      alignment: Alignment.center,
      child: Icon(_icon(item), color: palette.muted, size: 22),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(OmniRadii.iconBox),
      child: Image.network(
        url!,
        width: 40,
        height: 40,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => fallback,
      ),
    );
  }

  Widget _row(MediaItemView item) {
    final both = item.playable && item.browsable;
    return OmniListRow(
      key: ValueKey('library-item-${item.id}'),
      icon: _icon(item),
      leading: _art(item),
      title: item.title,
      subtitle: _itemWords(item),
      chevron: item.browsable && !both,
      value: item.playable && !item.browsable ? 'Play' : null,
      semanticLabel: item.browsable
          ? 'Open ${item.title}'
          : item.playable
          ? 'Play ${item.title}'
          : item.title,
      trailing: both
          ? OmniIconAction(
              key: ValueKey('library-play-${item.id}'),
              icon: MediaIcons.play,
              label: 'Play ${item.title}',
              onPressed: () => _play(item),
            )
          : null,
      enabled: item.browsable || item.playable,
      onTap: item.browsable
          ? () => _open(item)
          : item.playable
          ? () => _play(item)
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final folder = _path.lastOrNull;
    final players = _players;
    final heading = _query != null
        ? 'Results for "$_query"'
        : folder?.title ?? 'Everything';
    final needsLink = _backend == 'plex' && _errorType == 'needs_user';
    return PopScope(
      canPop: _path.isEmpty && _query == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _up();
      },
      child: ListPage(
        key: const ValueKey('library-page'),
        title: widget.name ?? 'Library',
        search: TextField(
          key: const ValueKey('library-search'),
          controller: _search,
          textInputAction: TextInputAction.search,
          onSubmitted: _searchFor,
          decoration: InputDecoration(
            prefixIcon: Icon(
              OmniIcons.search,
              color: OmniPalette.of(context).muted,
            ),
            hintText: 'Search ${_brand ?? 'the library'}',
            suffixIcon: _query == null
                ? null
                : IconButton(
                    key: const ValueKey('library-search-clear'),
                    icon: const Icon(OmniIcons.close),
                    tooltip: 'Clear the search',
                    onPressed: _clearSearch,
                  ),
          ),
        ),
        state: OmniLoad.flags(
          loading: items == null && _error == null,
          error: needsLink ? null : _error,
          onRetry: _load,
        ),
        children: (context) => [
          const OmniSectionHeader('Play on'),
          OmniListRow(
            key: const ValueKey('library-player'),
            icon: OmniIcons.tv,
            title: _playerName ?? 'Choose a player',
            subtitle: players == null
                ? null
                : players.isEmpty
                ? 'No player is open. Open ${_brand ?? 'the app'} on a TV or '
                      'phone'
                : _player == null
                ? '${players.length} players open'
                : _playerWords(players.firstWhere((p) => p.id == _player)),
            chevron: true,
            onTap: _choosePlayer,
          ),
          if (_player != null) ...[
            const SizedBox(height: OmniSpace.sm),
            NowPlayingCard(
              key: ValueKey('library-now-playing-$_player'),
              id: widget.id,
              player: _player,
            ),
          ],
          OmniSectionHeader(
            heading,
            actionLabel: _path.isNotEmpty || _query != null ? 'Up' : null,
            onAction: _path.isNotEmpty || _query != null ? _up : null,
          ),
          for (final item in items ?? const <MediaItemView>[]) _row(item),
          if (needsLink)
            OmniEmptyState(
              key: const ValueKey('library-needs-link'),
              icon: OmniIcons.permissions,
              title: 'Not linked yet',
              message:
                  'Sign in to Plex once and OmniFlow keeps the key Plex '
                  'gives it on this phone.',
              action: OmniButton(
                key: const ValueKey('library-link'),
                label: 'Link Plex account',
                onPressed: _link,
                expand: false,
              ),
            )
          else if (items != null && items.isEmpty)
            OmniEmptyState(
              key: const ValueKey('library-empty'),
              icon: _query == null ? MediaIcons.folder : OmniIcons.search,
              title: _query == null ? 'Nothing here' : 'Nothing matches',
              message: _query == null
                  ? 'This folder holds nothing OmniFlow can show.'
                  : 'Try other words.',
              compact: _query != null,
            ),
        ],
      ),
    );
  }
}
