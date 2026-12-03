import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'api_error.dart';
import 'command_args.dart';
import 'engine_core.dart';
import 'mode_commands.dart' show HomeFile;

/// How many automatic backups are kept when the user has not said.
const autoBackupKeep = 14;

/// The fewest and most backups the user may keep.
const autoBackupKeepMin = 1;
const autoBackupKeepMax = 100;

/// How long after one automatic backup the next is due, by default.
const autoBackupEvery = Duration(days: 1);

/// How often an automatic backup is written.
enum BackupEvery {
  daily(Duration(days: 1)),
  weekly(Duration(days: 7));

  const BackupEvery(this.gap);

  /// How long after one backup the next is due.
  final Duration gap;

  static BackupEvery? parse(Object? name) =>
      values.where((e) => e.name == name).firstOrNull;
}

/// Where each automatic backup goes besides the engine's own folder.
enum BackupTargetKind {
  /// Only the engine's own `backups/` folder.
  engine,

  /// A folder on this computer, which the engine writes itself.
  folder,

  /// A folder on the phone the user picked in the system folder picker.
  /// The app copies each new backup there and reports back.
  deviceFolder('device_folder'),

  /// The app offers each new backup in the share sheet.
  share;

  const BackupTargetKind([this._wire]);

  final String? _wire;

  String get wire => _wire ?? name;

  static BackupTargetKind? parse(Object? name) =>
      values.where((k) => k.wire == name).firstOrNull;
}

/// Where backups go: [kind], the folder [path] for a [BackupTargetKind.folder],
/// and for a phone folder the app's [uri] for it with the [label] the user
/// reads ("Downloads/OmniFlow").
class BackupTarget {
  const BackupTarget(this.kind, {this.path, this.uri, this.label});

  static const engineOnly = BackupTarget(BackupTargetKind.engine);

  final BackupTargetKind kind;
  final String? path;
  final String? uri;
  final String? label;

  /// The app copies or offers the file, not the engine.
  bool get appCopies =>
      kind == BackupTargetKind.deviceFolder || kind == BackupTargetKind.share;

  Map<String, Object?> toJson() => {
    'kind': kind.wire,
    'path': ?path,
    'uri': ?uri,
    'label': ?label,
  };

  /// A saved target, or [engineOnly] for anything that does not read.
  static BackupTarget fromJson(Object? json) {
    if (json is! Map) return engineOnly;
    final kind = BackupTargetKind.parse(json['kind']);
    if (kind == null) return engineOnly;
    String? text(String key) =>
        json[key] is String ? json[key] as String : null;
    return BackupTarget(
      kind,
      path: text('path'),
      uri: text('uri'),
      label: text('label'),
    );
  }
}

final _backupName = RegExp(r'omniflow-\d{4}-\d{2}-\d{2}\.json$');

/// `omniflow-2026-12-02.json`: the name of the backup written on [now]'s
/// day, the same in the engine's folder and wherever it is copied.
String autoBackupFileName(DateTime now) =>
    'omniflow-${now.toIso8601String().substring(0, 10)}.json';

/// Why [path] cannot hold backups, or null when it can: it must be an
/// absolute path to a folder that exists, that this user can write, and
/// that no other user can write.
Future<String?> backupFolderProblem(String path) async {
  if (!path.startsWith('/') && !RegExp(r'^[A-Za-z]:[\\/]').hasMatch(path)) {
    return 'Pick the whole path of a folder, starting at /';
  }
  if (path.split(RegExp(r'[\\/]')).contains('..')) {
    return 'The folder path cannot go up with ..';
  }
  final dir = Directory(path);
  if (!await dir.exists()) return 'There is no folder at $path';
  final stat = await dir.stat();
  if (!Platform.isWindows && stat.mode & 0x12 != 0) {
    return 'Other people on this computer can write in $path, so a backup '
        'there could be changed. Pick a folder of your own';
  }
  final probe = File('${dir.absolute.path}/.omniflow-write-check.$pid');
  try {
    await probe.writeAsString('');
    await probe.delete();
  } on FileSystemException {
    return 'OmniFlow cannot write in $path. Pick a folder you can write to';
  }
  return null;
}

