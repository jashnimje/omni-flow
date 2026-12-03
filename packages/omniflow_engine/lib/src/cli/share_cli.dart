import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';

import 'api_verb.dart';
import 'omni_command_runner.dart';
import 'one_shot.dart';

/// `omni share`: one automation, or a saved template, as a file to give
/// someone, and their files read back in.
class ShareCommand extends Command<int> {
  ShareCommand() {
    for (final c in [
      _ShareVerb(
        'export',
        'Write one automation to a file to share: omni share export ID '
            '[--out FILE]. Without --out it prints the file.',
        'automation.export',
        'ID [--out FILE]',
      ),
      _ShareVerb(
        'import',
        'Add an automation from a shared file. It is saved as someone '
            'else\'s: a step that runs commands waits for your approval. '
            '--check says what it would add and what is missing, and '
            '--use THEIRS=YOURS points one of its things at one of yours.',
        'automation.import',
        'FILE [--check] [--use THEIRS=YOURS]...',
        reads: true,
      ),
      _ShareVerb(
        'templates',
        'The templates you saved or imported, beside the built-in ones.',
        'automation.templates',
        '',
      ),
      _ShareVerb(
        'save-template',
        'Make a template from a rule, with a blank for each thing and time '
            'it names: omni share save-template ID [--name NAME]',
        'automation.template.save',
        'ID [--name NAME]',
      ),
      _ShareVerb(
        'remove-template',
        'Remove a template you saved or imported.',
        'automation.template.remove',
        'ID',
      ),
      _ShareVerb(
        'export-template',
        'Write a saved template to a file to share.',
        'automation.template.export',
        'ID [--out FILE]',
      ),
      _ShareVerb(
        'import-template',
        'Add a template from a shared file. What you save from it waits '
            'for your approval where it runs commands.',
        'automation.template.import',
        'FILE',
        reads: true,
      ),
    ]) {
      addSubcommand(c);
    }
  }

  @override
  final name = 'share';

  @override
  final description =
      'Share one automation or a template as a file, and add one from a '
      'file.';
}

class _ShareVerb extends Command<int> with SendsApiCommand {
  _ShareVerb(
    this.name,
    this.description,
    this.apiCommand,
    this._usage, {
    this.reads = false,
  }) {
    if (_usage.contains('--out')) {
      argParser.addOption('out', help: 'The file to write.');
    }
    if (_usage.contains('--name')) {
      argParser.addOption('name', help: 'The template\'s name.');
    }
    if (_usage.contains('--check')) {
      argParser
        ..addFlag(
          'check',
          negatable: false,
          help: 'Say what it would add, and add nothing.',
        )
        ..addMultiOption(
          'use',
          help: 'THEIRS=YOURS: use your thing for one the file names.',
        );
    }
  }

  @override
  final String name;
  @override
  final String description;
  @override
  final String apiCommand;
  final String _usage;

  /// Whether the one word is a file to read rather than an id.
  final bool reads;

  @override
  String get invocation => 'omni share $name $_usage'.trimRight();

  @override
  Future<int> run() async {
    final a = argResults!;
    final args = <String, Object?>{};
    if (_usage.startsWith('ID') || _usage.startsWith('FILE')) {
      if (a.rest.length != 1) {
        throw UsageException('needs ${_usage.split(' ').first}', invocation);
      }
      if (reads) {
        final file = File(a.rest.single);
        if (!await file.exists()) {
          throw UsageException('no file ${a.rest.single}', invocation);
        }
        args['text'] = await file.readAsString();
      } else {
        args['id'] = a.rest.single;
      }
    }
    if (_usage.contains('--name') && a.option('name') != null) {
      args['name'] = a.option('name');
    }
    if (_usage.contains('--check')) {
      if (a.flag('check')) args['check'] = true;
      final use = a.multiOption('use');
      if (use.isNotEmpty) {
        final things = <String, String>{};
        for (final pair in use) {
          final parts = pair.split('=');
          if (parts.length != 2) {
            throw UsageException('--use takes THEIRS=YOURS', invocation);
          }
          things[parts[0]] = parts[1];
        }
        args['things'] = things;
      }
    }
    final omni = runner! as OmniCommandRunner;
    final engine = await omni.connect();
    try {
      final result = await engine.handle(apiCommand, args);
      final out = _usage.contains('--out') ? a.option('out') : null;
      if (out != null && result['ok'] == true) {
        await File(out).writeAsString('${result['text']}\n');
        omni.out.writeln(jsonEncode({'ok': true, 'written': out}));
      } else {
        omni.out.writeln(const JsonEncoder.withIndent('  ').convert(result));
      }
      return result['ok'] == true ? 0 : 1;
    } finally {
      await closeOneShot(engine);
    }
  }
}
