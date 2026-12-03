import 'dart:convert';

import 'package:args/command_runner.dart';

import 'api_verb.dart';
import 'omni_command_runner.dart';
import 'one_shot.dart';

/// `omni ir`: infrared remotes, sent by the phone's IR blaster or an
/// OmniFlow board.
class IrCommand extends Command<int> {
  IrCommand() {
    addSubcommand(_IrCodesets());
    addSubcommand(_IrStatus());
    addSubcommand(_IrRemote());
    addSubcommand(_IrSend());
    addSubcommand(_IrTest());
    addSubcommand(_IrAc());
    addSubcommand(_IrRaw());
    addSubcommand(_IrEncode());
    addSubcommand(_IrAdd());
  }

  @override
  final name = 'ir';

  @override
  final description =
      'Infrared remotes for TVs, set-top boxes and air conditioners.';
}

/// Sends one API command and prints its result.
abstract class _IrVerb extends Command<int> with SendsApiCommand {
  Future<int> handle(String command, Map<String, Object?> args) async {
    final omni = runner! as OmniCommandRunner;
    final engine = await omni.connect();
    try {
      final result = await engine.handle(command, args);
      omni.out.writeln(const JsonEncoder.withIndent('  ').convert(result));
      return result['ok'] == true ? 0 : 1;
    } finally {
      await closeOneShot(engine);
    }
  }

  List<String> rest(int count) {
    final r = argResults!.rest;
    if (r.length != count) {
      throw UsageException('needs $count arguments', invocation);
    }
    return r;
  }

  int? intOption(String name) {
    final text = argResults!.option(name);
    if (text == null) return null;
    return int.tryParse(text) ??
        (throw UsageException('--$name is a whole number', invocation));
  }
}

class _IrCodesets extends _IrVerb {
  @override
  String get apiCommand => 'ir.codesets';

  _IrCodesets() {
    argParser.addOption('kind', allowed: ['tv', 'stb', 'ac']);
  }

  @override
  final name = 'codesets';

  @override
  final description = 'List the code library, by brand.';

  @override
  String get invocation => 'omni ir codesets [--kind tv|stb|ac]';

  @override
  Future<int> run() {
    rest(0);
    return handle('ir.codesets', {'kind': ?argResults!.option('kind')});
  }
}

class _IrStatus extends _IrVerb {
  @override
  String get apiCommand => 'ir.status';

  @override
  final name = 'status';

  @override
  final description =
      'Whether this phone has an IR blaster, and what can send infrared.';

  @override
  String get invocation => 'omni ir status';

  @override
  Future<int> run() {
    rest(0);
    return handle('ir.status', {});
  }
}

class _IrSend extends _IrVerb {
  @override
  String get apiCommand => 'ir.send';

  _IrSend() {
    argParser
      ..addOption('digits', help: 'A channel number to send instead of a key.')
      ..addOption('repeats', help: 'Repeat frames, as a held key (0 to 20).');
  }

  @override
  final name = 'send';

  @override
  final description = 'Send a key of an IR remote: omni ir send tv power';

  @override
  String get invocation => 'omni ir send ID KEY | omni ir send ID --digits N';

  @override
  Future<int> run() {
    final digits = argResults!.option('digits');
    final r = rest(digits == null ? 2 : 1);
    return handle('ir.send', {
      'id': r[0],
      if (digits == null) 'key': r[1],
      'digits': ?digits,
      'repeats': ?intOption('repeats'),
    });
  }
}

class _IrTest extends _IrVerb {
  @override
  String get apiCommand => 'ir.send';

  @override
  final name = 'test';

  @override
  final description =
      'Send one key of a codeset before adding the remote: omni ir test '
      'phone tv.samsung power';

  @override
  String get invocation => 'omni ir test SENDER CODESET KEY';

  @override
  Future<int> run() {
    final r = rest(3);
    return handle('ir.send', {'sender': r[0], 'codeset': r[1], 'key': r[2]});
  }
}

class _IrAc extends _IrVerb {
  @override
  String get apiCommand => 'ir.ac';

  _IrAc() {
    argParser
      ..addOption('power', allowed: ['on', 'off'])
      ..addOption('mode', allowed: ['auto', 'cool', 'dry', 'fan', 'heat'])
      ..addOption('temperature', help: 'Degrees C.')
      ..addOption('fan', allowed: ['auto', 'low', 'medium', 'high'])
      ..addOption('swing', allowed: ['on', 'off']);
  }

  @override
  final name = 'ac';

  @override
  final description =
      'Set an air conditioner: omni ir ac bedroom_ac --mode cool '
      '--temperature 24';

  @override
  String get invocation =>
      'omni ir ac ID [--power on|off] [--mode M] '
      '[--temperature T] [--fan F] [--swing on|off]';

  @override
  Future<int> run() {
    final r = rest(1);
    bool? onOff(String name) => switch (argResults!.option(name)) {
      'on' => true,
      'off' => false,
      _ => null,
    };
    return handle('ir.ac', {
      'id': r[0],
      'power': ?onOff('power'),
      'mode': ?argResults!.option('mode'),
      'temperature': ?intOption('temperature'),
      'fan': ?argResults!.option('fan'),
      'swing': ?onOff('swing'),
    });
  }
}

class _IrRaw extends _IrVerb {
  @override
  String get apiCommand => 'ir.send.raw';

  @override
  final name = 'raw';

  @override
  final description =
      'Send on and off times as they are: omni ir raw phone 38000 '
      '9000,4500,560';

  @override
  String get invocation => 'omni ir raw SENDER FREQUENCY TIMES';

  @override
  Future<int> run() {
    final r = rest(3);
    final frequency = int.tryParse(r[1]);
    final times = [for (final t in r[2].split(',')) int.tryParse(t.trim())];
    if (frequency == null || times.contains(null)) {
      throw UsageException(
        'FREQUENCY is in Hz and TIMES are microseconds, comma separated',
        invocation,
      );
    }
    return handle('ir.send.raw', {
      'sender': r[0],
      'frequency': frequency,
      'pattern': times,
    });
  }
}

class _IrEncode extends _IrVerb {
  @override
  String get apiCommand => 'ir.encode';

  @override
  final name = 'encode';

  @override
  final description =
      'Print the carrier and times a key would send, without sending it.';

  @override
  String get invocation => 'omni ir encode CODESET KEY';

  @override
  Future<int> run() {
    final r = rest(2);
    return handle('ir.encode', {'codeset': r[0], 'key': r[1]});
  }
}

class _IrAdd extends _IrVerb {
  @override
  String get apiCommand => 'ir.add';

  _IrAdd() {
    argParser
      ..addOption('name')
      ..addOption('room')
      ..addOption('id');
  }

  @override
  final name = 'add';

  @override
  final description =
      'Add an IR remote: omni ir add tv.samsung phone --room "Living room"';

  @override
  String get invocation => 'omni ir add CODESET SENDER [--name N] [--room R]';

  @override
  Future<int> run() {
    final r = rest(2);
    return handle('ir.add', {
      'codeset': r[0],
      'sender': r[1],
      'name': ?argResults!.option('name'),
      'room': ?argResults!.option('room'),
      'id': ?argResults!.option('id'),
    });
  }
}

class _IrRemote extends _IrVerb {
  @override
  String get apiCommand => 'ir.remote';

  @override
  final name = 'remote';

  @override
  final description = 'Show an IR remote: its sender, code set and keys.';

  @override
  String get invocation => 'omni ir remote ID';

  @override
  Future<int> run() => handle('ir.remote', {'id': rest(1).single});
}