/// The automatic backup: a `config.export` into the engine home's
/// `backups/` folder, daily or weekly while the hub runs, so a lost or reset
/// phone does not lose the home. The folder is 0700 and each file 0600,
/// since a backup holds every place, person and automation. The newest
/// [keep] are kept.
///
/// Each backup can also go to one place the user picked once
/// ([BackupTarget]): a folder on this computer, which the engine writes and
/// prunes itself; a folder on the phone, or the share sheet, which the app
/// does when it hears `backup.done` and reports with `backup.auto.copied`.
/// The schedule, the target and the last copy are kept in `home.json`.
///
/// - `backup.auto.get`: whether it is on, how often, how many are kept,
///   where they go, the last backup and copy, and the ones kept.
/// - `backup.auto.set {on?, every?, keep?, target?, now?}`: changes them,
///   and with `now: true` writes one now.
/// - `backup.auto.copied {ok, file?, error?}`: the app copied the newest
///   backup to the phone folder or offered it, or could not.
class AutoBackup {
  AutoBackup(
    EngineCore core,
    Directory home,
    HomeFile file, {
    required Future<Map<String, Object?>> Function() export,
    bool Function()? hubRunning,
    Duration every = const Duration(hours: 1),
    DateTime Function()? clock,
  }) : this.withEvents(
         home,
         file,
         emit: core.emit,
         track: core.track,
         export: export,
         hubRunning: hubRunning,
         every: every,
         clock: clock,
       );

  /// For tests: [emit] takes the events and [track] the background work.
  AutoBackup.withEvents(
    Directory home,
    this._file, {
    required this._emit,
    required this._track,
    required this.export,
    bool Function()? hubRunning,
    this.every = const Duration(hours: 1),
    DateTime Function()? clock,
  }) : folder = Directory('${home.absolute.path}/backups'),
       _clock = clock ?? DateTime.now,
       _hubRunning = hubRunning ?? (() => true);

  final void Function(Map<String, Object?> event) _emit;
  final void Function(Future<void> work) _track;
  final HomeFile _file;
  final DateTime Function() _clock;

  /// What `config.export` replies.
  final Future<Map<String, Object?>> Function() export;
  final bool Function() _hubRunning;

  /// Where the engine's own copies go.
  final Directory folder;

  /// How often it looks whether one is due.
  final Duration every;

  static const _key = 'autoBackup';

  var on = true;
  var schedule = BackupEvery.daily;
  var keep = autoBackupKeep;
  var target = BackupTarget.engineOnly;
  DateTime? lastAt;
  String? lastFile;
  String? lastError;

  /// The last copy to the [target]: when, which file, and the problem in
  /// plain words when it failed.
  DateTime? copyAt;
  String? copyFile;
  String? copyError;
  Timer? _timer;
  Future<Map<String, Object?>>? _running;

  Map<String, CommandHandler> get commands => {
    'backup.auto.get': get,
    'backup.auto.set': set,
    'backup.auto.copied': copied,
  };

  Future<void> open() async {
    final saved = (await _file.read())[_key];
    if (saved is Map) {
      String? text(String key) =>
          saved[key] is String ? saved[key] as String : null;
      on = saved['on'] != false;
      schedule = BackupEvery.parse(saved['every']) ?? BackupEvery.daily;
      final kept = saved['keep'];
      keep =
          kept is int && kept >= autoBackupKeepMin && kept <= autoBackupKeepMax
          ? kept
          : autoBackupKeep;
      target = BackupTarget.fromJson(saved['target']);
      lastAt = DateTime.tryParse('${saved['lastAt']}');
      lastFile = text('lastFile');
      lastError = text('lastError');
      final copy = saved['copy'];
      if (copy is Map) {
        copyAt = DateTime.tryParse('${copy['at']}');
        copyFile = copy['file'] is String ? copy['file'] as String : null;
        copyError = copy['error'] is String ? copy['error'] as String : null;
      }
    }
    _timer = Timer.periodic(every, (_) => _track(tick(_clock())));
  }

  Future<void> close() async {
    _timer?.cancel();
    _timer = null;
    await _running;
  }

  /// When the next backup is due: now when none was written yet.
  DateTime nextDue(DateTime now) {
    final last = lastAt;
    return last == null ? now : last.add(schedule.gap);
  }

  /// Whether a backup is due at [now].
  bool isDue(DateTime now) => !nextDue(now).isAfter(now);

  /// Writes a backup when one is due at [now] and the hub runs.
  Future<void> tick(DateTime now) async {
    if (!on || !_hubRunning() || !isDue(now)) return;
    try {
      await backup(now);
    } catch (_) {
      // backup kept the reason in lastError.
    }
  }

  /// One backup now, named by [now]'s date. A second call while one is
  /// being written waits for it.
  Future<Map<String, Object?>> backup(DateTime now) =>
      _running ??= _backup(now).whenComplete(() => _running = null);

