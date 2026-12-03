import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:args/command_runner.dart';

import 'api_verb.dart';
import 'omni_command_runner.dart';
import 'one_shot.dart';

/// The top-level commands for the WLED, ESPHome and Tuya cloud helpers:
/// `omni wled`, `omni esphome` and `omni tuya cloud`. Register each one.
List<Command<int>> deviceDriverCommands() => [
  _Group('wled', 'WLED light strips.', [
    _Verb(
      'info',
      'Show the effects, palettes, presets and segments of a WLED device '
          'by name.',
      'wled.info',
      (a) => {'id': _one(a, 'a thing id')},
      usageLine: 'ID',
    ),
  ]),
  _Group('esphome', 'ESPHome devices, over their native API.', [
    _Verb(
      'info',
      'Connect to an ESPHome device and show what it is and the entities '
          'it lists, each with the capability it becomes.',
      'esphome.info',
      (a) => {'id': _one(a, 'a thing id')},
      usageLine: 'ID',
    ),
  ]),
  _Group('tuya', 'Tuya and Wipro devices.', [
    _Group(
      'cloud',
      'Fetch Tuya and Wipro local keys through your own Tuya cloud project. '
          'Only the devices you name are fetched, and the sign-in is deleted '
          'right after unless you keep it.',
      [
        _SignIn(),
        _Verb(
          'devices',
          'List the devices of the app account linked to your cloud '
              'project, and which thing each one is here.',
          'tuya.cloud.devices',
          (a) => const {},
        ),
        _Verb(
          'fetch',
          "Store the local key of each thing named. Keys are never shown.",
          'tuya.cloud.fetch',
          (a) {
            if (a.rest.isEmpty) {
              throw UsageException('needs at least one thing id', '');
            }
            return {'ids': a.rest};
          },
          usageLine: 'ID...',
        ),
        _Verb(
          'forget',
          'Delete the stored cloud sign-in.',
          'tuya.cloud.forget',
          (a) => const {},
        ),
        _Verb(
          'status',
          'Say whether a cloud sign-in is stored, never the keys.',
          'tuya.cloud.status',
          (a) => const {},
        ),
      ],
    ),
  ]),
];

typedef _Build = Map<String, Object?> Function(ArgResults a);

class _Verb extends Command<int> with SendsApiCommand {
  _Verb(
    this.name,
    this.description,
    this.apiCommand,
    this._build, {
    this.usageLine = '',
  });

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
  Future<int> run() => _call(runner!, apiCommand, _build(argResults!));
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

/// `omni tuya cloud signin --region in --access-id ID [--keep]`. The
/// Access Secret is read from stdin, hidden on a terminal, so it never
/// sits in the shell history.
class _SignIn extends Command<int> with SendsApiCommand {
  @override
  String get apiCommand => 'tuya.cloud.signin';

  _SignIn() {
    argParser
      ..addOption(
        'region',
        mandatory: true,
        help:
            'The data centre of your cloud project: in (India, for Wipro), '
            'us, us-e, eu, eu-w or cn.',
      )
      ..addOption(
        'access-id',
        mandatory: true,
        help: "The project's Access ID, from its Overview page.",
      )
      ..addFlag(
        'keep',
        negatable: false,
        help: 'Keep the sign-in after a fetch, for later devices.',
      );
  }

  @override
  final name = 'signin';

  @override
  final description =
      'Sign in to your Tuya IoT Platform cloud project (iot.tuya.com) with '
      'its Access ID and Access Secret. Link your Smart Life or Wipro app '
      'account to the project first.';

  @override
  Future<int> run() async {
    final a = argResults!;
    final omni = runner! as OmniCommandRunner;
    omni.out.write('Access Secret: ');
    final hide = identical(omni.input, stdin) && stdin.hasTerminal;
    if (hide) stdin.echoMode = false;
    final String? secret;
    try {
      secret = await omni.input
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .first
          .then<String?>((l) => l.trim())
          .catchError((Object _) => null);
    } finally {
      if (hide) stdin.echoMode = true;
      omni.out.writeln();
    }
    if (secret == null || secret.isEmpty) {
      throw UsageException('no Access Secret given', usage);
    }
    return _call(omni, 'tuya.cloud.signin', {
      'region': a.option('region'),
      'accessId': a.option('access-id'),
      'accessSecret': secret,
      'keep': a.flag('keep'),
    });
  }
}

Future<int> _call(
  CommandRunner<int> runner,
  String command,
  Map<String, Object?> args,
) async {
  final omni = runner as OmniCommandRunner;
  final engine = await omni.connect();
  try {
    final result = await engine.handle(command, args);
    omni.out.writeln(const JsonEncoder.withIndent('  ').convert(result));
    return result['ok'] == true ? 0 : 1;
  } finally {
    await closeOneShot(engine);
  }
}

String _one(ArgResults a, String what) {
  if (a.rest.length != 1) throw UsageException('needs $what', '');
  return a.rest.single;
}
