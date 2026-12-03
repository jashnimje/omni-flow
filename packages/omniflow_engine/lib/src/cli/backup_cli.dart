import 'dart:convert';

import 'package:args/command_runner.dart';

import 'api_verb.dart';
import 'omni_command_runner.dart';
import 'one_shot.dart';

/// `omni config schedule [--every daily|weekly] [--keep N]
/// [--folder PATH | --engine-folder]`: how often the automatic backup is
/// written, how many are kept, and a folder on this computer each one is
/// also written to. Sends `backup.auto.set`, as the app does.
class BackupScheduleCommand extends Command<int> with SendsApiCommand {
  @override
  String get apiCommand => 'backup.auto.set';

  BackupScheduleCommand() {
    argParser
      ..addOption(
        'every',
        allowed: const ['daily', 'weekly'],
        help: 'How often a backup is written.',
      )
      ..addOption('keep', help: 'How many backups are kept, 1 to 100.')
      ..addOption(
        'folder',
        help:
            'A folder of your own on this computer that gets a copy of each '
            'backup. Its whole path.',
      )
      ..addFlag(
        'engine-folder',
        negatable: false,
        help: 'Keep backups only in the engine\'s own folder again.',
      );
  }

  @override
  String get name => 'schedule';

  @override
  String get description =>
      'How often the automatic backup runs, how many are kept, and a folder '
      'that gets a copy of each.';

  OmniCommandRunner get omni => runner! as OmniCommandRunner;

  @override
  Future<int> run() async {
    final a = argResults!;
    if (a.rest.isNotEmpty) throw UsageException('takes no words', usage);
    final folder = a.option('folder');
    if (folder != null && a.flag('engine-folder')) {
      throw UsageException('give --folder or --engine-folder, not both', usage);
    }
    final keepText = a.option('keep');
    final keep = keepText == null ? null : int.tryParse(keepText);
    if (keepText != null && keep == null) {
      throw UsageException('--keep must be a whole number', usage);
    }
    final args = <String, Object?>{
      'every': ?a.option('every'),
      'keep': ?keep,
      if (folder != null) 'target': {'kind': 'folder', 'path': folder},
      if (a.flag('engine-folder')) 'target': {'kind': 'engine'},
    };
    final engine = await omni.connect();
    try {
      final result = await engine.handle('backup.auto.set', args);
      omni.out.writeln(const JsonEncoder.withIndent('  ').convert(result));
      return result['ok'] == true ? 0 : 1;
    } finally {
      await closeOneShot(engine);
    }
  }
}
