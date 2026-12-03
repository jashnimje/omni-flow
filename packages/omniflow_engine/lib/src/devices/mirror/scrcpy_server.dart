import 'dart:io';
import 'dart:typed_data';

import 'package:pointycastle/digests/sha256.dart';

import '../../api/api_error.dart';

/// The scrcpy server the mirror runs on the TV, from the official release
/// (https://github.com/Genymobile/scrcpy/releases/tag/v5.0.1, asset
/// `scrcpy-server-v5.0.1`), Apache-2.0. The SHA-256 is the one the release
/// publishes in SHA256SUMS.txt and as the asset digest:
/// 764eb6f79811d5211fe9df341120882ba9994c7a61b897d7bf3fb662e53bc536.
///
/// The server checks that the version it is started with is its own, so
/// the version, the file and its hash change together.
const scrcpyServerVersion = '5.0.1';
const scrcpyServerFileName = 'scrcpy-server-v$scrcpyServerVersion';
const scrcpyServerSize = 733930;
const scrcpyServerSha256 =
    '764eb6f79811d5211fe9df341120882ba9994c7a61b897d7bf3fb662e53bc536';

/// Where the server goes on the TV. `/data/local/tmp` is the folder the
/// shell user may write and run from. `cleanup=true` has the server delete
/// it once it started, so nothing stays there after a session.
const scrcpyServerRemotePath =
    '/data/local/tmp/omniflow-scrcpy-server-v$scrcpyServerVersion.jar';

/// What the start line prints first, so the engine learns the server's pid.
const scrcpyPidMarker = 'omniflow-mirror-pid=';

/// The picture limits a mirror session asks the server for.
class MirrorOptions {
  const MirrorOptions({
    this.maxSize = defaultMaxSize,
    this.maxFps = defaultMaxFps,
    this.bitRate = defaultBitRate,
  });

  /// The longer side, in pixels. A phone decodes 1280 at 30 fps with room
  /// to spare, and a 4K TV screen scaled to it stays readable.
  static const defaultMaxSize = 1280;
  static const defaultMaxFps = 30;
  static const defaultBitRate = 4000000;

  static const minSize = 240;
  static const maxSizeLimit = 4096;
  static const maxFpsLimit = 120;
  static const minBitRate = 100000;
  static const maxBitRate = 50000000;

  final int maxSize;
  final int maxFps;
  final int bitRate;

  /// The options in a `tv.mirror.start` request, each a whole number in its
  /// range, so every word of the start line is a validated number.
  static MirrorOptions parse(Map<String, Object?> args) => MirrorOptions(
    maxSize: _intIn(args, 'maxSize', minSize, maxSizeLimit, defaultMaxSize),
    maxFps: _intIn(args, 'maxFps', 1, maxFpsLimit, defaultMaxFps),
    bitRate: _intIn(args, 'bitRate', minBitRate, maxBitRate, defaultBitRate),
  );

  static int _intIn(
    Map<String, Object?> args,
    String key,
    int low,
    int high,
    int fallback,
  ) {
    final value = args[key];
    if (value == null) return fallback;
    if (value is! int || value < low || value > high) {
      throw ApiError('invalid', '$key is a whole number from $low to $high');
    }
    return value;
  }

  Map<String, Object?> toJson() => {
    'maxSize': maxSize,
    'maxFps': maxFps,
    'bitRate': bitRate,
  };
}

/// The abstract socket the server listens on for session [scid]. A random
/// id per session keeps it apart from another scrcpy on the same TV.
String scrcpySocketName(int scid) =>
    'scrcpy_${scid.toRadixString(16).padLeft(8, '0')}';

/// The `exec:` line that starts the server for session [scid].
///
/// Every word is fixed text or a number checked by [MirrorOptions.parse],
/// so nothing a caller types reaches the TV's shell. `exec` replaces the
/// shell, so the pid printed first is the server's own. The options are the
/// ones scrcpy's `Options.parse` reads in 5.0.1, in order: one video socket
/// that the engine connects to (`tunnel_forward`), no audio and no control
/// socket, and `raw_stream`, which leaves out the device name, the codec
/// header and the per-packet header. `send_frame_meta` then puts the
/// per-packet header back: the video stays plain H.264 Annex B, and the
/// header says where each picture ends and which packet is SPS and PPS.
String scrcpyStartLine(int scid, MirrorOptions options) {
  if (scid < 0 || scid > 0x7fffffff) {
    throw ArgumentError.value(scid, 'scid', 'is a 31-bit number');
  }
  final id = scid.toRadixString(16).padLeft(8, '0');
  return [
    'echo $scrcpyPidMarker\$\$',
    'export CLASSPATH=$scrcpyServerRemotePath',
    'exec app_process / com.genymobile.scrcpy.Server $scrcpyServerVersion '
        'scid=$id log_level=info video=true audio=false control=false '
        'tunnel_forward=true cleanup=true raw_stream=true send_frame_meta=true '
        'video_codec=h264 '
        'max_size=${options.maxSize} max_fps=${options.maxFps} '
        'video_bit_rate=${options.bitRate}',
  ].join('; ');
}

/// Stops the server [pid] of session [scid], and only that process: a pid
/// the TV gave to something else since does not carry the session id.
String scrcpyStopLine(int pid, int scid) {
  if (pid <= 1) throw ArgumentError.value(pid, 'pid');
  final id = scid.toRadixString(16).padLeft(8, '0');
  return 'grep -q scid=$id /proc/$pid/cmdline 2>/dev/null && kill $pid';
}

/// The hex SHA-256 of [bytes].
String sha256Hex(Uint8List bytes) {
  final digest = SHA256Digest().process(bytes);
  return [for (final b in digest) b.toRadixString(16).padLeft(2, '0')].join();
}

/// The server file in [home], copied there from [offered] first when it is
/// given. A file that is not the pinned release is refused, so a wrong or
/// changed file never reaches a TV.
Future<File> scrcpyServerIn(Directory home, {String? offered}) async {
  final kept = File('${home.path}/$scrcpyServerFileName');
  if (offered != null) {
    final source = File(offered);
    if (!await source.exists()) {
      throw ApiError('not_found', 'there is no file $offered');
    }
    final bytes = await _pinned(source, offered);
    // Written beside it, then renamed, so a half-written copy never counts.
    final part = File('${kept.path}.part');
    await part.writeAsBytes(bytes, flush: true);
    await part.rename(kept.path);
    return kept;
  }
  if (!await kept.exists()) {
    throw ApiError(
      'unavailable',
      'the mirror server is not installed. The app carries it. On a '
          'computer pass --server with $scrcpyServerFileName from the scrcpy '
          '$scrcpyServerVersion release',
    );
  }
  await _pinned(kept, kept.path);
  return kept;
}

Future<Uint8List> _pinned(File file, String name) async {
  if (await file.length() != scrcpyServerSize) {
    throw ApiError('invalid', '$name is not $scrcpyServerFileName');
  }
  final bytes = await file.readAsBytes();
  if (sha256Hex(bytes) != scrcpyServerSha256) {
    throw ApiError(
      'invalid',
      '$name is not the $scrcpyServerFileName release file: its SHA-256 '
          'differs',
    );
  }
  return bytes;
}
