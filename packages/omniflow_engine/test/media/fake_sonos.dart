import 'fake_upnp.dart';

/// A Sonos speaker on loopback: the [FakeRenderer] AVTransport and
/// RenderingControl, plus the Sonos services in the shapes SoCo reads
/// (github.com/SoCo/SoCo: `soco/core.py` for ZoneGroupTopology
/// `GetZoneGroupState` and the queue actions, `soco/music_library.py` and
/// `soco/data_structures.py` for ContentDirectory `Browse` of `FV:2` and
/// `SQ:` with `r:resMD`).
class FakeSonos {
  FakeSonos._(this.device, this.uuid, this.name) {
    device.extra.addAll({
      'GetZoneGroupState': (_) => {'ZoneGroupState': topology()},
      'Browse': _browse,
      'RemoveAllTracksFromQueue': (_) {
        queue.clear();
        return {};
      },
      'AddURIToQueue': (args) {
        queue.add(args['EnqueuedURI']!);
        return {
          'FirstTrackNumberEnqueued': '1',
          'NumTracksAdded': '1',
          'NewQueueLength': '${queue.length}',
        };
      },
      'BecomeCoordinatorOfStandaloneGroup': (_) => {},
    });
  }

  static Future<FakeSonos> start(String uuid, String name) async =>
      FakeSonos._(await FakeRenderer.start(udn: 'uuid:$uuid'), uuid, name);

  final FakeRenderer device;
  final String uuid;
  final String name;
  int get port => device.port;

  final queue = <String>[];

  /// The whole household's topology, the same from every speaker.
  late String Function() topology;

  /// Favourites and playlists as Browse lists them.
  List<String> favourites = [];
  List<String> playlists = [];

  Future<void> close() => device.close();

  Map<String, String> _browse(Map<String, String> args) {
    final id = args['ObjectID']!;
    final all = [...favourites, ...playlists];
    final List<String> items;
    if (args['BrowseFlag'] == 'BrowseMetadata') {
      items = [
        for (final i in all)
          if (i.contains('id="$id"')) i,
      ];
    } else if (id == 'FV:2') {
      items = favourites;
    } else if (id == 'SQ:') {
      items = playlists;
    } else {
      items = const [];
    }
    return {
      'Result': didl(items.join()),
      'NumberReturned': '${items.length}',
      'TotalMatches': '${items.length}',
      'UpdateID': '1',
    };
  }
}

const _didlNs =
    'xmlns:dc="http://purl.org/dc/elements/1.1/" '
    'xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/" '
    'xmlns:r="urn:schemas-rinconnetworks-com:metadata-1-0/" '
    'xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/"';

String didl(String inner) => '<DIDL-Lite $_didlNs>$inner</DIDL-Lite>';

/// A favourite as Sonos lists it: its link in `res` and what it plays with
/// in `r:resMD`, escaped.
String favourite(
  String id,
  String title, {
  required String res,
  required String resMd,
  String art = '/getaa?s=1&u=x-sonos-spotify',
}) =>
    '<item id="$id" parentID="FV:2" restricted="false">'
    '<dc:title>${escape(title)}</dc:title>'
    '<upnp:class>object.itemobject.item.sonos-favorite</upnp:class>'
    '<r:ordinal>1</r:ordinal>'
    '<res protocolInfo="x-rincon-cpcontainer:*:*:*">${escape(res)}</res>'
    '<upnp:albumArtURI>${escape(art)}</upnp:albumArtURI>'
    '<r:type>instantPlay</r:type>'
    '<r:description>Radio station</r:description>'
    '<r:resMD>${escape(resMd)}</r:resMD>'
    '</item>';

/// A saved Sonos playlist.
String playlist(String id, String title) =>
    '<container id="$id" parentID="SQ:" restricted="true">'
    '<dc:title>${escape(title)}</dc:title>'
    '<upnp:class>object.container.playlistContainer</upnp:class>'
    '<res protocolInfo="file:*:audio/mpegurl:*">'
    'file:///jffs/settings/savedqueues.rsq#${id.substring(3)}</res>'
    '</container>';

/// `GetZoneGroupState` in the S2 shape, every member at 127.0.0.1.
String zoneGroups(
  List<(String coordinator, List<(FakeSonos speaker, bool invisible)>)> groups,
) =>
    '<ZoneGroupState><ZoneGroups>'
    '${groups.map((g) => '<ZoneGroup Coordinator="${g.$1}" ID="${g.$1}:7">${g.$2.map((m) => '<ZoneGroupMember UUID="${m.$1.uuid}" Location="http://127.0.0.1:${m.$1.port}/xml/device_description.xml" ZoneName="${m.$1.name}" Icon="" Configuration="1" SoftwareVersion="78.1-51030" Invisible="${m.$2 ? 1 : 0}" IsZoneBridge="0"/>').join()}</ZoneGroup>').join()}'
    '</ZoneGroups><VanishedDevices></VanishedDevices></ZoneGroupState>';
