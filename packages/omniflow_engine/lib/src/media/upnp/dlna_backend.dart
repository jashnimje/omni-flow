import 'dart:io';

import '../../devices/channels.dart';
import '../../devices/discovery/ssdp_discovery.dart';
import '../../manifest/driver_manifest.dart';
import '../../storage/secret_store.dart';
import '../../template/template_renderer.dart';
import '../../transports/udp_transport.dart' show TransportTimeoutException;
import '../lan_media_server.dart' show redactHostedLinks;
import '../media_backend.dart';
import '../media_channel.dart';
import 'didl.dart';
import 'upnp_client.dart';
import 'upnp_renderer.dart';

/// The search target of every UPnP media renderer.
const mediaRendererTarget = 'urn:schemas-upnp-org:device:MediaRenderer:1';

/// Finds where the description of a renderer is: a URL whose path and port
/// are used on the device's own address. Null when it does not answer.
typedef DescriptionLocator = Future<Uri?> Function(MediaTarget target);

/// A UPnP or DLNA media renderer (a TV, a speaker, a receiver), driven
/// through the AVTransport and RenderingControl addresses its device
/// description lists.
///
/// SSDP gives the description's address in `LOCATION`, but a thing keeps
/// only its host, port and USN. So the description is found again when the
/// renderer is first used, by an M-SEARCH for the thing's own `uuid:` (any
/// UPnP device answers a search for its UDN), then for every renderer at
/// that address, and kept in memory. A `description` setting (a path such
/// as `/dmr.xml`, or a URL) skips the search.
class DlnaBackend implements MediaBackend {
  DlnaBackend({UpnpClient? client, DescriptionLocator? locate})
    : _client = client ?? UpnpClient(),
      _locate = locate ?? ssdpDescriptionLocator(SsdpDiscovery());

  final UpnpClient _client;
  final DescriptionLocator _locate;
  final _renderers = <String, (String, Uri, UpnpRenderer)>{};

  @override
  String get name => 'dlna';

  @override
  bool serves(DriverManifest manifest) =>
      manifest.transport.type == TransportType.dlna;

  @override
  Set<MediaFeature> features(MediaTarget target) {
    final known = _renderers[target.id];
    return {
      MediaFeature.nowPlaying,
      MediaFeature.control,
      MediaFeature.seek,
      MediaFeature.playUrl,
      if (known == null || known.$3.rendering != null) MediaFeature.volume,
    };
  }

  /// The renderer for [target], from its description.
  Future<UpnpRenderer> renderer(MediaTarget target) async {
    final known = _renderers[target.id];
    if (known != null && known.$1 == target.host) return known.$3;
    final location =
        _fromSetting(target) ??
        await _locate(target) ??
        (throw MediaFailedException(
          '${target.name} did not answer a search on the network. Check it '
          'is on, or set its description address',
        ));
    final url = location.replace(
      scheme: 'http',
      host: target.host,
      port: location.hasPort ? location.port : (target.port ?? 80),
    );
    final description = UpnpDescription.parse(
      await _client.get(url),
      url,
      host: target.host,
    );
    final transport =
        description.service('AVTransport') ??
        (throw MediaUnsupportedException(
          '${target.name} is not a media renderer: it has no AVTransport',
        ));
    final renderer = UpnpRenderer(
      _client,
      transport: transport,
      rendering: description.service('RenderingControl'),
    );
    _renderers[target.id] = (target.host, url, renderer);
    return renderer;
  }

  Uri? _fromSetting(MediaTarget target) {
    final value = target.setting('description');
    if (value is! String || value.isEmpty) return null;
    final parsed = Uri.tryParse(value);
    if (parsed == null) return null;
    return parsed.hasScheme ? parsed : Uri(path: parsed.path);
  }

  /// Runs [work], forgetting the renderer when it cannot be reached, so the
  /// next call finds it again (it may have a new address or port).
  Future<T> _with<T>(
    MediaTarget target,
    Future<T> Function(UpnpRenderer r) work,
  ) async {
    final r = await renderer(target);
    try {
      return await work(r);
    } on SocketException {
      _renderers.remove(target.id);
      rethrow;
    } on TransportTimeoutException {
      _renderers.remove(target.id);
      rethrow;
    }
  }

  @override
  Future<NowPlaying> nowPlaying(MediaTarget target, {String? player}) =>
      _with(target, (r) async {
        final state = await r.transportState();
        final position = await r.position();
        int? volume;
        bool? muted;
        if (r.rendering != null) {
          try {
            volume = await r.volume();
            muted = await r.muted();
          } on UpnpFaultException {
            // Some renderers leave volume to the TV's own remote.
          }
        }
        final meta = position.metadata;
        final uri = position.uri;
        return NowPlaying(
          state: upnpPlaybackState(state),
          title: meta?.title,
          artist: meta?.creator,
          album: meta?.album,
          artUrl: absoluteArtUrl(
            meta?.artUri,
            _renderers[target.id]?.$2 ??
                Uri(scheme: 'http', host: target.host, port: target.port ?? 80),
          ),
          positionMs: position.positionMs,
          durationMs: position.durationMs,
          volume: volume,
          muted: muted,
          source: uri == null || uri.isEmpty ? null : redactHostedLinks(uri),
        );
      });

