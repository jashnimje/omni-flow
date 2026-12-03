import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../../api/api_error.dart';
import '../../api/command_args.dart';
import '../../api/engine_core.dart';
import '../../storage/database.dart' show DriftDeviceStore;
import '../../transports/udp_transport.dart' show TransportTimeoutException;
import '../media_backend.dart';
import '../media_commands.dart' show isPrivateAddress;
import '../upnp/didl.dart';
import '../upnp/upnp_renderer.dart';
import 'sonos_backend.dart';
import 'speech_files.dart';

/// Finds the things the Sonos commands act on.
abstract interface class MediaThings {
  /// The thing [id], or `not_found`.
  Future<MediaTarget> target(String id);

  /// Every thing whose driver is known.
  Future<List<MediaTarget>> all();
}

/// [MediaThings] from the engine's device store.
class EngineMediaThings implements MediaThings {
  EngineMediaThings(this._core);

  final EngineCore _core;

  @override
  Future<MediaTarget> target(String id) async {
    final device = await _core.device(id);
    final manifest =
        _core.registry[device.driverId] ??
        (throw ApiError('not_found', 'no driver ${device.driverId}'));
    return MediaTarget(device, manifest, _core.secrets);
  }

  @override
  Future<List<MediaTarget>> all() async => [
    for (final d in await DriftDeviceStore(_core.db).all())
      if (_core.registry[d.driverId] case final m?)
        MediaTarget(d, m, _core.secrets),
  ];
}

/// The longest announcement text.
const announceMaxText = 500;

/// How long an announcement with no known length may play.
const announceDefaultCap = Duration(seconds: 60);

/// The `sonos.*` commands: the groups the speakers play in, joining and
/// leaving a group, and announcements that put back what was playing.
class SonosCommands {
  SonosCommands(
    this._things,
    this._backend, {
    this.host,
    this.speech,
    this.pollEvery = const Duration(milliseconds: 500),
    this.startWithin = const Duration(seconds: 15),
    this.capWithoutLength = announceDefaultCap,
  });

  final MediaThings _things;
  final SonosBackend _backend;

  /// Serves a clip file to the speaker that plays it. Null where the
  /// engine cannot serve files, which leaves announcements to links.
  final MediaHost? host;

  /// Speaks typed words to a file. Null where this machine has no speech.
  final SpeechFiles? speech;

  /// How often an announcement checks whether its clip has ended.
  final Duration pollEvery;

  /// How long a clip may take to start before the announcement gives up.
  final Duration startWithin;

  /// How long a clip of no known length may play.
  final Duration capWithoutLength;

  /// One announcement at a time per group, so two cannot snapshot each
  /// other's clip.
  final _announcing = <String, Future<void>>{};

  Map<String, CommandHandler> get commands => {
    'sonos.groups': groups,
    'sonos.join': join,
    'sonos.leave': leave,
    'sonos.announce': announce,
  };

  Future<MediaTarget> _speaker(Map<String, Object?> args, String key) async {
    final target = await _things.target(stringArg(args, key));
    if (!_backend.serves(target.manifest)) {
      throw ApiError('invalid', '${target.name} is not a Sonos speaker');
    }
    return target;
  }

  Future<T> _run<T>(MediaTarget target, Future<T> Function() work) async {
    try {
      return await work();
    } on MediaUnsupportedException catch (e) {
      throw ApiError('invalid', e.message);
    } on MediaFailedException catch (e) {
      throw ApiError('unavailable', e.message);
    } on TransportTimeoutException {
      throw ApiError('timeout', '${target.name} did not answer');
    } on SocketException catch (e) {
      throw ApiError(
        'timeout',
        '${target.name} could not be reached '
            '(${e.osError?.message ?? e.message})',
      );
    }
  }

