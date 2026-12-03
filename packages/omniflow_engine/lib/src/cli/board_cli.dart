import 'dart:convert';

import 'package:args/args.dart';
import 'package:args/command_runner.dart';

import '../devices/board.dart' show boardSensorReadings, isSerialHost;
import 'api_verb.dart';
import 'omni_command_runner.dart';
import 'one_shot.dart';

/// The `omni board` verbs for what a board's parts do: scan the I2C bus,
/// set how often a sensor reads, learn a remote's code as a button, update
/// the firmware over Wi-Fi, and sleep. Each sends one core API command, as
/// the app does.
List<Command<int>> boardPartVerbs() => [
  _Verb(
    'scan',
    'List what answers on a board\'s I2C bus: omni board scan desk',
    'board.scan',
    (a) => {'id': _one(a, 'ID')},
    usageLine: 'ID',
  ),
  _Verb(
    'sensor',
    'How often a sensor reads: omni board sensor desk bme280 --every 300 '
        '(types: ${boardSensorReadings.keys.join(', ')}).',
    'board.sensor',
    (a) {
      if (a.rest.length != 2) throw UsageException('needs ID and TYPE', '');
      return {
        'id': a.rest[0],
        'type': a.rest[1],
        'every': _int(a.option('every'), 'every'),
      };
    },
    usageLine: 'ID TYPE --every SECONDS',
    options: (p) => p.addOption('every', help: 'Seconds between readings.'),
  ),
  _Verb(
    'learn',
    'Save the next code a remote sends to the board\'s receiver as a button: '
        'omni board learn desk tv_power --kind ir',
    'board.learn',
    (a) {
      if (a.rest.length != 2) throw UsageException('needs ID and NAME', '');
      final seconds = _int(a.option('timeout'), 'timeout');
      return {
        'id': a.rest[0],
        'name': a.rest[1],
        'kind': a.option('kind'),
        'timeoutMs': ?(seconds == null ? null : seconds * 1000),
      };
    },
    usageLine: 'ID NAME --kind ir|rf [--timeout SECONDS]',
    options: (p) => p
      ..addOption(
        'kind',
        allowed: ['ir', 'rf'],
        defaultsTo: 'ir',
        help: 'The IR or the 433 MHz receiver.',
      )
      ..addOption(
        'timeout',
        help: 'How long to wait for the remote, 20 s by default.',
      ),
  ),
  _Verb(
    'button',
    'List a board\'s saved buttons, save one from a code, or remove one: '
        'omni board button desk fan_on --code \'{"kind":"rf","code":5393,"bits":24}\'',
    'board.button',
    (a) {
      if (a.rest.isEmpty || a.rest.length > 2) {
        throw UsageException('needs ID and an optional NAME', '');
      }
      final code = a.option('code');
      return {
        'id': a.rest[0],
        if (a.rest.length == 2) 'name': a.rest[1],
        if (code != null) 'code': _json(code),
        if (a.flag('remove')) 'remove': true,
      };
    },
    usageLine: 'ID [NAME] [--code JSON | --remove]',
    options: (p) => p
      ..addOption('code', help: 'The code as JSON, as learn shows it.')
      ..addFlag('remove', negatable: false, help: 'Forget the button.'),
  ),
  _Verb(
    'update',
    'Update a board on Wi-Fi with new firmware: omni board update desk --file '
        'esp32-ota.bin --sha256 HEX (from firmware.json). The board must have '
        'been set up on this engine with omni board setup.',
    'board.update',
    (a) {
      final file = a.option('file');
      if (file == null) throw UsageException('needs --file', '');
      return {'id': _one(a, 'ID'), 'file': file, 'sha256': ?a.option('sha256')};
    },
    usageLine: 'ID --file FILE [--sha256 HEX]',
    options: (p) => p
      ..addOption('file', help: 'The board\'s update image.')
      ..addOption('sha256', help: 'The SHA-256 the image must have.'),
  ),
  _Verb(
    'sleep',
    'Make a battery board sleep, waking every N minutes to report, over USB: '
        'omni board sleep /dev/cu.usbserial-0001 --minutes 10 (0 turns it off).',
    'board.sleep',
    (a) {
      final target = _one(a, 'PORT|ID');
      return {
        if (isSerialHost(target)) 'port': target else 'id': target,
        'minutes': _int(a.option('minutes'), 'minutes'),
        'pin': ?_int(a.option('pin'), 'pin'),
        'level': ?_int(a.option('level'), 'level'),
        'awake': ?_int(a.option('awake'), 'awake'),
      };
    },
    usageLine: 'PORT|ID --minutes N [--pin GPIO --level 0|1] [--awake SECONDS]',
    options: (p) => p
      ..addOption('minutes', help: 'Minutes between wakes, 0 to stop sleeping.')
      ..addOption('pin', help: 'A pin that also wakes it.')
      ..addOption('level', help: 'The level on the pin that wakes it.')
      ..addOption(
        'awake',
        help: 'Seconds it stays up on Wi-Fi, 15 by default.',
      ),
  ),
  _Verb(
    'wake',
    'Keep a sleeping board awake for a while, from when it next wakes: omni '
        'board wake desk --minutes 10',
    'board.wake',
    (a) => {
      'id': _one(a, 'ID'),
      'minutes': ?_int(a.option('minutes'), 'minutes'),
    },
    usageLine: 'ID [--minutes N]',
    options: (p) => p.addOption('minutes', help: 'How long, 10 by default.'),
  ),
];

class _Verb extends Command<int> with SendsApiCommand {
  _Verb(
    this.name,
    this.description,
    this.apiCommand,
    this._build, {
    this.usageLine = '',
    void Function(ArgParser)? options,
  }) {
    options?.call(argParser);
  }

  @override
  final String name;
  @override
  final String description;
  @override
  final String apiCommand;
  final Map<String, Object?> Function(ArgResults a) _build;
  final String usageLine;

  @override
  String get invocation =>
      '${super.invocation.replaceFirst(' [arguments]', '')} $usageLine'
          .trimRight();

  @override
  Future<int> run() async {
    final args = _build(argResults!);
    final omni = runner! as OmniCommandRunner;
    final engine = await omni.connect();
    try {
      final result = await engine.handle(apiCommand, args);
      omni.out.writeln(const JsonEncoder.withIndent('  ').convert(result));
      return result['ok'] == true ? 0 : 1;
    } finally {
      await closeOneShot(engine);
    }
  }
}

String _one(ArgResults a, String what) {
  if (a.rest.length != 1) throw UsageException('needs $what', '');
  return a.rest.single;
}

int? _int(String? text, String name) {
  if (text == null) return null;
  return int.tryParse(text) ??
      (throw UsageException('--$name is a whole number', ''));
}

Object? _json(String text) {
  try {
    return jsonDecode(text);
  } on FormatException {
    throw UsageException('--code is JSON', '');
  }
}
