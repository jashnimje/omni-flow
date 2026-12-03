import 'didl.dart';
import 'upnp_client.dart';

/// What `GetPositionInfo` answers.
class UpnpPosition {
  const UpnpPosition({
    this.track,
    this.positionMs,
    this.durationMs,
    this.uri,
    this.metadata,
  });

  /// The track number in the queue, from 1, when there is one.
  final int? track;
  final int? positionMs;
  final int? durationMs;
  final String? uri;

  /// The track's DIDL-Lite entry, when the device sent one.
  final DidlEntry? metadata;
}

/// What `GetMediaInfo` answers: what is loaded.
class UpnpMedia {
  const UpnpMedia({this.uri, this.metadata, this.tracks});

  final String? uri;

  /// As the device sent it, raw DIDL-Lite, for putting back later.
  final String? metadata;
  final int? tracks;
}

/// The AVTransport and RenderingControl actions of one UPnP renderer
/// (UPnP AV Architecture, AVTransport:1 and RenderingControl:1), always on
/// instance 0 and the Master channel.
class UpnpRenderer {
  UpnpRenderer(this._client, {required this.transport, this.rendering});

  final UpnpClient _client;
  final UpnpService transport;
  final UpnpService? rendering;

  Future<Map<String, String>> _av(
    String action, [
    Map<String, Object?> args = const {},
  ]) => _client.call(transport.control, transport.type, action, {
    'InstanceID': 0,
    ...args,
  });

  Future<Map<String, String>> _rc(
    String action, [
    Map<String, Object?> args = const {},
  ]) {
    final rc = rendering;
    if (rc == null) {
      throw UpnpFaultException(action, 401, 'no RenderingControl service');
    }
    return _client.call(rc.control, rc.type, action, {
      'InstanceID': 0,
      'Channel': 'Master',
      ...args,
    });
  }

  Future<void> setUri(String uri, {String metadata = ''}) => _av(
    'SetAVTransportURI',
    {'CurrentURI': uri, 'CurrentURIMetaData': metadata},
  );

  Future<void> play() => _av('Play', {'Speed': 1});

  Future<void> pause() => _av('Pause');

  Future<void> stop() => _av('Stop');

  Future<void> next() => _av('Next');

  Future<void> previous() => _av('Previous');

  /// Seeks to [ms] into the current track.
  Future<void> seekTo(int ms) =>
      _av('Seek', {'Unit': 'REL_TIME', 'Target': upnpTime(ms)});

  /// Starts track [number] (from 1) of the queue.
  Future<void> seekTrack(int number) =>
      _av('Seek', {'Unit': 'TRACK_NR', 'Target': number});

  /// `PLAYING`, `PAUSED_PLAYBACK`, `STOPPED`, `TRANSITIONING` or
  /// `NO_MEDIA_PRESENT`.
  Future<String> transportState() async =>
      (await _av('GetTransportInfo'))['CurrentTransportState'] ?? '';

  Future<UpnpPosition> position() async {
    final r = await _av('GetPositionInfo');
    final meta = r['TrackMetaData'];
    final entries = meta == null || !meta.contains('<')
        ? const <DidlEntry>[]
        : parseDidl(meta);
    return UpnpPosition(
      track: int.tryParse(r['Track'] ?? ''),
      positionMs: parseUpnpTime(r['RelTime']),
      durationMs: parseUpnpTime(r['TrackDuration']),
      uri: r['TrackURI'],
      metadata: entries.firstOrNull,
    );
  }

  Future<UpnpMedia> media() async {
    final r = await _av('GetMediaInfo');
    return UpnpMedia(
      uri: r['CurrentURI'],
      metadata: r['CurrentURIMetaData'],
      tracks: int.tryParse(r['NrTracks'] ?? ''),
    );
  }

  /// 0 to 100.
  Future<int?> volume() async =>
      int.tryParse((await _rc('GetVolume'))['CurrentVolume'] ?? '');

  Future<void> setVolume(int level) =>
      _rc('SetVolume', {'DesiredVolume': level.clamp(0, 100)});

  Future<bool?> muted() async =>
      switch ((await _rc('GetMute'))['CurrentMute']) {
        '1' || 'true' => true,
        '0' || 'false' => false,
        _ => null,
      };

  Future<void> setMute(bool muted) => _rc('SetMute', {'DesiredMute': muted});
}