  /// `{id}`: `{id, group, groups: [{id, coordinator, members: [{uuid,
  /// name, host?, thing?, coordinator}]}]}`, read from that speaker. A
  /// member is matched to a thing by its RINCON id; `group` is the id of
  /// the one [id] is in.
  Future<Map<String, Object?>> groups(Map<String, Object?> args) async {
    final target = await _speaker(args, 'id');
    final groups = await _run(
      target,
      () => _backend.groups(_backend.speakerOf(target), fresh: true),
    );
    final things = <String, String>{
      for (final t in await _things.all())
        if (_backend.serves(t.manifest)) ?sonosUuidOf(t): t.id,
    };
    final mine = sonosUuidOf(target);
    String? inGroup;
    final out = <Map<String, Object?>>[];
    for (final g in groups) {
      final members = [
        for (final m in g.members)
          if (!m.invisible) m,
      ];
      if (members.isEmpty) continue;
      if (members.any(
        (m) => m.uuid == mine || (mine == null && m.host == target.host),
      )) {
        inGroup = g.id;
      }
      out.add({
        'id': g.id,
        'coordinator': g.coordinator,
        'name': g.leader?.name ?? members.first.name,
        'members': [
          for (final m in members)
            {
              'uuid': m.uuid,
              'name': m.name,
              'host': ?m.host,
              'thing': ?things[m.uuid],
              'coordinator': m.uuid == g.coordinator,
            },
        ],
      });
    }
    return {'id': target.id, 'group': ?inGroup, 'groups': out};
  }

  /// `{id, to}`: [id] plays with the group thing [to] is in.
  Future<Map<String, Object?>> join(Map<String, Object?> args) async {
    final speaker = await _speaker(args, 'id');
    final to = await _speaker(args, 'to');
    if (speaker.id == to.id) {
      throw ApiError('invalid', 'a speaker cannot join itself');
    }
    final coordinator = await _run(to, () async {
      final p = await _backend.pair(to);
      return p.coordinator.uuid ??
          (throw MediaFailedException('${to.name} did not say its Sonos id'));
    });
    if (coordinator == sonosUuidOf(speaker)) {
      throw ApiError('invalid', '${speaker.name} already leads that group');
    }
    await _run(
      speaker,
      () => _backend.speakerOf(speaker).joinGroup(coordinator),
    );
    _backend.groupsChanged();
    return {'id': speaker.id, 'to': to.id, 'coordinator': coordinator};
  }

  /// `{id}`: [id] leaves its group and plays on its own.
  Future<Map<String, Object?>> leave(Map<String, Object?> args) async {
    final speaker = await _speaker(args, 'id');
    await _run(speaker, () => _backend.speakerOf(speaker).leaveGroup());
    _backend.groupsChanged();
    return {'id': speaker.id, 'left': true};
  }

  /// `{id, path? | url? | speech?, volume?}`: plays a clip on [id]'s group
  /// and puts back what was playing. The clip is a file on this machine
  /// (served to the group's coordinator alone), a link, or typed words.
  /// What plays on the coordinator is saved first (its link and metadata,
  /// the track and position in a queue, whether it played) with the
  /// speaker's volume and mute, the clip plays at `volume`, and once it
  /// stops, or after its length (60 s when that is not known), all of it
  /// is put back. Play is pressed again only when it was playing.
  Future<Map<String, Object?>> announce(Map<String, Object?> args) async {
    final target = await _speaker(args, 'id');
    final path = optStringArg(args, 'path');
    final url = optStringArg(args, 'url');
    final words = optStringArg(args, 'speech');
    final given = [?path, ?url, ?words];
    if (given.length != 1) {
      throw ApiError('invalid', 'give one of path, url or speech');
    }
    final volume = optIntArg(args, 'volume');
    if (volume != null && (volume < 0 || volume > 100)) {
      throw ApiError('invalid', 'volume is 0 to 100');
    }
    if (words != null &&
        (words.trim().isEmpty || words.length > announceMaxText)) {
      throw ApiError('invalid', 'speech is 1 to $announceMaxText characters');
    }
    final pair = await _run(target, () => _backend.pair(target));
    final key = '${pair.coordinator.host}:${pair.coordinator.port}';
    for (
      var running = _announcing[key];
      running != null;
      running = _announcing[key]
    ) {
      await running;
    }
    final done = Completer<void>();
    _announcing[key] = done.future;
    try {
      return await _announce(target, pair, path, url, words, volume);
    } finally {
      _announcing.remove(key);
      done.complete();
    }
  }

