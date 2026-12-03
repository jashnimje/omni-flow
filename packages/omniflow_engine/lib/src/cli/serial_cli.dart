import 'dart:async';
import 'dart:convert';

import 'package:args/command_runner.dart';

import '../devices/serial_lines.dart';
import 'api_verb.dart';
import 'omni_command_runner.dart';
import 'one_shot.dart';

/// `omni serial monitor PORT [--baud N] [--plot]`: the serial terminal on
/// the command line. It holds PORT open through `serial.open`, prints each
/// line the board sends, and sends each line typed on stdin with
/// `serial.write`, until Ctrl-C, `--seconds`, or the port going away.
/// `--plot` prints the numbers of each line as one JSON object instead, as
/// the app's plotter reads them.
class SerialMonitor extends Command<int> implements ApiVerb {
  SerialMonitor() {
    argParser
      ..addOption('baud', help: 'The speed, 115200 by default.')
      ..addFlag(
        'plot',
        negatable: false,
        help:
            'Print the numbers of each line as JSON, such as '
            '{"temp":21.5,"humidity":40}, and leave out lines with none.',
      )
      ..addOption(
        'seconds',
        help: 'Stop after this many seconds. Default: until Ctrl-C.',
      )
      ..addOption(
        'ending',
        allowed: ['lf', 'cr', 'crlf', 'none'],
        help: 'What ends each line typed on stdin. Default: lf.',
      );
  }

  @override
  String get name => 'monitor';

  @override
  String get description =>
      'Watch what a board prints on PORT, and send it the lines you type: '
      'omni serial monitor /dev/cu.usbserial-0001 --baud 9600 [--plot]';

  @override
  String get invocation =>
      'omni serial monitor PORT [--baud N] [--plot] [--seconds N]';

  @override
  Iterable<String> get apiCommands => const [
    'serial.open',
    'serial.write',
    'serial.close',
  ];

  @override
  Future<int> run() async {
    final omni = runner! as OmniCommandRunner;
    final a = argResults!;
    if (a.rest.length != 1) throw UsageException('needs PORT', usage);
    final port = a.rest.single;
    final baud = _number(a.option('baud'), 'baud');
    final seconds = _seconds(a.option('seconds'));
    final plot = a.flag('plot');
    final ending = switch (a.option('ending')) {
      'none' => '',
      'cr' => '\r',
      'crlf' => '\r\n',
      _ => '\n',
    };
    final engine = await omni.connect();
    final lines = SerialLines();
    final closed = Completer<String>();
    void show(String line) {
      if (!plot) return omni.out.writeln(line);
      final values = serialPlotValues(line);
      if (values.isEmpty) return;
      omni.out.writeln(jsonEncode({for (final v in values) v.name: v.value}));
    }

    StreamSubscription<Map<String, Object?>>? events;
    StreamSubscription<String>? typed;
    var open = false;
    try {
      events = (await engine.events()).listen((e) {
        if (e['port'] != port) return;
        if (e['event'] == 'serial.data' && e['data'] is String) {
          lines.add(base64.decode(e['data'] as String)).forEach(show);
        } else if (e['event'] == 'serial.closed' && !closed.isCompleted) {
          closed.complete('${e['reason'] ?? 'closed'}');
        }
      });
      final opened = await engine.handle('serial.open', {
        'port': port,
        'baud': ?baud,
      });
      if (opened['ok'] != true) {
        omni.out.writeln(const JsonEncoder.withIndent('  ').convert(opened));
        return 1;
      }
      open = true;
      typed = const LineSplitter()
          .bind(utf8.decoder.bind(omni.input))
          .listen(
            (line) => unawaited(
              engine
                  .handle('serial.write', {
                    'port': port,
                    'text': '$line$ending',
                  })
                  .then((sent) {
                    if (sent['ok'] == true) return;
                    final error = sent['error'];
                    omni.out.writeln(
                      'not sent: ${error is Map ? error['message'] : error}',
                    );
                  }),
            ),
          );
      await waitUntilStopped(duration: seconds, orWhen: closed.future);
      if (lines.flush() case final rest?) show(rest);
      if (closed.isCompleted) {
        open = false;
        omni.out.writeln('$port closed: ${await closed.future}');
        return 1;
      }
      return 0;
    } finally {
      await typed?.cancel();
      if (open) await engine.handle('serial.close', {'port': port});
      await events?.cancel();
      await closeOneShot(engine);
    }
  }

  Duration? _seconds(String? text) {
    if (text == null) return null;
    final seconds = double.tryParse(text);
    if (seconds == null || seconds < 0) {
      throw UsageException('--seconds needs a number', usage);
    }
    return Duration(milliseconds: (seconds * 1000).round());
  }

  int? _number(String? text, String option) {
    if (text == null) return null;
    final n = int.tryParse(text);
    if (n == null || n < 0) {
      throw UsageException('--$option takes a whole number', usage);
    }
    return n;
  }
}
