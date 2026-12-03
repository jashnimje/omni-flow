import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:args/command_runner.dart';

import '../api/local_client.dart';
import '../media/media_types.dart';
import 'house_view.dart' show withoutHouseView;
import 'api_verb.dart';
import 'omni_command_runner.dart';
import 'one_shot.dart';

export '../media/media_types.dart' show guessMediaMime;

/// The three media verbs, `omni media`, `omni cast` and `omni sonos`, for
/// the runner to add.
List<Command<int>> mediaCliCommands() => [
  MediaCommand(),
  CastCommand(),
  SonosCommand(),
];

const _mediaUsage = '''
omni media state ID [--player P]
omni media control ID play|pause|toggle|stop|next|previous [--player P]
omni media control ID seek TIME      (seconds, or M:SS, or H:MM:SS)
omni media volume ID N|mute|unmute [--player P]
omni media browse ID [PARENT] [--query TEXT]
omni media play ID ITEM [--player P]
omni media players ID''';

const _castUsage = '''
omni cast targets
omni cast play ID URL [--mime M] [--title T]
omni cast play ID --file PATH [--mime M] [--title T] [--minutes N]
omni cast stop ID''';

const _sonosUsage = '''
omni sonos groups ID
omni sonos join ID TO          (ID plays with the group TO is in)
omni sonos leave ID
omni sonos announce ID --file PATH|--url URL|--say TEXT [--volume N]''';

/// Words and `--name value` options from [rest], with [options] the names
/// that take a value.
(List<String>, Map<String, String>) _split(
  List<String> rest,
  Set<String> options,
  String usage,
) {
  final words = <String>[];
  final values = <String, String>{};
  for (var i = 0; i < rest.length; i++) {
    final w = rest[i];
    if (options.contains(w)) {
      if (i + 1 >= rest.length) throw UsageException('$w needs a value', usage);
      values[w.substring(2)] = rest[++i];
    } else if (w.startsWith('--')) {
      throw UsageException('unknown option $w', usage);
    } else {
      words.add(w);
    }
  }
  return (words, values);
}

Future<int> _send(
  OmniCommandRunner omni,
  String command,
  Map<String, Object?> args,
) async {
  final engine = await omni.connect();
  try {
    final result = await engine.handle(command, args);
    omni.out.writeln(const JsonEncoder.withIndent('  ').convert(result));
    return result['ok'] == true ? 0 : 1;
  } finally {
    await closeOneShot(engine);
  }
}

/// `120`, `2:00` or `0:02:00` as milliseconds, or null.
int? parseMediaTime(String text) {
  final parts = text.split(':');
  if (parts.length > 3 || parts.any((p) => !RegExp(r'^\d+$').hasMatch(p))) {
    return null;
  }
  var seconds = 0;
  for (final p in parts) {
    seconds = seconds * 60 + int.parse(p);
  }
  return seconds * 1000;
}

/// `omni media VERB ID ...`: what plays on a TV, speaker or media player,
/// its keys and volume, and a media server's library and players.
class MediaCommand extends Command<int> implements ApiVerb {
  @override
  Iterable<String> get apiCommands => const [
    'media.state',
    'media.control',
    'media.volume',
    'media.browse',
    'media.play',
    'media.players',
  ];

  @override
  String get name => 'media';

  @override
  String get description =>
      'What plays on a TV, speaker or media player, its keys, seek and '
      'volume, and what a media server holds.';

  @override
  String get invocation => _mediaUsage;

  @override
  final ArgParser argParser = ArgParser.allowAnything();

  @override
  Future<int> run() async {
    final omni = runner! as OmniCommandRunner;
    final (words, options) = _split(argResults!.rest, const {
      '--player',
      '--query',
    }, _mediaUsage);
    if (words.length < 2) throw UsageException('needs a verb and ID', usage);
    final verb = words[0];
    final id = words[1];
    final more = words.sublist(2);
    final player = options['player'];
    switch (verb) {
      case 'state' when more.isEmpty:
        return _send(omni, 'media.state', {'id': id, 'player': ?player});
      case 'control' when more.isNotEmpty:
        final action = more[0];
        int? position;
        if (action == 'seek') {
          if (more.length != 2) {
            throw UsageException('seek needs a time', _mediaUsage);
          }
          position =
              parseMediaTime(more[1]) ??
              (throw UsageException(
                'a time is seconds, M:SS or H:MM:SS',
                _mediaUsage,
              ));
        } else if (more.length != 1) {
          throw UsageException('one action at a time', _mediaUsage);
        }
        return _send(omni, 'media.control', {
          'id': id,
          'action': action,
          'positionMs': ?position,
          'player': ?player,
        });
      case 'volume' when more.length == 1:
        final level = int.tryParse(more[0]);
        final Map<String, Object?> what = switch (more[0]) {
          'mute' => {'muted': true},
          'unmute' => {'muted': false},
          _ when level != null => {'level': level},
          _ => throw UsageException('volume is 0 to 100, mute or unmute', ''),
        };
        return _send(omni, 'media.volume', {
          'id': id,
          ...what,
          'player': ?player,
        });
      case 'browse' when more.length <= 1:
        return _send(omni, 'media.browse', {
          'id': id,
          'parent': ?more.firstOrNull,
          'query': ?options['query'],
        });
      case 'play' when more.length == 1:
        return _send(omni, 'media.play', {
          'id': id,
          'item': more[0],
          'player': ?player,
        });
      case 'players' when more.isEmpty:
        return _send(omni, 'media.players', {'id': id});
    }
    throw UsageException('unknown media verb', _mediaUsage);
  }
}