  Future<Map<String, Object?>> _announce(
    MediaTarget target,
    SonosPair pair,
    String? path,
    String? url,
    String? words,
    int? volume,
  ) async {
    File? spoken;
    HostedMedia? hosted;
    try {
      final Uri link;
      final String mime;
      int? lengthMs;
      if (url != null) {
        final parsed = Uri.tryParse(url);
        if (parsed == null ||
            !(parsed.scheme == 'http' || parsed.scheme == 'https') ||
            parsed.host.isEmpty) {
          throw ApiError('invalid', 'url must be an http or https link');
        }
        link = parsed;
        mime = clipMime(parsed.path) ?? 'audio/mpeg';
      } else {
        final File file;
        if (words != null) {
          final speaker =
              speech ??
              (throw ApiError('unavailable', 'this device has no speech'));
          spoken =
              await speaker.synthesize(words) ??
              (throw ApiError('unavailable', 'the words could not be spoken'));
          file = spoken;
          mime = 'audio/wav';
          lengthMs = wavDurationMs(
            Uint8List.fromList(await file.readAsBytes()),
          );
        } else {
          file = File(path!);
          if (!await file.exists()) {
            throw ApiError('not_found', 'no file at $path');
          }
          mime =
              clipMime(file.path) ??
              (throw ApiError(
                'invalid',
                'a clip is an mp3, wav, m4a, aac, flac or ogg file',
              ));
          if (mime == 'audio/wav') {
            lengthMs = wavDurationMs(
              Uint8List.fromList(await file.readAsBytes()),
            );
          }
        }
        final server =
            host ??
            (throw ApiError(
              'unavailable',
              'this engine cannot serve files to a speaker',
            ));
        final client =
            InternetAddress.tryParse(pair.coordinator.host) ??
            (throw ApiError('invalid', 'the speaker has no address'));
        if (!isPrivateAddress(client)) {
          throw ApiError('invalid', 'the speaker is not on the home network');
        }
        final served = await _run(
          target,
          () => server.serve(
            file: file,
            mime: mime,
            client: client,
            ttl: const Duration(minutes: 10),
          ),
        );
        hosted = served;
        link = served.url;
      }
      return await _run(
        target,
        () => _playAndRestore(target, pair, link, mime, lengthMs, volume),
      );
    } finally {
      if (hosted != null) await host?.revoke(hosted.id);
      if (spoken != null) {
        try {
          await spoken.parent.delete(recursive: true);
        } on FileSystemException {
          // Left in the temp folder, which the system clears.
        }
      }
    }
  }

  Future<Map<String, Object?>> _playAndRestore(
    MediaTarget target,
    SonosPair pair,
    Uri link,
    String mime,
    int? lengthMs,
    int? volume,
  ) async {
    final av = pair.coordinator.renderer;
    final rc = pair.speaker.renderer;
    final snapshot = await SonosSnapshot.take(av, rc);
    final started = DateTime.now();
    var ended = _End.capped;
    try {
      if (volume != null) await rc.setVolume(volume);
      if (volume != null && snapshot.muted == true) await rc.setMute(false);
      final clip = link.toString();
      await av.setUri(
        clip,
        metadata: didlFor(
          CastMedia(url: link, mime: mime, title: 'Announcement'),
        ),
      );
      await av.play();
      ended = await _waitForEnd(av, clip, lengthMs);
    } finally {
      await snapshot.restore(
        av,
        rc,
        uri: ended != _End.replaced,
        levels: volume != null,
      );
    }
    return {
      'id': target.id,
      'played': ended != _End.neverStarted,
      'restored': ended != _End.replaced,
      'ms': DateTime.now().difference(started).inMilliseconds,
    };
  }

