import 'dart:async';

import '../../manifest/driver_manifest.dart';
import '../lan_media_server.dart' show redactHostedLinks;
import '../media_backend.dart';
import '../upnp/didl.dart';
import '../upnp/dlna_backend.dart' show absoluteArtUrl;
import '../upnp/upnp_client.dart';
import '../upnp/upnp_xml.dart' show escapeXml;
import 'sonos_speaker.dart';

/// The Sonos driver this backend serves.
const sonosDriverId = 'sonos_upnp';

/// The favourites and the saved playlists, the two lists browse shows.
const sonosFavourites = 'FV:2';
const sonosPlaylists = 'SQ:';

final _itemId = RegExp(r'^(FV:2/\d{1,6}|SQ:\d{1,6})$');

/// Links that are a list of tracks rather than one stream, so they play
/// through the queue (SoCo `play_uri` and `add_to_queue` treat them so).
const _queuedSchemes = [
  'x-rincon-cpcontainer:',
  'x-rincon-playlist:',
  'file:///jffs/settings/savedqueues.rsq',
];

/// A speaker and the coordinator of its group, which playback goes
/// through: on a grouped speaker, transport actions and what plays belong
/// to the coordinator, while volume stays the speaker's own.
class SonosPair {
  const SonosPair(this.speaker, this.coordinator, this.group);

  final SonosSpeaker speaker;
  final SonosSpeaker coordinator;
  final SonosGroup? group;

  bool get leads =>
      speaker.host == coordinator.host && speaker.port == coordinator.port;
}

/// Sonos speakers over their local UPnP services on port 1400: now
/// playing with artwork, transport keys and seek on the group's
/// coordinator, the speaker's volume, and its favourites and playlists.
class SonosBackend implements MediaBackend {
  SonosBackend({
    UpnpClient? client,
    this.topologyFor = const Duration(seconds: 3),
  }) : client = client ?? UpnpClient();

  final UpnpClient client;

  /// How long a read of the groups is reused.
  final Duration topologyFor;
  final _topology = <String, (DateTime, List<SonosGroup>)>{};

  @override
  String get name => 'sonos';

  @override
  bool serves(DriverManifest manifest) => manifest.id == sonosDriverId;

  @override
  Set<MediaFeature> features(MediaTarget target) => const {
    MediaFeature.nowPlaying,
    MediaFeature.control,
    MediaFeature.seek,
    MediaFeature.volume,
    MediaFeature.playUrl,
    MediaFeature.browse,
    MediaFeature.playItem,
  };

  SonosSpeaker speakerOf(MediaTarget target) => SonosSpeaker(
    client,
    target.host,
    port: target.port ?? sonosPort,
    uuid: sonosUuidOf(target),
  );

  /// The groups as [speaker] sees them, reused for [topologyFor].
  Future<List<SonosGroup>> groups(
    SonosSpeaker speaker, {
    bool fresh = false,
  }) async {
    final key = '${speaker.host}:${speaker.port}';
    final kept = _topology[key];
    if (!fresh &&
        kept != null &&
        DateTime.now().difference(kept.$1) < topologyFor) {
      return kept.$2;
    }
    final groups = await speaker.groups();
    _topology[key] = (DateTime.now(), groups);
    return groups;
  }

  /// Forgets the groups read, after a join or a leave.
  void groupsChanged() => _topology.clear();

  /// [target] and its group's coordinator.
  Future<SonosPair> pair(MediaTarget target) async {
    final speaker = speakerOf(target);
    final groups = await this.groups(speaker);
    final uuid = speaker.uuid;
    final group = groups
        .where(
          (g) => uuid != null
              ? g.member(uuid) != null
              : g.members.any((m) => m.host == speaker.host),
        )
        .firstOrNull;
    final me =
        uuid ??
        group?.members.where((m) => m.host == speaker.host).firstOrNull?.uuid;
    final leader = group?.leader;
    if (group == null || leader == null || leader.uuid == me) {
      final self = me == speaker.uuid
          ? speaker
          : SonosSpeaker(client, speaker.host, port: speaker.port, uuid: me);
      return SonosPair(self, self, group);
    }
    final host =
        leader.host ??
        (throw MediaFailedException(
          '${target.name} plays with ${leader.name}, whose address is not on '
          'the home network',
        ));
    return SonosPair(
      SonosSpeaker(client, speaker.host, port: speaker.port, uuid: me),
      SonosSpeaker(
        client,
        host,
        port: leader.port ?? sonosPort,
        uuid: leader.uuid,
      ),
      group,
    );
  }

  @override
  Future<NowPlaying> nowPlaying(MediaTarget target, {String? player}) async {
    final p = await pair(target);
    final av = p.coordinator.renderer;
    final state = await av.transportState();
    final position = await av.position();
    final volume = await p.speaker.renderer.volume();
    final muted = await p.speaker.renderer.muted();
    final meta = position.metadata;
    final base = p.coordinator.base;
    final stream = meta?.streamContent;
    final uri = position.uri;
    return NowPlaying(
      state: upnpPlaybackState(state),
      title: stream ?? meta?.title,
      artist: stream == null ? meta?.creator : null,
      album: meta?.album,
      artUrl: absoluteArtUrl(meta?.artUri, base),
      positionMs: position.positionMs,
      durationMs: position.durationMs,
      volume: volume,
      muted: muted,
      source: uri == null || uri.isEmpty ? null : redactHostedLinks(uri),
    );
  }

