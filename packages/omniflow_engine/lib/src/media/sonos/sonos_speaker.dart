import 'dart:io';

import '../media_commands.dart' show isPrivateAddress;
import '../upnp/didl.dart';
import '../upnp/upnp_client.dart';
import '../upnp/upnp_renderer.dart';
import '../upnp/upnp_xml.dart';

/// The Sonos services on port 1400, at the fixed control paths every Sonos
/// speaker uses (as SoCo, github.com/SoCo/SoCo `soco/services.py`, and the
/// speakers' own `/xml/device_description.xml` list them).
const sonosPort = 1400;
const zoneGroupTopologyService =
    'urn:schemas-upnp-org:service:ZoneGroupTopology:1';
const _avTransportPath = '/MediaRenderer/AVTransport/Control';
const _renderingPath = '/MediaRenderer/RenderingControl/Control';
const _contentPath = '/MediaServer/ContentDirectory/Control';
const _topologyPath = '/ZoneGroupTopology/Control';

/// One speaker of a group, as the zone topology names it.
class SonosMember {
  const SonosMember({
    required this.uuid,
    required this.name,
    this.host,
    this.port,
    this.invisible = false,
  });

  /// `RINCON_...`, the id its SSDP USN carries.
  final String uuid;
  final String name;

  /// From its `Location`, when that is a home network address.
  final String? host;
  final int? port;

  /// A sub or a surround that plays as part of another speaker.
  final bool invisible;
}

/// One group of speakers playing together, led by its coordinator.
class SonosGroup {
  const SonosGroup({
    required this.id,
    required this.coordinator,
    required this.members,
  });

  final String id;

  /// The uuid of the speaker the group's playback goes through.
  final String coordinator;
  final List<SonosMember> members;

  SonosMember? member(String uuid) =>
      members.where((m) => m.uuid == uuid).firstOrNull;

  SonosMember? get leader => member(coordinator);
}

/// Reads `GetZoneGroupState`'s `ZoneGroupState`: S1 sends `<ZoneGroups>`
/// alone, S2 wraps it in `<ZoneGroupState>`. A member's address is kept
/// only when its `Location` names a home network address.
List<SonosGroup> parseZoneGroups(String state) => [
  for (final g in xmlElements(state, 'ZoneGroup'))
    SonosGroup(
      id: g['ID'] ?? '',
      coordinator: g['Coordinator'] ?? '',
      members: [
        for (final m in g.children('ZoneGroupMember'))
          if (m['UUID'] case final String uuid when uuid.isNotEmpty)
            _member(uuid, m),
      ],
    ),
];

SonosMember _member(String uuid, XmlElement m) {
  final location = Uri.tryParse(m['Location'] ?? '');
  final address = location == null
      ? null
      : InternetAddress.tryParse(location.host);
  final local = address != null && isPrivateAddress(address);
  return SonosMember(
    uuid: uuid,
    name: m['ZoneName'] ?? uuid,
    host: local ? location!.host : null,
    port: local && location!.hasPort ? location.port : null,
    invisible: m['Invisible'] == '1',
  );
}

/// One Sonos speaker at [host]:[port].
class SonosSpeaker {
  SonosSpeaker(this._client, this.host, {this.port = sonosPort, this.uuid});

  final UpnpClient _client;
  final String host;
  final int port;

  /// Its `RINCON_...` id, when known.
  final String? uuid;

  Uri _at(String path) =>
      Uri(scheme: 'http', host: host, port: port, path: path);

  /// The speaker's address, for making its relative artwork links whole.
  Uri get base => Uri(scheme: 'http', host: host, port: port);

  late final renderer = UpnpRenderer(
    _client,
    transport: UpnpService(avTransportService, _at(_avTransportPath)),
    rendering: UpnpService(renderingControlService, _at(_renderingPath)),
  );

  Future<List<SonosGroup>> groups() async {
    final r = await _client.call(
      _at(_topologyPath),
      zoneGroupTopologyService,
      'GetZoneGroupState',
    );
    return parseZoneGroups(r['ZoneGroupState'] ?? '');
  }

  /// The children of [objectId] (`FV:2` favourites, `SQ:` playlists), or
  /// with [metadata] the object itself.
  Future<List<DidlEntry>> browse(
    String objectId, {
    bool metadata = false,
    int count = 100,
  }) async {
    final r = await _client.call(
      _at(_contentPath),
      contentDirectoryService,
      'Browse',
      {
        'ObjectID': objectId,
        'BrowseFlag': metadata ? 'BrowseMetadata' : 'BrowseDirectChildren',
        'Filter': '*',
        'StartingIndex': 0,
        'RequestedCount': count,
        'SortCriteria': '',
      },
    );
    final result = r['Result'] ?? '';
    return result.contains('<') ? parseDidl(result) : const [];
  }

  Future<Map<String, String>> _av(
    String action, [
    Map<String, Object?> args = const {},
  ]) => _client.call(_at(_avTransportPath), avTransportService, action, {
    'InstanceID': 0,
    ...args,
  });

  Future<void> clearQueue() => _av('RemoveAllTracksFromQueue');

  Future<void> addToQueue(String uri, String metadata) => _av('AddURIToQueue', {
    'EnqueuedURI': uri,
    'EnqueuedURIMetaData': metadata,
    'DesiredFirstTrackNumberEnqueued': 0,
    'EnqueueAsNext': 0,
  });

  /// Takes this speaker out of its group to play on its own.
  Future<void> leaveGroup() => _av('BecomeCoordinatorOfStandaloneGroup');

  /// Makes this speaker play with the group [coordinator] leads.
  Future<void> joinGroup(String coordinator) =>
      renderer.setUri('x-rincon:$coordinator');

  /// Plays this speaker's own queue.
  Future<void> playQueue() async {
    final id = uuid ?? (throw StateError('the speaker id is not known'));
    await renderer.setUri('x-rincon-queue:$id#0');
  }
}
