import 'dart:convert';

import 'package:args/args.dart';
import 'package:args/command_runner.dart';

import 'api_verb.dart';
import 'omni_command_runner.dart';
import 'one_shot.dart';

/// `omni logbook` and `omni history`: the home logbook, and one device
/// key's long-term history.
class _Read extends Command<int> with SendsApiCommand {
  _Read(
    this.name,
    this.description,
    this._command,
    this._build,
    this._usage,
    void Function(ArgParser) options,
  ) {
    options(argParser);
  }

  @override
  final String name;
  @override
  final String description;
  final String _command;

  @override
  String get apiCommand => _command;
  final Map<String, Object?> Function(ArgResults a) _build;
  final String _usage;

  @override
  String get invocation =>
      '${super.invocation.replaceFirst(' [arguments]', '')} $_usage'
          .trimRight();

  @override
  Future<int> run() async {
    final omni = runner! as OmniCommandRunner;
    final args = _build(argResults!);
    final engine = await omni.connect();
    try {
      final result = await engine.handle(_command, args);
      omni.out.writeln(const JsonEncoder.withIndent('  ').convert(result));
      return result['ok'] == true ? 0 : 1;
    } finally {
      await closeOneShot(engine);
    }
  }
}

int? _int(String? text, String option) {
  if (text == null) return null;
  return int.tryParse(text) ??
      (throw UsageException('--$option takes a whole number', ''));
}

/// `omni logbook [--kinds device,automation] [--device ID] ...`.
Command<int> logbookCommand() => _Read(
  'logbook',
  'What happened at home, newest first: devices changing, automations '
      'running, people coming and going, the house and security modes. '
      'omni logbook --kinds person,automation --limit 20',
  'logbook.list',
  (a) {
    if (a.rest.isNotEmpty) throw UsageException('takes no words', '');
    return {
      if (a.option('kinds') case final k?) 'kinds': k.split(','),
      'device': ?a.option('device'),
      'person': ?a.option('person'),
      'automation': ?a.option('automation'),
      'since': ?a.option('since'),
      'before': ?a.option('before'),
      'skip': ?_int(a.option('skip'), 'skip'),
      'limit': ?_int(a.option('limit'), 'limit'),
      'house': ?a.option('house'),
    };
  },
  '[--kinds K,K] [--device ID] [--person ID] [--automation ID] '
      '[--since TIME] [--before TIME] [--skip N] [--limit N]',
  (p) => p
    ..addOption(
      'kinds',
      help: 'Any of device, automation, person, mode, security. Default: all.',
    )
    ..addOption('device', help: 'Only this device.')
    ..addOption('person', help: 'Only this person.')
    ..addOption('automation', help: 'Only this automation\'s runs.')
    ..addOption('since', help: 'Only after this time (ISO 8601).')
    ..addOption('before', help: 'Only before this time, as next.before says.')
    ..addOption('skip', help: 'Skip this many first, as next.skip says.')
    ..addOption('limit', help: '1 to 200. Default: 50.')
    ..addOption('house', help: 'Only this house.'),
);

/// `omni history DEVICE KEY [--from T] [--to T] [--bucket B]`.
Command<int> historyCommand() => _Read(
  'history',
  'One device key\'s history from the long-term buckets: '
      'omni history hall_sensor temperature --from 2026-11-01 --bucket day',
  'device.history.series',
  (a) {
    if (a.rest.length != 2) throw UsageException('needs DEVICE KEY', '');
    return {
      'id': a.rest[0],
      'key': a.rest[1],
      'from': ?a.option('from'),
      'to': ?a.option('to'),
      'bucket': ?a.option('bucket'),
    };
  },
  'DEVICE KEY [--from TIME] [--to TIME] [--bucket B]',
  (p) => p
    ..addOption('from', help: 'From this time (ISO 8601). Default: a day ago.')
    ..addOption('to', help: 'Up to this time. Default: now.')
    ..addOption(
      'bucket',
      allowed: ['auto', 'raw', 'hour', 'day', 'week', 'month'],
      help: 'Bucket size. Default: auto, by the length of the range.',
    ),
);