  @override
  Future<void> control(
    MediaTarget target,
    MediaAction action, {
    int? positionMs,
    String? player,
  }) => _with(target, (r) async {
    switch (action) {
      case MediaAction.play:
        await r.play();
      case MediaAction.pause:
        await r.pause();
      case MediaAction.toggle:
        if (await r.transportState() == 'PLAYING') {
          await r.pause();
        } else {
          await r.play();
        }
      case MediaAction.stop:
        await r.stop();
      case MediaAction.next:
        await r.next();
      case MediaAction.previous:
        await r.previous();
      case MediaAction.seek:
        await r.seekTo(positionMs ?? 0);
    }
  });

  @override
  Future<void> volume(
    MediaTarget target, {
    int? level,
    bool? muted,
    String? player,
  }) => _with(target, (r) async {
    if (r.rendering == null) {
      throw MediaUnsupportedException('${target.name} has no volume control');
    }
    if (level != null) await r.setVolume(level);
    if (muted != null) await r.setMute(muted);
  });

  @override
  Future<void> playUrl(MediaTarget target, CastMedia media) =>
      _with(target, (r) async {
        try {
          // A renderer that is playing often refuses a new link until it
          // stops.
          await r.stop();
        } on UpnpFaultException {
          // Nothing was playing.
        }
        await r.setUri(media.url.toString(), metadata: didlFor(media));
        await r.play();
      });

  @override
  Future<List<MediaItem>> browse(
    MediaTarget target, {
    String? parent,
    String? query,
  }) async => throw MediaUnsupportedException(
    '${target.name} plays what it is sent and holds no library',
  );

  @override
  Future<void> playItem(
    MediaTarget target,
    String item, {
    String? player,
  }) async => throw MediaUnsupportedException(
    '${target.name} plays what it is sent and holds no library',
  );

  @override
  Future<List<MediaPlayer>> players(MediaTarget target) async =>
      throw MediaUnsupportedException('${target.name} is a player itself');

  @override
  Future<void> close() async => _renderers.clear();
}

/// An album art link a renderer or speaker reports, made absolute against
/// [base], the device's own address, when it is a path. Only `http` and
/// `https` links are kept.
String? absoluteArtUrl(String? art, Uri base) {
  if (art == null || art.isEmpty) return null;
  final parsed = Uri.tryParse(art);
  if (parsed == null) return null;
  final absolute = parsed.hasScheme ? parsed : base.resolveUri(parsed);
  if (absolute.scheme != 'http' && absolute.scheme != 'https') return null;
  return redactHostedLinks(absolute.toString());
}

/// Finds a renderer's description by SSDP: first a search for its own
/// UDN, then for every media renderer, taking only an answer from the
/// thing's address.
DescriptionLocator ssdpDescriptionLocator(SsdpDiscovery ssdp) =>
    (target) async {
      final usn = target.device.stableId;
      final searches = [
        if (usn != null && RegExp(r'^[A-Za-z0-9:._-]{1,120}$').hasMatch(usn))
          'uuid:$usn',
        mediaRendererTarget,
      ];
      for (final st in searches) {
        final List<SsdpReply> replies;
        try {
          replies = await ssdp.discover(
            st,
            window: const Duration(milliseconds: 1500),
          );
        } on SocketException {
          return null;
        }
        for (final r in replies) {
          if (r.host != target.host) continue;
          final location = Uri.tryParse(r.headers['location'] ?? '');
          if (location != null && location.scheme == 'http') return location;
        }
      }
      return null;
    };

/// The channel for `dlna` drivers, so rules can drive a renderer. A
/// command renders to `{op: play|pause|stop|next|previous|volume|mute|state,
/// level?, value?}`: `volume` takes `level` (or `value`) 0 to 100, `mute`
/// takes `value` true or false, and `state` answers `{state, title?,
/// artist?, positionMs?, durationMs?, volume?, muted?}` for a state poll.
class DlnaChannel implements DriverChannel {
  DlnaChannel(
    this._backend,
    this._secrets, {
    this._renderer = const TemplateRenderer(),
  });

  final MediaBackend _backend;
  final SecretStore _secrets;
  final TemplateRenderer _renderer;

  @override
  Future<ChannelReply> send(ChannelRequest request) async {
    final target = MediaTarget(request.device, request.manifest, _secrets);
    final rendered = _renderer.render(request.command, request.context);
    return mediaChannelSend(_backend, target, rendered);
  }
}