  Future<Map<String, Object?>> _backup(DateTime now) async {
    try {
      final result = await export();
      final backup = result['backup'];
      if (backup is! Map) throw StateError('the export held no backup');
      final text = '${const JsonEncoder.withIndent('  ').convert(backup)}\n';
      await _privateFolder();
      final name = autoBackupFileName(now);
      final file = File('${folder.path}/$name');
      await _writePrivate(file, text);
      final removed = await _prune(folder);
      lastAt = now;
      lastFile = file.path;
      lastError = null;
      if (target.kind == BackupTargetKind.folder) {
        await _copyToFolder(name, text, now);
      }
      await _save();
      _emit({
        'event': 'backup.done',
        'file': file.path,
        'name': name,
        'at': _iso(now),
        'keep': keep,
        'target': target.toJson(),
      });
      return {'file': file.path, 'at': _iso(now), 'removed': removed};
    } catch (e) {
      lastError = e is ApiError ? e.message : '$e';
      await _save();
      _emit({'event': 'backup.failed', 'error': lastError});
      rethrow;
    }
  }

  /// Writes [text] to [file] through a 0600 temporary file, so no other
  /// user can read it at any moment.
  static Future<void> _writePrivate(File file, String text) async {
    final temp = File('${file.path}.$pid.tmp');
    await temp.writeAsString('');
    await _chmod('600', temp.path);
    await temp.writeAsString(text, flush: true);
    await temp.rename(file.path);
  }

  /// The desktop folder the user picked: the same file there, and the
  /// oldest past [keep] removed. A folder that went away or cannot be
  /// written is the copy's problem, not the backup's.
  Future<void> _copyToFolder(String name, String text, DateTime now) async {
    final path = target.path;
    if (path == null) return;
    final problem = await backupFolderProblem(path);
    if (problem != null) {
      copyError = problem;
      return;
    }
    try {
      await _writePrivate(File('$path/$name'), text);
      await _prune(Directory(path));
      copyAt = now;
      copyFile = name;
      copyError = null;
    } on FileSystemException catch (e) {
      copyError = 'The backup could not be written in $path: ${e.message}';
    }
  }

  /// Deletes the OmniFlow backups in [dir] past the newest [keep], and
  /// says which went.
  Future<List<String>> _prune(Directory dir) async {
    final removed = <String>[];
    for (final old in _kept(dir).skip(keep)) {
      await old.delete();
      removed.add(old.path);
    }
    return removed;
  }

  /// The backups in [dir], newest first.
  static List<File> _kept(Directory dir) {
    if (!dir.existsSync()) return const [];
    return [
      for (final f in dir.listSync().whereType<File>())
        if (_backupName.hasMatch(f.path)) f,
    ]..sort((a, b) => b.path.compareTo(a.path));
  }

  Future<void> _privateFolder() async {
    if (!await folder.exists()) await folder.create(recursive: true);
    if ((await folder.stat()).mode & 0x3f != 0) {
      await _chmod('700', folder.path);
    }
  }

  Future<void> _save() => _file.update({
    _key: {
      'on': on,
      'every': schedule.name,
      'keep': keep,
      'target': target.toJson(),
      'lastAt': ?lastAt?.toUtc().toIso8601String(),
      'lastFile': ?lastFile,
      'lastError': ?lastError,
      if (copyAt != null || copyError != null)
        'copy': {
          'at': ?copyAt?.toUtc().toIso8601String(),
          'file': ?copyFile,
          'error': ?copyError,
        },
    },
  });

  static String _iso(DateTime t) => t.toUtc().toIso8601String();

  /// What `engine.status` says of it.
  Map<String, Object?> statusJson() => {
    'autoBackup': on,
    'lastBackup': ?lastAt?.toUtc().toIso8601String(),
  };

  Future<Map<String, Object?>> get(Map<String, Object?> _) async {
    final now = _clock();
    return {
      'on': on,
      'every': schedule.name,
      'everyHours': schedule.gap.inHours,
      'keep': keep,
      'folder': folder.path,
      'target': target.toJson(),
      if (on) 'nextAt': _iso(nextDue(now)),
      'lastAt': ?lastAt?.toUtc().toIso8601String(),
      'lastFile': ?lastFile,
      'lastError': ?lastError,
      if (target.kind != BackupTargetKind.engine)
        'copy': {
          'at': ?copyAt?.toUtc().toIso8601String(),
          'file': ?copyFile,
          'error': ?copyError,
        },
      'backups': [
        for (final f in _kept(folder))
          {'file': f.path, 'bytes': f.lengthSync()},
      ],
    };
  }

