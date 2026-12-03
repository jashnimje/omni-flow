import 'dart:convert';

import 'package:args/args.dart';
import 'package:args/command_runner.dart';

import 'api_verb.dart';
import 'omni_command_runner.dart';
import 'one_shot.dart';

typedef _Build = Map<String, Object?> Function(ArgResults a);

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
  final _Build _build;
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

class _Group extends Command<int> {
  _Group(this.name, this.description, List<Command<int>> verbs) {
    verbs.forEach(addSubcommand);
  }

  @override
  final String name;
  @override
  final String description;
}

int? _seconds(String? text, String name) {
  if (text == null) return null;
  final n = int.tryParse(text.trim());
  if (n == null) throw UsageException('--$name takes whole seconds', '');
  return n;
}

bool? _onOff(String? text, String name) => switch (text) {
  null => null,
  'on' => true,
  'off' => false,
  _ => throw UsageException('--$name takes on or off', ''),
};

/// `--sensor hall.motion`, `--sensor front.contact:instant,home` and so on:
/// each sensor with the modes it counts in and whether it is instant.
Map<String, Object?> _sensor(String text) {
  final parts = text.split(':');
  final ref = parts.first.trim();
  final flags = parts.length > 1
      ? parts[1].split(',').map((f) => f.trim()).toSet()
      : const <String>{};
  for (final f in flags) {
    if (!const {'instant', 'home', 'away', 'opens', 'on'}.contains(f)) {
      throw UsageException(
        '$f is not a sensor flag (instant, home, away, opens, on)',
        '',
      );
    }
  }
  final modes = flags.intersection(const {'home', 'away'});
  return {
    'ref': ref,
    'away': modes.isEmpty || modes.contains('away'),
    'home': modes.contains('home'),
    'instant': flags.contains('instant'),
    if (flags.contains('opens')) 'trips': false,
    if (flags.contains('on')) 'trips': true,
  };
}

/// `omni security`: arm, disarm and set up the security mode.
Command<int> securityCommand() => _Group(
  'security',
  'The security mode: arm away or at home, disarm, and which sensors and '
      'sirens it uses.',
  [
    _Verb(
      'show',
      'Show the state, the settings and the sensors and sirens to choose '
          'from.',
      'security.get',
      (_) => {},
    ),
    _Verb(
      'arm',
      'Arm: omni security arm away (waits the exit delay) or omni security '
          'arm home.',
      'security.arm',
      (a) {
        if (a.rest.length != 1) throw UsageException('needs away or home', '');
        return {'mode': a.rest.single};
      },
      usageLine: 'away|home',
    ),
    _Verb(
      'disarm',
      'Disarm, stopping any delay and the alarm, and turn the sirens off.',
      'security.disarm',
      (_) => {},
    ),
    _Verb(
      'set',
      'Choose the sensors, delays, sirens and notification: omni security '
          'set --sensor hall.occupancy --sensor front.contact:opens,instant '
          '--entry 30 --exit 60 --siren hallway_plug.power',
      'security.set',
      (a) => {
        if (a.multiOption('sensor').isNotEmpty)
          'sensors': [for (final s in a.multiOption('sensor')) _sensor(s)],
        if (a.flag('no-sensors')) 'sensors': <Object?>[],
        if (a.multiOption('siren').isNotEmpty) 'sirens': a.multiOption('siren'),
        if (a.flag('no-sirens')) 'sirens': <Object?>[],
        'entryDelaySeconds': ?_seconds(a.option('entry'), 'entry'),
        'exitDelaySeconds': ?_seconds(a.option('exit'), 'exit'),
        'notify': ?_onOff(a.option('notify'), 'notify'),
      },
      usageLine: '[--sensor REF[:FLAGS]]... [--siren THING.ACTION]...',
      options: (p) => p
        ..addMultiOption(
          'sensor',
          help:
              'A sensor that counts, thing.key. After a colon: away, home '
              '(the modes it counts in, away when neither), instant (the '
              'alarm goes off at once), opens (trips when it reads false, '
              'as a door contact) or on (trips when it reads true).',
        )
        ..addFlag('no-sensors', negatable: false, help: 'Clear the sensors.')
        ..addMultiOption(
          'siren',
          help: 'Something that turns on when the alarm goes off.',
        )
        ..addFlag('no-sirens', negatable: false, help: 'Clear the sirens.')
        ..addOption('entry', help: 'Seconds to disarm after coming in.')
        ..addOption('exit', help: 'Seconds to leave after arming away.')
        ..addOption('notify', help: 'Send a notification: on or off.'),
    ),
  ],
);
