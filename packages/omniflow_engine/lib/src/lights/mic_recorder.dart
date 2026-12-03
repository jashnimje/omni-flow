import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

/// The sample rate the recorders are asked for, in Hz.
const recorderRate = 16000;

/// One recorder program, and the arguments that make it write 16-bit
/// little-endian mono samples at [recorderRate] to its output from the
/// default microphone.
class RecorderCommand {
  const RecorderCommand(this.program, this.arguments);

  final String program;
  final List<String> arguments;

  @override
  String toString() => '$program ${arguments.join(' ')}';
}

/// The recorders tried on [os], in order. ffmpeg on Windows needs the
/// microphone's own name, so only sox is tried there.
List<RecorderCommand> recorderCandidates(String os) {
  const soxArgs = [
    '-q',
    '-d',
    '-t',
    'raw',
    '-r',
    '$recorderRate',
    '-e',
    'signed-integer',
    '-b',
    '16',
    '-c',
    '1',
    '-L',
    '-',
  ];
  return switch (os) {
    'macos' => const [
      RecorderCommand('sox', soxArgs),
      RecorderCommand('ffmpeg', [
        '-hide_banner',
        '-loglevel',
        'error',
        '-f',
        'avfoundation',
        '-i',
        ':0',
        '-ac',
        '1',
        '-ar',
        '$recorderRate',
        '-f',
        's16le',
        '-',
      ]),
    ],
    'windows' => const [RecorderCommand('sox', soxArgs)],
    'linux' => const [
      RecorderCommand('arecord', [
        '-q',
        '-f',
        'S16_LE',
        '-r',
        '$recorderRate',
        '-c',
        '1',
        '-t',
        'raw',
      ]),
      RecorderCommand('sox', soxArgs),
    ],
    _ => const [],
  };
}

/// Why no recorder can run on [os], in words for the person.
String noRecorderWords(String os) => switch (os) {
  'macos' =>
    'No recorder found. Install sox (brew install sox) or ffmpeg '
        '(brew install ffmpeg), and allow the terminal to use the '
        'microphone in System Settings, Privacy and Security',
  'windows' =>
    'No recorder found. Install sox for Windows and put it on the PATH',
  'linux' => 'No recorder found. Install alsa-utils for arecord, or sox',
  _ =>
    'Music sync from this computer is not available on $os: it needs '
        'sox, ffmpeg or arecord. Use the app on an Android phone instead',
};

/// The first recorder of [recorderCandidates] found on the PATH in [env],
/// or null.
RecorderCommand? findRecorder({
  Map<String, String>? env,
  String? os,
  bool Function(String path)? exists,
}) {
  final system = os ?? Platform.operatingSystem;
  final paths =
      (env ?? Platform.environment)['PATH']?.split(
        system == 'windows' ? ';' : ':',
      ) ??
      const <String>[];
  final found = exists ?? (p) => File(p).existsSync();
  for (final c in recorderCandidates(system)) {
    for (final dir in paths) {
      if (dir.isEmpty) continue;
      final path =
          '$dir${Platform.pathSeparator}${c.program}'
          '${system == 'windows' ? '.exe' : ''}';
      if (found(path)) return RecorderCommand(path, c.arguments);
    }
  }
  return null;
}

/// A recorder process running only while sound is wanted: [start] opens
/// the microphone and [stop] closes it. Its output comes as frames of
/// [frameMs] of sound.
class MicRecorder {
  MicRecorder(this.command, {this.frameMs = 100});

  final RecorderCommand command;
  final int frameMs;
  Process? _process;

  bool get running => _process != null;

  /// The sound, in frames of whole samples.
  Future<Stream<Uint8List>> start() async {
    if (_process != null) throw StateError('the recorder is already running');
    final process = await Process.start(command.program, command.arguments);
    _process = process;
    unawaited(process.stderr.drain<void>());
    final frameBytes = recorderRate * frameMs ~/ 1000 * 2;
    final out = StreamController<Uint8List>();
    final pending = BytesBuilder(copy: false);
    process.stdout.listen(
      (chunk) {
        pending.add(chunk);
        while (pending.length >= frameBytes) {
          final all = pending.takeBytes();
          out.add(Uint8List.sublistView(all, 0, frameBytes));
          pending.add(Uint8List.sublistView(all, frameBytes));
        }
      },
      onDone: () {
        _process = null;
        out.close();
      },
      onError: out.addError,
    );
    return out.stream;
  }

  /// Closes the microphone.
  Future<void> stop() async {
    final process = _process;
    _process = null;
    if (process == null) return;
    process.kill();
    await process.exitCode.timeout(
      const Duration(seconds: 2),
      onTimeout: () {
        process.kill(ProcessSignal.sigkill);
        return -1;
      },
    );
  }
}
