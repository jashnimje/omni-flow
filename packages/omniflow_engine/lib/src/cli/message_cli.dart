import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:args/command_runner.dart';

import 'api_verb.dart';
import 'omni_command_runner.dart';
import 'one_shot.dart';

/// `omni mqtt ...` and `omni webhook ...`: the home's MQTT brokers and the
/// topic browser, and the hub's webhooks. Each verb sends one core API
/// command, as the app does.

typedef _Build = Future<Map<String, Object?>> Function(
  ArgResults a,
  OmniCommandRunner omni,
);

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
    final omni = runner! as OmniCommandRunner;
    final args = await _build(argResults!, omni);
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

String _one(ArgResults a, String what) {
  if (a.rest.length != 1) throw UsageException('needs $what', '');
  return a.rest.single;
}

Map<String, Object?> _broker(ArgResults a) => {
  if (a.option('broker') case final String b) 'broker': b,
};

void _brokerOption(ArgParser p) =>
    p.addOption('broker', help: 'The broker id. Default: the default broker.');

/// [text] as JSON when it parses, else the text.
Object? _payload(String? text) {
  if (text == null) return null;
  try {
    return jsonDecode(text);
  } on FormatException {
    return text;
  }
}

/// One line read from stdin, hidden when it is a terminal.
Future<String> _hiddenLine(OmniCommandRunner omni, String prompt) async {
  final terminal = identical(omni.input, stdin) && stdin.hasTerminal;
  if (terminal) {
    stderr.write(prompt);
    stdin.echoMode = false;
  }
  try {
    return await omni.input
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .first
        .catchError((Object _) => '');
  } finally {
    if (terminal) {
      stdin.echoMode = true;
      stderr.writeln();
    }
  }
}

Command<int> mqttCommand() => _Group(
  'mqtt',
  'The MQTT brokers automations send and listen on, and the topic browser.',
  [
    _Verb(
      'brokers',
      'List the brokers.',
      'mqtt.broker.list',
      (_, _) async => {},
    ),
    _Verb(
      'add',
      'Add or change a broker: omni mqtt add "Home broker" --host '
          '192.168.1.20 [--port 1883] [--user NAME] [--tls] [--default]. Set '
          'its password with omni mqtt password.',
      'mqtt.broker.save',
      (a, _) async => {
        'name': _one(a, 'NAME'),
        'host': a.option('host'),
        if (a.option('id') case final String id) 'id': id,
        if (a.option('port') case final String p) 'port': int.tryParse(p) ?? p,
        if (a.option('user') case final String u) 'username': u,
        if (a.flag('tls')) 'tls': true,
        if (a.flag('default')) 'isDefault': true,
      },
      usageLine: 'NAME',
      options: (p) => p
        ..addOption('host', mandatory: true, help: 'The broker\'s address.')
        ..addOption('id', help: 'Change the broker with this id.')
        ..addOption('port', help: 'Default 1883, or 8883 with --tls.')
        ..addOption('user', help: 'The user name it asks for.')
        ..addFlag('tls', negatable: false, help: 'An encrypted connection.')
        ..addFlag(
          'default',
          negatable: false,
          help: 'Use it when an automation names no broker.',
        ),
    ),
    _Verb(
      'password',
      'Store a broker\'s password, read from stdin (hidden at a terminal). '
          'An empty line removes it.',
      'mqtt.broker.password',
      (a, omni) async => {
        'id': _one(a, 'ID'),
        'password': await _hiddenLine(omni, 'Password: '),
      },
      usageLine: 'ID',
    ),
    _Verb(
      'remove',
      'Remove a broker and its password.',
      'mqtt.broker.remove',
      (a, _) async => {'id': _one(a, 'ID')},
      usageLine: 'ID',
    ),
    _Verb(
      'browse',
      'Watch every topic of a broker until omni mqtt stop, and say whether '
          'it connected.',
      'mqtt.browse.start',
      (a, _) async => _broker(a),
      options: _brokerOption,
    ),
    _Verb(
      'topics',
      'The topics seen while browsing, with their last message.',
      'mqtt.browse.tree',
      (a, _) async => {
        ..._broker(a),
        if (a.option('prefix') case final String p) 'prefix': p,
      },
      options: (p) {
        _brokerOption(p);
        p.addOption('prefix', help: 'Only topics starting with this.');
      },
    ),
    _Verb(
      'stop',
      'Stop browsing a broker.',
      'mqtt.browse.stop',
      (a, _) async => _broker(a),
      options: _brokerOption,
    ),
    _Verb(
      'publish',
      'Send a message: omni mqtt publish home/lamp/set on [--retain] '
          '[--qos 0|1|2]. A payload that is JSON is sent as JSON.',
      'mqtt.publish',
      (a, _) async {
        if (a.rest.isEmpty || a.rest.length > 2) {
          throw UsageException('needs TOPIC and maybe PAYLOAD', '');
        }
        return {
          ..._broker(a),
          'topic': a.rest.first,
          'payload': a.rest.length == 2 ? _payload(a.rest[1]) : '',
          if (a.flag('retain')) 'retain': true,
          if (a.option('qos') case final String q) 'qos': int.tryParse(q) ?? q,
        };
      },
      usageLine: 'TOPIC [PAYLOAD]',
      options: (p) {
        _brokerOption(p);
        p
          ..addFlag(
            'retain',
            negatable: false,
            help: 'The broker keeps it for whoever listens later.',
          )
          ..addOption('qos', help: 'Delivery: 0, 1 (default) or 2.');
      },
    ),
    _Verb(
      'clear',
      'Remove the message a broker keeps on a topic.',
      'mqtt.retained.clear',
      (a, _) async => {..._broker(a), 'topic': _one(a, 'TOPIC')},
      usageLine: 'TOPIC',
      options: _brokerOption,
    ),
  ],
);

Command<int> webhookCommand() => _Group(
  'webhook',
  'The hub\'s webhooks, which other services call to start automations. '
      'They listen on this computer only, unless you choose a private '
      'network address with omni webhook listen.',
  [
    _Verb(
      'list',
      'List the webhooks and where the hub listens. Tokens are never shown '
          'again.',
      'webhook.list',
      (_, _) async => {},
    ),
    _Verb(
      'add',
      'Make a webhook, and show its address and token once.',
      'webhook.create',
      (a, _) async => {'name': _one(a, 'NAME')},
      usageLine: 'NAME',
    ),
    _Verb(
      'rotate',
      'Give a webhook a new token, shown once. The old one stops working.',
      'webhook.rotate',
      (a, _) async => {'id': _one(a, 'ID')},
      usageLine: 'ID',
    ),
    _Verb(
      'remove',
      'Remove a webhook.',
      'webhook.remove',
      (a, _) async => {'id': _one(a, 'ID')},
      usageLine: 'ID',
    ),
    _Verb(
      'listen',
      'Where the hub listens: 127.0.0.1 (this computer only, the default) '
          'or one private network address of this computer. Never every '
          'network or a public address.',
      'webhook.listen.set',
      (a, _) async => {
        'address': _one(a, 'ADDRESS'),
        if (a.option('port') case final String p) 'port': int.tryParse(p) ?? p,
      },
      usageLine: 'ADDRESS',
      options: (p) => p.addOption('port', help: 'Default 38960.'),
    ),
  ],
);