  /// Waits until the clip stops, another link replaces it, or it runs
  /// past its length.
  Future<_End> _waitForEnd(UpnpRenderer av, String clip, int? lengthMs) async {
    var cap = lengthMs == null
        ? capWithoutLength
        : Duration(milliseconds: lengthMs) + const Duration(seconds: 3);
    final start = DateTime.now();
    var playing = false;
    while (true) {
      await Future<void>.delayed(pollEvery);
      final elapsed = DateTime.now().difference(start);
      final state = await av.transportState();
      if (state == 'PLAYING' || state == 'TRANSITIONING') playing = true;
      if (playing) {
        final position = await av.position();
        if (position.uri != null &&
            position.uri!.isNotEmpty &&
            position.uri != clip) {
          return _End.replaced;
        }
        final duration = position.durationMs;
        if (lengthMs == null && duration != null && duration > 0) {
          cap = Duration(milliseconds: duration) + const Duration(seconds: 3);
        }
        if (state != 'PLAYING' && state != 'TRANSITIONING') return _End.stopped;
      } else if (elapsed > startWithin) {
        return _End.neverStarted;
      }
      if (elapsed > cap) return _End.capped;
    }
  }
}

enum _End { stopped, capped, replaced, neverStarted }

/// What plays on a group before an announcement: enough to put it back.
class SonosSnapshot {
  const SonosSnapshot({
    required this.uri,
    required this.metadata,
    required this.state,
    this.track,
    this.positionMs,
    this.volume,
    this.muted,
  });

  final String uri;
  final String metadata;

  /// `PLAYING`, `PAUSED_PLAYBACK`, `STOPPED` ...
  final String state;
  final int? track;
  final int? positionMs;

  /// The announcing speaker's own volume and mute.
  final int? volume;
  final bool? muted;

  bool get isQueue => uri.startsWith('x-rincon-queue:');

  static Future<SonosSnapshot> take(UpnpRenderer av, UpnpRenderer rc) async {
    final media = await av.media();
    final position = await av.position();
    final state = await av.transportState();
    return SonosSnapshot(
      uri: media.uri ?? '',
      metadata: media.metadata ?? '',
      state: state,
      track: position.track,
      positionMs: position.positionMs,
      volume: await rc.volume(),
      muted: await rc.muted(),
    );
  }

  /// Puts it back: with [levels] the volume and mute, then with [uri] the
  /// link and its metadata, the track and position for a queue, and play
  /// when it was playing.
  Future<void> restore(
    UpnpRenderer av,
    UpnpRenderer rc, {
    bool uri = true,
    bool levels = true,
  }) async {
    if (levels && volume != null) await rc.setVolume(volume!);
    if (levels && muted != null) await rc.setMute(muted!);
    if (!uri) return;
    if (this.uri.isEmpty) {
      await av.stop();
      return;
    }
    await av.setUri(this.uri, metadata: metadata);
    if (isQueue) {
      if (track case final t? when t > 0) await av.seekTrack(t);
      if (positionMs case final p? when p > 0) await av.seekTo(p);
    }
    if (state == 'PLAYING' || state == 'TRANSITIONING') await av.play();
  }
}

/// The audio type of a clip file by its extension, or null.
String? clipMime(String path) {
  final dot = path.lastIndexOf('.');
  if (dot < 0) return null;
  return switch (path.substring(dot + 1).toLowerCase()) {
    'mp3' => 'audio/mpeg',
    'wav' => 'audio/wav',
    'm4a' || 'mp4' => 'audio/mp4',
    'aac' => 'audio/aac',
    'flac' => 'audio/flac',
    'ogg' => 'audio/ogg',
    _ => null,
  };
}
