import '../media_backend.dart';
import 'upnp_client.dart' show parseUpnpTime;
import 'upnp_xml.dart';

/// DIDL-Lite, the metadata UPnP renderers and media servers exchange: what
/// a track or a photo is called, its class, its link and its artwork.
/// Shapes from the UPnP ContentDirectory:4 spec, section 2.8, and the
/// Sonos extensions (`r:resMD`, `r:streamContent`) as SoCo reads them
/// (github.com/SoCo/SoCo, `soco/data_structures.py`).
const _didlOpen =
    '<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" '
    'xmlns:dc="http://purl.org/dc/elements/1.1/" '
    'xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/" '
    'xmlns:r="urn:schemas-rinconnetworks-com:metadata-1-0/" '
    'xmlns:dlna="urn:schemas-dlna-org:metadata-1-0/">';

/// The UPnP class of a photo, a video or a song.
String upnpClassFor(String mime) => mime.startsWith('image/')
    ? 'object.item.imageItem.photo'
    : mime.startsWith('video/')
    ? 'object.item.videoItem'
    : 'object.item.audioItem.musicTrack';

/// The DIDL-Lite for one item at [media]'s link. Every value is escaped;
/// the caller's SOAP request escapes the whole document once more.
String didlFor(CastMedia media) {
  final title = media.title?.trim();
  final name = title == null || title.isEmpty
      ? (media.url.pathSegments.lastOrNull ?? 'Media')
      : title;
  final art = media.artUrl;
  return '$_didlOpen'
      '<item id="omniflow" parentID="-1" restricted="1">'
      '<dc:title>${escapeXml(name)}</dc:title>'
      '<upnp:class>${upnpClassFor(media.mime)}</upnp:class>'
      '${art == null ? '' : '<upnp:albumArtURI>${escapeXml(art)}</upnp:albumArtURI>'}'
      '<res protocolInfo="http-get:*:${escapeXml(media.mime)}:*">'
      '${escapeXml(media.url.toString())}</res>'
      '</item></DIDL-Lite>';
}

/// One item or container of a DIDL-Lite document.
class DidlEntry {
  const DidlEntry({
    required this.id,
    required this.container,
    this.parentId,
    this.title,
    this.creator,
    this.album,
    this.artUri,
    this.upnpClass,
    this.res,
    this.protocolInfo,
    this.durationMs,
    this.resMd,
    this.streamContent,
    this.description,
  });

  final String id;

  /// A container (a folder, a playlist) rather than an item.
  final bool container;
  final String? parentId;
  final String? title;
  final String? creator;
  final String? album;

  /// As the device wrote it, which may be relative to the device.
  final String? artUri;
  final String? upnpClass;
  final String? res;
  final String? protocolInfo;
  final int? durationMs;

  /// The metadata a Sonos favourite plays with.
  final String? resMd;

  /// What a radio stream says plays now ("Artist - Title").
  final String? streamContent;

  /// `r:description`, the service a Sonos favourite comes from.
  final String? description;
}

/// Every item and container of [didl], items after containers, in order.
List<DidlEntry> parseDidl(String didl) => [
  for (final c in xmlElements(didl, 'container')) _entry(c, container: true),
  for (final i in xmlElements(didl, 'item')) _entry(i, container: false),
];

DidlEntry _entry(XmlElement e, {required bool container}) {
  final res = e.children('res').firstOrNull;
  String? nonEmpty(String? s) => s == null || s.trim().isEmpty ? null : s;
  return DidlEntry(
    id: e['id'] ?? '',
    container: container,
    parentId: e['parentID'],
    title: nonEmpty(e.child('title')),
    creator: nonEmpty(e.child('creator') ?? e.child('albumArtist')),
    album: nonEmpty(e.child('album')),
    artUri: nonEmpty(e.child('albumArtURI')),
    upnpClass: nonEmpty(e.child('class')),
    res: res == null ? null : nonEmpty(xmlText(res.inner)),
    protocolInfo: res?['protocolInfo'],
    durationMs: parseUpnpTime(res?['duration']),
    resMd: nonEmpty(e.child('resMD')),
    streamContent: nonEmpty(e.child('streamContent')),
    description: nonEmpty(e.child('description')),
  );
}