/// `omni cast ...`: plays a link, or a file from this computer, on a TV or
/// speaker.
class CastCommand extends Command<int> implements ApiVerb {
  @override
  Iterable<String> get apiCommands => const [
    'cast.targets',
    'cast.play',
    'cast.stop',
  ];

  @override
  String get name => 'cast';

  @override
  String get description =>
      'Play a link, or a photo, video or music file from this computer, on '
      'a TV or speaker. A file is served to that device alone while it '
      'plays.';

  @override
  String get invocation => _castUsage;

  @override
  final ArgParser argParser = ArgParser.allowAnything();

  @override
  Future<int> run() async {
    final omni = runner! as OmniCommandRunner;
    final (words, options) = _split(argResults!.rest, const {
      '--file',
      '--mime',
      '--title',
      '--minutes',
    }, _castUsage);
    final verb = words.firstOrNull;
    if (verb == 'targets' && words.length == 1) {
      return _send(omni, 'cast.targets', const {});
    }
    if (verb == 'stop' && words.length == 2) {
      return _send(omni, 'cast.stop', {'id': words[1]});
    }
    if (verb != 'play' || words.length < 2) {
      throw UsageException('unknown cast verb', _castUsage);
    }
    final id = words[1];
    final file = options['file'];
    final url = words.length == 3 ? words[2] : null;
    if ((file == null) == (url == null) || words.length > 3) {
      throw UsageException('give a URL or --file, not both', _castUsage);
    }
    final mime =
        options['mime'] ??
        guessMediaMime(file ?? Uri.tryParse(url!)?.path ?? '') ??
        (throw UsageException('say what it is with --mime', _castUsage));
    final minutes = options['minutes'] == null
        ? null
        : int.tryParse(options['minutes']!) ??
              (throw UsageException('--minutes is a number', _castUsage));
    final path = file == null ? null : File(file).absolute.path;
    if (path != null && !File(path).existsSync()) {
      throw UsageException('no file $file', _castUsage);
    }
    final engine = await omni.connect();
    try {
      final result = await engine.handle('cast.play', {
        'id': id,
        'url': ?url,
        'path': ?path,
        'mime': mime,
        'title': ?options['title'],
        'ttlMinutes': ?minutes,
      });
      omni.out.writeln(const JsonEncoder.withIndent('  ').convert(result));
      if (result['ok'] != true) return 1;
      if (path != null && withoutHouseView(engine) is InProcessConnection) {
        await _serveUntilStopped(omni, engine, id, result);
      }
      return 0;
    } finally {
      await closeOneShot(engine);
    }
  }

  /// The engine opened here serves the file, so the command stays until
  /// Ctrl-C or the file's time is up, then stops the cast.
  Future<void> _serveUntilStopped(
    OmniCommandRunner omni,
    EngineConnection engine,
    String id,
    Map<String, Object?> result,
  ) async {
    final expires = DateTime.tryParse('${result['expires']}');
    final left = expires == null
        ? const Duration(hours: 2)
        : expires.difference(DateTime.now());
    omni.out.writeln(
      '$id can fetch this file from this computer until you press Ctrl-C',
    );
    final stop = Completer<void>();
    final interrupt = ProcessSignal.sigint.watch().listen((_) {
      if (!stop.isCompleted) stop.complete();
    });
    final timer = Timer(left, () {
      if (!stop.isCompleted) stop.complete();
    });
    await stop.future;
    timer.cancel();
    await interrupt.cancel();
    final stopped = await engine.handle('cast.stop', {'id': id});
    omni.out.writeln(const JsonEncoder.withIndent('  ').convert(stopped));
  }
}

/// `omni sonos ...`: Sonos groups and announcements.
class SonosCommand extends Command<int> implements ApiVerb {
  @override
  Iterable<String> get apiCommands => const [
    'sonos.groups',
    'sonos.join',
    'sonos.leave',
    'sonos.announce',
  ];

  @override
  String get name => 'sonos';

  @override
  String get description =>
      'Sonos groups: list them, join and leave one, and play an '
      'announcement that puts back what was playing.';

  @override
  String get invocation => _sonosUsage;

  @override
  final ArgParser argParser = ArgParser.allowAnything();

  @override
  Future<int> run() async {
    final omni = runner! as OmniCommandRunner;
    final (words, options) = _split(argResults!.rest, const {
      '--file',
      '--url',
      '--say',
      '--volume',
    }, _sonosUsage);
    final verb = words.firstOrNull;
    switch (verb) {
      case 'groups' when words.length == 2:
        return _send(omni, 'sonos.groups', {'id': words[1]});
      case 'join' when words.length == 3:
        return _send(omni, 'sonos.join', {'id': words[1], 'to': words[2]});
      case 'leave' when words.length == 2:
        return _send(omni, 'sonos.leave', {'id': words[1]});
      case 'announce' when words.length == 2:
        final volume = options['volume'] == null
            ? null
            : int.tryParse(options['volume']!) ??
                  (throw UsageException('--volume is 0 to 100', _sonosUsage));
        final file = options['file'];
        return _send(omni, 'sonos.announce', {
          'id': words[1],
          'path': ?(file == null ? null : File(file).absolute.path),
          'url': ?options['url'],
          'speech': ?options['say'],
          'volume': ?volume,
        });
    }
    throw UsageException('unknown sonos verb', _sonosUsage);
  }
}