  /// `{on?, every?, keep?, target?, now?}`. Every value is checked before
  /// any is kept, so a bad one changes nothing.
  Future<Map<String, Object?>> set(Map<String, Object?> args) async {
    for (final key in const ['on', 'now']) {
      if (args[key] != null && args[key] is! bool) {
        throw ApiError('invalid', '$key must be true or false');
      }
    }
    BackupEvery? every;
    if (args['every'] != null) {
      every = BackupEvery.parse(args['every']);
      if (every == null) {
        throw ApiError('invalid', 'every must be daily or weekly');
      }
    }
    final kept = args['keep'];
    if (kept != null &&
        (kept is! int ||
            kept < autoBackupKeepMin ||
            kept > autoBackupKeepMax)) {
      throw ApiError(
        'invalid',
        'keep must be a whole number from $autoBackupKeepMin to '
            '$autoBackupKeepMax',
      );
    }
    final next = args['target'] == null
        ? null
        : await _targetOf(objectArg(args, 'target'));
    if (args['on'] case final bool value) on = value;
    if (every != null) schedule = every;
    if (kept is int) keep = kept;
    if (next != null) {
      final moved = _canonical(next) != _canonical(target);
      target = next;
      if (moved) {
        copyAt = null;
        copyFile = null;
        copyError = null;
      }
    }
    await _save();
    if (kept is int) await _prune(folder);
    _emit({'event': 'backup.changed'});
    Map<String, Object?>? written;
    if (args['now'] == true) {
      try {
        written = await backup(_clock());
      } catch (_) {
        throw ApiError('unavailable', 'Could not write the backup: $lastError');
      }
    }
    return {...await get(const {}), 'written': ?written};
  }

  static String _canonical(BackupTarget t) => jsonEncode(t.toJson());

  Future<BackupTarget> _targetOf(Map<String, Object?> json) async {
    final kind = BackupTargetKind.parse(json['kind']);
    if (kind == null) {
      throw ApiError(
        'invalid',
        'target kind must be one of '
            '${BackupTargetKind.values.map((k) => k.wire).join(', ')}',
      );
    }
    for (final key in json.keys) {
      if (!const {'kind', 'path', 'uri', 'label'}.contains(key)) {
        throw ApiError('invalid', 'target takes kind, path, uri and label');
      }
    }
    switch (kind) {
      case BackupTargetKind.engine || BackupTargetKind.share:
        return BackupTarget(kind);
      case BackupTargetKind.folder:
        final path = optStringArg(json, 'path')?.trim();
        if (path == null || path.isEmpty) {
          throw ApiError('invalid', 'a folder target needs its path');
        }
        if (await backupFolderProblem(path) case final problem?) {
          throw ApiError('invalid', problem);
        }
        return BackupTarget(
          kind,
          path: Directory(path).absolute.path,
          label: optStringArg(json, 'label') ?? path,
        );
      case BackupTargetKind.deviceFolder:
        final uri = optStringArg(json, 'uri')?.trim();
        if (uri == null || uri.isEmpty) {
          throw ApiError('invalid', 'a phone folder target needs its uri');
        }
        final label = optStringArg(json, 'label')?.trim();
        return BackupTarget(
          kind,
          uri: uri,
          label: label == null || label.isEmpty
              ? 'the folder you picked'
              : label,
        );
    }
  }

  /// `{ok, file?, error?}`: the app's copy of the newest backup to the
  /// phone folder, or its offer in the share sheet, worked or did not.
  Future<Map<String, Object?>> copied(Map<String, Object?> args) async {
    final ok = args['ok'];
    if (ok is! bool) throw ApiError('invalid', 'ok must be true or false');
    if (!target.appCopies) {
      throw ApiError(
        'invalid',
        'backups go to ${target.kind.wire}, which the engine writes itself',
      );
    }
    final file = optStringArg(args, 'file');
    if (file != null && !_backupName.hasMatch(file)) {
      throw ApiError('invalid', 'file must be the name of an OmniFlow backup');
    }
    final error = optStringArg(args, 'error')?.trim();
    if (!ok && (error == null || error.isEmpty)) {
      throw ApiError('invalid', 'say what went wrong in error');
    }
    copyAt = _clock();
    copyFile = file ?? copyFile;
    copyError = ok ? null : error;
    await _save();
    _emit({'event': 'backup.changed'});
    return get(const {});
  }
}

Future<void> _chmod(String mode, String path) async {
  if (Platform.isWindows) return;
  // Android keeps chmod in /system/bin.
  final chmod = File('/bin/chmod').existsSync()
      ? '/bin/chmod'
      : '/system/bin/chmod';
  final result = await Process.run(chmod, [mode, path]);
  if (result.exitCode != 0) {
    throw FileSystemException('cannot set mode $mode', path);
  }
}
