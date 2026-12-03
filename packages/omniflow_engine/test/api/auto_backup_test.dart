import 'dart:convert';
import 'dart:io';

import 'package:omniflow_engine/omniflow_engine.dart'
    show InMemorySecretStore, MdnsDiscovery, OmniEngine;
import 'package:omniflow_engine/src/api/agent_policy.dart';
import 'package:omniflow_engine/src/api/api_error.dart';
import 'package:omniflow_engine/src/api/auto_backup.dart';
import 'package:omniflow_engine/src/api/hub_phone_session.dart';
import 'package:omniflow_engine/src/api/mode_commands.dart' show HomeFile;
import 'package:test/test.dart';

import '../devices/fake_mdns.dart';

void main() {
  late Directory home;
  late DateTime now;
  late List<Map<String, Object?>> events;
  late AutoBackup auto;

  AutoBackup make({bool hub = true}) => AutoBackup.withEvents(
    home,
    HomeFile(home),
    emit: events.add,
    track: (_) {},
    export: () async => {
      'backup': {'schema': 'omniflow.backup', 'at': now.toIso8601String()},
    },
    hubRunning: () => hub,
    clock: () => now,
  );

  setUp(() async {
    home = await Directory.systemTemp.createTemp('omni_auto_backup');
    now = DateTime(2026, 12, 2, 9);
    events = [];
    auto = make();
    await auto.open();
  });

  tearDown(() async {
    await auto.close();
    await home.delete(recursive: true);
  });

  List<String> names(Directory dir) =>
      [
          for (final f in dir.listSync().whereType<File>())
            f.uri.pathSegments.last,
        ]
        ..removeWhere((n) => !n.startsWith('omniflow-'))
        ..sort();

  Directory engineFolder() => Directory('${home.path}/backups');

  group('the schedule', () {
    test('daily: due at once, then again a day after the last', () async {
      expect(auto.isDue(now), isTrue);
      await auto.tick(now);
      expect(names(engineFolder()), ['omniflow-2026-12-02.json']);
      now = now.add(const Duration(hours: 23));
      await auto.tick(now);
      expect(names(engineFolder()), hasLength(1));
      now = now.add(const Duration(hours: 1));
      await auto.tick(now);
      expect(names(engineFolder()), [
        'omniflow-2026-12-02.json',
        'omniflow-2026-12-03.json',
      ]);
    });

    test('weekly: nothing for six days, then one on the seventh', () async {
      await auto.set({'every': 'weekly'});
      await auto.tick(now);
      for (var day = 1; day < 7; day++) {
        await auto.tick(now.add(Duration(days: day)));
      }
      expect(names(engineFolder()), hasLength(1));
      final week = now.add(const Duration(days: 7));
      expect(auto.nextDue(now), week);
      await auto.tick(week);
      expect(names(engineFolder()), [
        'omniflow-2026-12-02.json',
        'omniflow-2026-12-09.json',
      ]);
      final got = await auto.get(const {});
      expect((got['every'], got['everyHours']), ('weekly', 168));
    });

    test('off, or with the hub stopped, nothing is written', () async {
      await auto.set({'on': false});
      await auto.tick(now);
      expect(engineFolder().existsSync(), isFalse);
      await auto.close();
      auto = make(hub: false);
      await auto.open();
      expect(auto.on, isFalse, reason: 'off stays off after a restart');
      await auto.set({'on': true});
      await auto.tick(now);
      expect(engineFolder().existsSync(), isFalse);
    });

    test('the schedule, keep and target survive a restart', () async {
      final mine = await Directory('${home.path}/mine').create();
      await auto.set({
        'every': 'weekly',
        'keep': 3,
        'target': {'kind': 'folder', 'path': mine.path},
      });
      await auto.close();
      auto = make();
      await auto.open();
      expect(auto.schedule, BackupEvery.weekly);
      expect(auto.keep, 3);
      expect(auto.target.path, mine.absolute.path);
      final saved = jsonDecode(
        File('${home.path}/home.json').readAsStringSync(),
      );
      expect((saved['autoBackup'] as Map)['every'], 'weekly');
    });

    test('a bad value changes nothing', () async {
      Future<String> fails(Map<String, Object?> args) async {
        try {
          await auto.set(args);
        } on ApiError catch (e) {
          return e.type;
        }
        fail('$args was taken');
      }

      expect(await fails({'every': 'hourly'}), 'invalid');
      expect(await fails({'keep': 0}), 'invalid');
      expect(await fails({'keep': 101}), 'invalid');
      expect(await fails({'every': 'weekly', 'keep': 'ten'}), 'invalid');
      expect(
        await fails({
          'target': {'kind': 'cloud'},
        }),
        'invalid',
      );
      expect(auto.schedule, BackupEvery.daily);
      expect(auto.keep, autoBackupKeep);
    });
  });

  group('keep the last N', () {
    test('in the engine folder', () async {
      final dir = await engineFolder().create();
      for (var d = 1; d <= 9; d++) {
        File('${dir.path}/omniflow-2026-11-0$d.json').writeAsStringSync('{}');
      }
      File('${dir.path}/notes.txt').writeAsStringSync('mine');
      await auto.set({'keep': 4, 'now': true});
      expect(names(dir), [
        'omniflow-2026-11-07.json',
        'omniflow-2026-11-08.json',
        'omniflow-2026-11-09.json',
        'omniflow-2026-12-02.json',
      ]);
      expect(File('${dir.path}/notes.txt').existsSync(), isTrue);
    });

    test('in a desktop folder, each file 0600', () async {
      final mine = await Directory('${home.path}/Backups of mine').create();
      for (var d = 1; d <= 5; d++) {
        File('${mine.path}/omniflow-2026-11-0$d.json').writeAsStringSync('{}');
      }
      await auto.set({
        'keep': 2,
        'target': {'kind': 'folder', 'path': mine.path},
      });
      await auto.backup(now);
      expect(names(mine), [
        'omniflow-2026-11-05.json',
        'omniflow-2026-12-02.json',
      ]);
      final copy = File('${mine.path}/omniflow-2026-12-02.json');
      expect(jsonDecode(copy.readAsStringSync())['schema'], 'omniflow.backup');
      if (!Platform.isWindows) {
        expect((await copy.stat()).mode & 0x1ff, 0x180);
      }
      final got = await auto.get(const {});
      final status = got['copy'] as Map;
      expect(status['file'], 'omniflow-2026-12-02.json');
      expect(status['error'], isNull);
      expect(names(engineFolder()), hasLength(1));
    });
  });

  group('the desktop folder', () {
    test('must be a whole path to a folder that exists', () async {
      expect(await backupFolderProblem('backups'), contains('whole path'));
      expect(
        await backupFolderProblem('${home.path}/a/../b'),
        contains('cannot go up'),
      );
      expect(
        await backupFolderProblem('${home.path}/missing'),
        contains('There is no folder'),
      );
      expect(await backupFolderProblem(home.path), isNull);
    });

    test('that other users cannot write', () async {
      if (Platform.isWindows) return;
      final shared = await Directory('${home.path}/shared').create();
      await Process.run('/bin/chmod', ['777', shared.path]);
      expect(await backupFolderProblem(shared.path), contains('Other people'));
      try {
        await auto.set({
          'target': {'kind': 'folder', 'path': shared.path},
        });
        fail('a shared folder was taken');
      } on ApiError catch (e) {
        expect(e.message, contains('Pick a folder of your own'));
      }
      expect(auto.target.kind, BackupTargetKind.engine);
    });

    test(
      'a folder that went away is the copy problem, not the backup',
      () async {
        final mine = await Directory('${home.path}/gone').create();
        await auto.set({
          'target': {'kind': 'folder', 'path': mine.path},
        });
        await mine.delete();
        await auto.backup(now);
        expect(auto.lastError, isNull);
        expect(names(engineFolder()), hasLength(1));
        expect(
          ((await auto.get(const {}))['copy'] as Map)['error'],
          contains('There is no folder'),
        );
      },
    );
  });

  group('a phone folder or the share sheet', () {
    test(
      'backup.done says where the app copies it to and how many to keep',
      () async {
        await auto.set({
          'keep': 5,
          'target': {
            'kind': 'device_folder',
            'uri': 'content://tree/primary%3ADownload',
            'label': 'Download/OmniFlow',
          },
        });
        await auto.backup(now);
        final done = events.lastWhere((e) => e['event'] == 'backup.done');
        expect(done['name'], 'omniflow-2026-12-02.json');
        expect(done['keep'], 5);
        expect((done['target'] as Map)['kind'], 'device_folder');
        expect(
          (done['target'] as Map)['uri'],
          'content://tree/primary%3ADownload',
        );
      },
    );

    test('the copy report is kept, with the problem in plain words', () async {
      await auto.set({
        'target': {'kind': 'device_folder', 'uri': 'content://tree/x'},
      });
      expect(auto.target.label, 'the folder you picked');
      await auto.backup(now);
      now = now.add(const Duration(minutes: 1));
      var got = await auto.copied({
        'ok': true,
        'file': 'omniflow-2026-12-02.json',
      });
      expect((got['copy'] as Map)['file'], 'omniflow-2026-12-02.json');
      expect((got['copy'] as Map)['at'], now.toUtc().toIso8601String());
      got = await auto.copied({
        'ok': false,
        'error': 'OmniFlow can no longer write in that folder. Pick it again',
      });
      expect((got['copy'] as Map)['error'], contains('Pick it again'));
      await auto.close();
      auto = make();
      await auto.open();
      expect(auto.copyError, contains('Pick it again'));
      expect(events.where((e) => e['event'] == 'backup.changed'), isNotEmpty);
    });

    test('a report is checked', () async {
      Future<String> fails(Map<String, Object?> args) async {
        try {
          await auto.copied(args);
        } on ApiError catch (e) {
          return e.message;
        }
        fail('$args was taken');
      }

      expect(await fails({'ok': true}), contains('which the engine writes'));
      await auto.set({
        'target': {'kind': 'share'},
      });
      expect(await fails({'ok': 'yes'}), contains('ok must be'));
      expect(await fails({'ok': false}), contains('what went wrong'));
      expect(
        await fails({'ok': true, 'file': '../etc/passwd'}),
        contains('name of an OmniFlow backup'),
      );
    });

    test('a new target forgets the last copy of the old one', () async {
      await auto.set({
        'target': {'kind': 'share'},
      });
      await auto.copied({'ok': false, 'error': 'Nothing took the file'});
      await auto.set({
        'target': {'kind': 'device_folder', 'uri': 'content://tree/y'},
      });
      expect(auto.copyError, isNull);
      expect(auto.copyAt, isNull);
    });
  });

  group('who may choose where backups go', () {
    test('an agent may switch backups on, but not choose the target', () {
      expect(
        agentRefusal('backup.auto.set', {'on': true}, AgentAccess.setup),
        isNull,
      );
      expect(
        agentRefusal('backup.auto.set', {
          'target': {'kind': 'folder', 'path': '/tmp'},
        }, AgentAccess.setup),
        contains('for the user only'),
      );
      expect(
        agentRefusal('backup.auto.copied', {'ok': true}, AgentAccess.setup),
        contains('for the user only'),
      );
    });

    test('a phone may not point the hub at a folder', () {
      expect(phoneBackupTargetRefusal(null), isNull);
      expect(phoneBackupTargetRefusal({'kind': 'engine'}), isNull);
      for (final kind in ['folder', 'device_folder', 'share']) {
        expect(
          phoneBackupTargetRefusal({'kind': kind, 'path': '/Users'}),
          contains('on the Mac'),
        );
      }
    });
  });

  group('through the engine', () {
    late Directory engineHome;
    late OmniEngine engine;
    setUp(() async {
      engineHome = await Directory.systemTemp.createTemp('omni_backup_e2e');
      engine = await OmniEngine.open(
        home: engineHome,
        secrets: InMemorySecretStore(),
        mdns: MdnsDiscovery(client: () => FakeMdns(const [])),
      );
    });
    tearDown(() async {
      await engine.close();
      await engineHome.delete(recursive: true);
    });

    test('a schedule and a phone folder, then the copy report', () async {
      final set = await engine.handle('backup.auto.set', {
        'every': 'weekly',
        'keep': 3,
        'target': {
          'kind': 'device_folder',
          'uri': 'content://tree/a',
          'label': 'Download/OmniFlow',
        },
        'now': true,
      });
      expect(set['ok'], isTrue, reason: '$set');
      expect((set['every'], set['keep']), ('weekly', 3));
      final copied = await engine.handle('backup.auto.copied', {
        'ok': true,
        'file': autoBackupFileName(DateTime.now()),
      });
      expect(copied['ok'], isTrue, reason: '$copied');
      expect((copied['copy'] as Map)['error'], isNull);
    });

    test('agent.call cannot choose the target', () async {
      await engine.handle('agent.access.set', {'access': 'setup'});
      final r = await engine.handle('agent.call', {
        'command': 'backup.auto.set',
        'args': {
          'target': {'kind': 'folder', 'path': engineHome.path},
        },
      });
      expect((r['error'] as Map)['type'], 'needs_user');
      final on = await engine.handle('agent.call', {
        'command': 'backup.auto.set',
        'args': {'every': 'weekly'},
      });
      expect(on['ok'], isTrue, reason: '$on');
    });
  });
}
