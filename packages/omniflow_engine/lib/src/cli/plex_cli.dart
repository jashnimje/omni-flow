import 'dart:convert';

import 'package:args/command_runner.dart';

import 'api_verb.dart';
import 'omni_command_runner.dart';
import 'one_shot.dart';

/// `omni plex`: Plex Media Server helpers.
class PlexCommand extends Command<int> {
  PlexCommand({Duration poll = const Duration(seconds: 2)}) {
    addSubcommand(_PlexLink(poll));
  }

  @override
  final name = 'plex';

  @override
  final description = 'Plex Media Server.';
}

/// `omni plex link DEVICE`: links a Plex server device to your Plex account.
class _PlexLink extends Command<int> implements ApiVerb {
  @override
  Iterable<String> get apiCommands => const [
    'plex.link.start',
    'plex.link.finish',
  ];

  _PlexLink(this._poll) {
    argParser.addOption(
      'wait-seconds',
      defaultsTo: '300',
      help: 'How long to wait for you to sign in before giving up.',
    );
  }

  final Duration _poll;

  @override
  final name = 'link';

  @override
  final description =
      'Link a Plex server to your Plex account. OmniFlow prints a link: '
      'open it, sign in to Plex and allow OmniFlow. The token Plex then '
      'issues is kept in the secret store, and your password never passes '
      'through OmniFlow.';

  @override
  String get invocation => 'omni plex link DEVICE';

  @override
  Future<int> run() async {
    final rest = argResults!.rest;
    if (rest.length != 1) throw UsageException('needs one DEVICE', invocation);
    final wait = int.tryParse(argResults!.option('wait-seconds')!);
    if (wait == null || wait < 1) {
      throw UsageException('--wait-seconds is a whole number, 1 or more', '');
    }
    final omni = runner! as OmniCommandRunner;
    final engine = await omni.connect();
    try {
      final id = rest.single;
      final started = await engine.handle('plex.link.start', {'id': id});
      if (started['ok'] != true) {
        omni.out.writeln(const JsonEncoder.withIndent('  ').convert(started));
        return 1;
      }
      omni.out
        ..writeln('Open this link, sign in to Plex and allow OmniFlow:')
        ..writeln('  ${started['linkUrl']}')
        ..writeln('Code ${started['code']}, valid until ${started['expires']}.')
        ..writeln('Waiting for you to sign in...');
      final deadline = DateTime.now().add(Duration(seconds: wait));
      while (true) {
        final finished = await engine.handle('plex.link.finish', {'id': id});
        if (finished['ok'] == true) {
          omni.out.writeln('Linked. The Plex token is in the secret store.');
          return 0;
        }
        final error = finished['error'];
        final type = error is Map ? error['type'] : null;
        if (type != 'needs_user' || DateTime.now().isAfter(deadline)) {
          omni.out.writeln(
            const JsonEncoder.withIndent('  ').convert(finished),
          );
          return 1;
        }
        await Future<void>.delayed(_poll);
      }
    } finally {
      await closeOneShot(engine);
    }
  }
}
