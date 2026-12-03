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

String _one(ArgResults a, String what) {
  if (a.rest.length != 1) throw UsageException('needs $what', '');
  return a.rest.single;
}

/// An address (it has a dot or a colon) or a saved thing's id.
Map<String, Object?> _target(String text) =>
    text.contains('.') || text.contains(':') ? {'address': text} : {'id': text};

int? _int(String? text, String name) {
  if (text == null) return null;
  final n = int.tryParse(text.trim());
  if (n == null) throw UsageException('--$name takes a whole number', '');
  return n;
}

bool _onOff(ArgResults a) => switch (_one(a, 'on or off')) {
  'on' => true,
  'off' => false,
  _ => throw UsageException('needs on or off', ''),
};

/// `omni net`: the network scanner, ping, port check, Wake-on-LAN, the
/// speed test and the Wi-Fi channels. Every command only sends questions
/// to the network; none listens.
Command<int> netCommand() => _Group(
  'net',
  'See and fix the home network: what is on it, whether a device answers, '
      'wake a computer, the internet speed and the Wi-Fi channels.',
  [
    _Verb(
      'networks',
      'The networks this computer is on, and whether it can ping and read '
          'MAC addresses.',
      'net.networks',
      (_) => {},
    ),
    _Verb(
      'scan',
      'Find every device on the network, with its name, maker and open '
          'ports: omni net scan, or omni net scan --subnet 192.168.1.0/24.',
      'net.scan',
      (a) => {
        'subnet': ?a.option('subnet'),
        if (!a.flag('ports')) 'ports': false,
      },
      usageLine: '[--subnet CIDR] [--no-ports]',
      options: (p) => p
        ..addOption('subnet', help: 'The network to scan, /22 to /30.')
        ..addFlag(
          'ports',
          defaultsTo: true,
          help: 'Check each device for the common open ports.',
        ),
    ),
    _Verb(
      'devices',
      'Every device the scanner remembers, newest first.',
      'net.devices',
      (_) => {},
    ),
    _Verb(
      'forget',
      'Forget a remembered device by its key (its MAC, or ip:ADDRESS), or '
          'all of them with --all.',
      'net.forget',
      (a) => a.flag('all') ? {'all': true} : {'key': _one(a, 'a device key')},
      usageLine: 'KEY | --all',
      options: (p) => p.addFlag('all', negatable: false, help: 'Forget all.'),
    ),
    _Verb(
      'ping',
      'Ping an address or a saved thing: omni net ping 192.168.1.20, or '
          'omni net ping nas.',
      'net.ping',
      (a) => {
        ..._target(_one(a, 'an address or a thing id')),
        'count': ?_int(a.option('count'), 'count'),
      },
      usageLine: 'ADDRESS|ID [--count N]',
      options: (p) => p.addOption('count', help: 'How many pings, 1 to 10.'),
    ),
    _Verb(
      'ports',
      'Check which ports answer on a device on the home network: the '
          'common ones, or --port 8080 --port 22.',
      'net.ports',
      (a) => {
        ..._target(_one(a, 'an address or a thing id')),
        if (a.multiOption('port').isNotEmpty)
          'ports': [for (final p in a.multiOption('port')) _int(p, 'port')],
        'timeoutMs': ?_int(a.option('timeout'), 'timeout'),
      },
      usageLine: 'ADDRESS|ID [--port N]... [--timeout MS]',
      options: (p) => p
        ..addMultiOption('port', help: 'A port to check.')
        ..addOption('timeout', help: 'How long to wait on each, in ms.'),
    ),
    _Verb(
      'wake',
      'Wake a saved computer with Wake-on-LAN, or any MAC: omni net wake '
          'study_pc, or omni net wake --mac AA:BB:CC:DD:EE:FF.',
      'net.wake',
      (a) => a.option('mac') != null
          ? {'mac': a.option('mac')}
          : {'id': _one(a, 'a thing id or --mac')},
      usageLine: 'ID | --mac MAC',
      options: (p) => p.addOption('mac', help: 'The MAC to wake.'),
    ),
    _Verb(
      'mac',
      'Save the MAC address Wake uses for a thing: omni net mac study_pc '
          'AA:BB:CC:DD:EE:FF, or --clear.',
      'net.mac.set',
      (a) {
        if (a.flag('clear')) return {'id': _one(a, 'a thing id')};
        if (a.rest.length != 2) throw UsageException('needs ID and MAC', '');
        return {'id': a.rest[0], 'mac': a.rest[1]};
      },
      usageLine: 'ID MAC | ID --clear',
      options: (p) =>
          p.addFlag('clear', negatable: false, help: 'Forget the MAC.'),
    ),
    _Verb(
      'watch',
      'Check every minute while the hub runs whether a saved thing answers, '
          'so rules can start when it stops: omni net watch nas on.',
      'net.watch',
      (a) {
        if (a.rest.length != 2) throw UsageException('needs ID on|off', '');
        return {
          'id': a.rest[0],
          'on': switch (a.rest[1]) {
            'on' => true,
            'off' => false,
            _ => throw UsageException('needs on or off', ''),
          },
        };
      },
      usageLine: 'ID on|off',
    ),
    _Verb(
      'check',
      'Check every watched thing now.',
      'net.watch.check',
      (_) => {},
    ),
    _Verb(
      'settings',
      'Show the network settings: new device alerts, how often to scan for '
          'them, the speed test server and schedule, and what Wake can '
          'reach.',
      'net.settings',
      (_) => {},
    ),
    _Verb(
      'set',
      'Change how often the hub scans for new devices, or the speed test '
          'server: omni net set --scan-every 60.',
      'net.settings.set',
      (a) => {
        'scanEveryMinutes': ?_int(a.option('scan-every'), 'scan-every'),
        if (a.option('speed-server') != null)
          'speedServer': a.option('speed-server') == 'default'
              ? null
              : a.option('speed-server'),
      },
      usageLine: '[--scan-every MINUTES] [--speed-server URL|default]',
      options: (p) => p
        ..addOption(
          'scan-every',
          help: 'Minutes between scans for new devices, 15 to 1440.',
        )
        ..addOption(
          'speed-server',
          help:
              'A server with the __down and __up endpoints, or default for '
              'speed.cloudflare.com.',
        ),
    ),
    _Verb(
      'alerts',
      'Tell me when a new device joins the Wi-Fi: omni net alerts on. It '
          'saves an automation and scans while the hub runs.',
      'net.alerts.set',
      (a) => {'on': _onOff(a)},
      usageLine: 'on|off',
    ),
    _Verb(
      'speed',
      'Run a speed test now: latency, download and upload.',
      'net.speed',
      (a) => {'server': ?a.option('server')},
      usageLine: '[--server URL]',
      options: (p) => p.addOption('server', help: 'Another speed server.'),
    ),
    _Verb(
      'history',
      'The speed tests run so far, oldest first.',
      'net.speed.history',
      (a) => {'limit': ?_int(a.option('limit'), 'limit')},
      usageLine: '[--limit N]',
      options: (p) => p.addOption('limit', help: 'How many, 1 to 200.'),
    ),
    _Verb(
      'schedule',
      'Run a speed test every day at a time, or stop: omni net schedule '
          '03:00 --days mon,thu, or omni net schedule off.',
      'net.speed.schedule.set',
      (a) {
        final at = _one(a, 'a time like 03:00, or off');
        if (at == 'off') return {};
        return {
          'at': at,
          if (a.option('days') case final d?) 'days': d.split(','),
        };
      },
      usageLine: 'HH:MM [--days mon,tue,...] | off',
      options: (p) => p.addOption('days', help: 'The days, comma split.'),
    ),
    _Verb(
      'wifi',
      'The Wi-Fi networks in reach, their channels and signal, and the '
          'quietest channel for each band.',
      'net.wifi',
      (_) => {},
    ),
  ],
);