  @override
  Future<void> control(
    MediaTarget target,
    MediaAction action, {
    int? positionMs,
    String? player,
  }) async {
    final av = (await pair(target)).coordinator.renderer;
    switch (action) {
      case MediaAction.play:
        await av.play();
      case MediaAction.pause:
        await av.pause();
      case MediaAction.toggle:
        if (await av.transportState() == 'PLAYING') {
          await av.pause();
        } else {
          await av.play();
        }
      case MediaAction.stop:
        await av.stop();
      case MediaAction.next:
        await av.next();
      case MediaAction.previous:
        await av.previous();
      case MediaAction.seek:
        await av.seekTo(positionMs ?? 0);
    }
  }

  @override
  Future<void> volume(
    MediaTarget target, {
    int? level,
    bool? muted,
    String? player,
  }) async {
    final rc = speakerOf(target).renderer;
    if (level != null) await rc.setVolume(level);
    if (muted != null) await rc.setMute(muted);
  }

  /// The file a phone serves is fetched by whichever speaker plays it, and
  /// it is served to the one address the cast names. So a link plays on a
  /// speaker that leads its group, and a grouped speaker is refused with
  /// the name of the one to cast to.
  @override
  Future<void> playUrl(MediaTarget target, CastMedia media) async {
    if (!media.isAudio) {
      throw MediaUnsupportedException('${target.name} plays sound only');
    }
    final p = await pair(target);
    if (!p.leads) {
      throw MediaUnsupportedException(
        '${target.name} plays with ${p.group?.leader?.name ?? 'another speaker'}. '
        'Cast to that speaker, or take ${target.name} out of the group first',
      );
    }
    await p.coordinator.renderer.setUri(
      media.url.toString(),
      metadata: didlFor(media),
    );
    await p.coordinator.renderer.play();
  }

  @override
  Future<List<MediaItem>> browse(
    MediaTarget target, {
    String? parent,
    String? query,
  }) async {
    if (parent == null && query == null) {
      return const [
        MediaItem(
          id: sonosFavourites,
          title: 'Sonos favourites',
          kind: 'folder',
          browsable: true,
        ),
        MediaItem(
          id: sonosPlaylists,
          title: 'Sonos playlists',
          kind: 'folder',
          browsable: true,
        ),
      ];
    }
    if (parent != null &&
        parent != sonosFavourites &&
        parent != sonosPlaylists) {
      throw MediaUnsupportedException(
        'a Sonos speaker lists $sonosFavourites (favourites) or '
        '$sonosPlaylists (playlists)',
      );
    }
    final speaker = speakerOf(target);
    final lists = parent == null ? [sonosFavourites, sonosPlaylists] : [parent];
    final items = <MediaItem>[];
    for (final list in lists) {
      for (final e in await speaker.browse(list)) {
        if (!_itemId.hasMatch(e.id)) continue;
        final title = e.title ?? e.id;
        if (query != null &&
            !title.toLowerCase().contains(query.toLowerCase())) {
          continue;
        }
        items.add(
          MediaItem(
            id: e.id,
            title: title,
            kind: list == sonosPlaylists
                ? 'playlist'
                : _isRadio(e.res)
                ? 'radio'
                : 'favourite',
            subtitle: e.description ?? e.creator,
            artUrl: absoluteArtUrl(e.artUri, speaker.base),
            playable: true,
          ),
        );
      }
    }
    return items;
  }

  static bool _isRadio(String? res) =>
      res != null &&
      (res.startsWith('x-sonosapi-stream:') ||
          res.startsWith('x-sonosapi-radio:') ||
          res.startsWith('x-rincon-mp3radio:') ||
          res.startsWith('aac:') ||
          res.startsWith('hls-radio:'));

  /// A favourite plays with its own link and metadata, unless it is a list
  /// of tracks; a playlist and such a favourite replace the queue and play
  /// it from the first track.
  @override
  Future<void> playItem(
    MediaTarget target,
    String item, {
    String? player,
  }) async {
    if (!_itemId.hasMatch(item)) {
      throw MediaUnsupportedException(
        '$item is not a Sonos favourite or playlist id',
      );
    }
    final p = await pair(target);
    final entry = (await p.speaker.browse(item, metadata: true)).firstOrNull;
    final res = entry?.res;
    if (entry == null || res == null) {
      throw MediaFailedException('${target.name} has no $item to play');
    }
    final coordinator = p.coordinator;
    final metadata = entry.resMd ?? _containerDidl(entry);
    final queued =
        item.startsWith(sonosPlaylists) ||
        _queuedSchemes.any(res.startsWith) ||
        (entry.resMd?.contains('object.container') ?? false);
    if (!queued) {
      await coordinator.renderer.setUri(res, metadata: metadata);
      await coordinator.renderer.play();
      return;
    }
    await coordinator.clearQueue();
    await coordinator.addToQueue(res, metadata);
    await coordinator.playQueue();
    await coordinator.renderer.seekTrack(1);
    await coordinator.renderer.play();
  }

  static String _containerDidl(DidlEntry e) =>
      '<DIDL-Lite xmlns:dc="http://purl.org/dc/elements/1.1/" '
      'xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/" '
      'xmlns:r="urn:schemas-rinconnetworks-com:metadata-1-0/" '
      'xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/">'
      '<item id="${escapeXml(e.id)}" parentID="${escapeXml(e.parentId ?? '')}" '
      'restricted="true"><dc:title>${escapeXml(e.title ?? '')}</dc:title>'
      '<upnp:class>${escapeXml(e.upnpClass ?? 'object.container.playlistContainer')}'
      '</upnp:class></item></DIDL-Lite>';

  @override
  Future<List<MediaPlayer>> players(MediaTarget target) async =>
      throw MediaUnsupportedException('${target.name} is a player itself');

  @override
  Future<void> close() async => _topology.clear();
}

/// The `RINCON_...` id of a Sonos thing: its stable id, from the SSDP USN.
String? sonosUuidOf(MediaTarget target) {
  final id = target.device.stableId;
  return id != null && id.startsWith('RINCON_') ? id : null;
}
