import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';

import '../devices/mirror/mirror_packets.dart';
import '../devices/mirror/scrcpy_server.dart';
import 'api_verb.dart';
import 'omni_command_runner.dart';

/// `omni mirror ID --out FILE.h264`: mirrors a TV or phone screen and
/// saves the live H.264 stream as plain Annex B, for a player such as ffplay or VLC
/// (`ffplay -f h264 FILE.h264`). The desktop app has no decoder, so this is
/// how a computer watches the stream. It stops after `--seconds` or on
/// Ctrl-C, and prints how many pictures came.
class MirrorCommand extends Command<int> implements ApiVerb {
  @override
  Iterable<String> get apiCommands => const [
    'tv.mirror.start',
    'tv.mirror.stop',
  ];

  MirrorCommand() {
    argParser
      ..addOption('out', abbr: 'o', help: 'The file the stream is saved to.')
      ..addOption(
        'seconds',
        help: 'Stop after this many seconds. Without it, Ctrl-C stops.',
      )
      ..addOption(
        'max-size',
        help:
            'The longer side in pixels, ${MirrorOptions.minSize} to '
            '${MirrorOptions.maxSizeLimit} (${MirrorOptions.defaultMaxSize}).',
      )
      ..addOption(
        'max-fps',
        help:
            'Pictures a second, 1 to ${MirrorOptions.maxFpsLimit} '
            '(${MirrorOptions.defaultMaxFps}).',
      )
      ..addOption(
        'bit-rate',
        help: 'Bits a second (${MirrorOptions.defaultBitRate}).',
      )
      ..addOption(
        'server',
        help:
            'The $scrcpyServerFileName file from the scrcpy '
            '$scrcpyServerVersion release. Needed once: the engine checks '
            'its SHA-256 and keeps a copy.',
      );
  }

  @override
  final name = 'mirror';

  @override
  final description =
      'Mirror a TV or phone screen over ADB and save the live H.264 video.';

  @override
  String get invocation =>
      'omni mirror ID --out FILE.h264 [--seconds N] [--max-size N] '
      '[--max-fps N] [--bit-rate N] [--server FILE]';

  @override
  Future<int> run() async {
    final rest = argResults!.rest;
    if (rest.length != 1) throw UsageException('needs one device ID', usage);
    final out = argResults!.option('out');
    if (out == null) throw UsageException('needs --out FILE.h264', usage);
    return mirrorToFile(
      runner! as OmniCommandRunner,
      rest.single,
      File(out),
      seconds: _int('seconds'),
      args: {
        'maxSize': ?_int('max-size'),
        'maxFps': ?_int('max-fps'),
        'bitRate': ?_int('bit-rate'),
        if (argResults!.option('server') case final s?)
          'server': File(s).absolute.path,
      },
    );
  }

  int? _int(String option) {
    final text = argResults!.option(option);
    if (text == null) return null;
    final value = int.tryParse(text);
    if (value == null) throw UsageException('--$option is a number', usage);
    return value;
  }
}

/// Starts a mirror of [id], reads its socket into [file] for [seconds] or
/// until Ctrl-C, then stops it and prints the session's counts. Also the
/// body of `omni tv ID mirror`.
Future<int> mirrorToFile(
  OmniCommandRunner omni,
  String id,
  File file, {
  int? seconds,
  Map<String, Object?> args = const {},
}) async {
  const pretty = JsonEncoder.withIndent('  ');
  final engine = await omni.connect();
  IOSink? sink;
  Socket? socket;
  StreamSubscription<ProcessSignal>? interrupt;
  try {
    final started = await engine.handle('tv.mirror.start', {'id': id, ...args});
    if (started['ok'] != true) {
      omni.out.writeln(pretty.convert(started));
      return 1;
    }
    final session = started['session'] as String;
    try {
      socket = await Socket.connect(
        InternetAddress(
          started['socket'] as String,
          type: InternetAddressType.unix,
        ),
        0,
      );
    } on SocketException {
      // Through --hub or --phone the socket is on the other machine.
      await engine.handle('tv.mirror.stop', {'session': session});
      omni.out.writeln(
        'The mirror socket is on the machine that runs the engine. Run '
        'omni mirror there.',
      );
      return 1;
    }
    sink = file.openWrite();
    socket.add(ascii.encode(started['token'] as String));
    await socket.flush();
    final ended = Completer<void>();
    void finish() {
      if (!ended.isCompleted) ended.complete();
    }

    final packets = MirrorPacketReader();
    final saved = sink;
    socket.listen(
      (data) {
        try {
          for (final p in packets.add(data)) {
            saved.add(p.payload);
          }
        } on MirrorPacketException {
          finish();
        }
      },
      onDone: finish,
      onError: (Object _) => finish(),
    );
    interrupt = ProcessSignal.sigint.watch().listen((_) => finish());
    final timer = seconds == null
        ? null
        : Timer(Duration(seconds: seconds), finish);
    await ended.future;
    timer?.cancel();
    final stopped = await engine.handle('tv.mirror.stop', {'session': session});
    omni.out.writeln(
      pretty.convert({
        for (final e in stopped.entries)
          if (e.key != 'token') e.key: e.value,
        'out': file.path,
      }),
    );
    return stopped['ok'] == true ? 0 : 1;
  } finally {
    await interrupt?.cancel();
    socket?.destroy();
    await sink?.close();
    await engine.close();
  }
}
