import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omniflow_app/service/backup_folder.dart';
import 'package:omniflow_app/ui/settings/backup_page.dart';
import 'package:omniflow_app/ui/settings/backup_schedule.dart';
import 'package:omniflow_app/ui/shell/links.dart';

import 'automations_fixtures.dart' show tapKey;
import 'fake_engine.dart';
import 'screen_harness.dart';

/// A folder picker and copier that records what it was asked.
class FakeBackupFolder implements BackupFolder {
  FakeBackupFolder({this.picked, this.problem});

  PickedFolder? picked;
  String? problem;
  final copies = <Map<String, Object?>>[];
  final released = <String>[];

  @override
  Future<PickedFolder?> pick() async => picked;

  @override
  Future<String?> copy({
    required String uri,
    required String label,
    required String path,
    required String name,
    required int keep,
  }) async {
    copies.add({'uri': uri, 'path': path, 'name': name, 'keep': keep});
    return problem;
  }

  @override
  Future<bool> canWrite(String uri) async => problem == null;

  @override
  Future<void> release(String uri) async => released.add(uri);
}

Map<String, Object?> status({
  bool on = true,
  String every = 'daily',
  int keep = 14,
  Map<String, Object?> target = const {'kind': 'engine'},
  String? lastAt,
  Map<String, Object?>? copy,
  List<Map<String, Object?>> backups = const [],
}) => {
  'ok': true,
  'on': on,
  'every': every,
  'keep': keep,
  'target': target,
  'lastAt': ?lastAt,
  'copy': ?copy,
  'backups': backups,
};

void main() {
  final today = DateTime.now();
  final nineToday = DateTime(today.year, today.month, today.day, 9, 5);

  group('the status line', () {
    test('says when and where, in the phone\'s clock', () {
      final s = status(
        lastAt: nineToday.toUtc().toIso8601String(),
        target: {
          'kind': 'device_folder',
          'uri': 'u',
          'label': 'Download/OmniFlow',
        },
      );
      expect(autoBackupStatus(s), 'Last backup 09:05 to Download/OmniFlow');
      expect(
        autoBackupStatus(s, hour12: true),
        'Last backup 9:05 AM to Download/OmniFlow',
      );
      expect(
        autoBackupStatus(status(lastAt: nineToday.toIso8601String())),
        'Last backup 09:05, kept on this device',
      );
      expect(autoBackupStatus(status()), contains('No backup yet'));
      expect(autoBackupStatus(status(on: false)), startsWith('Off'));
    });

    test('a copy problem comes first, with its next step', () {
      final s = status(
        lastAt: nineToday.toIso8601String(),
        target: {'kind': 'device_folder', 'uri': 'u', 'label': 'Download'},
        copy: {'error': folderLostText('Download')},
      );
      expect(autoBackupStatus(s), contains('Pick the folder again'));
      expect(autoBackupHasProblem(s), isTrue);
    });
  });

  group('the schedule section', () {
    late FakeEngine engine;
    late FakeBackupFolder folder;
    setUp(() {
      engine = FakeEngine();
      folder = FakeBackupFolder();
      engine.answers['backup.auto.get'] = status(
        lastAt: nineToday.toIso8601String(),
      );
    });

    Future<void> open(WidgetTester tester, {List<String>? places}) =>
        pumpScreen(
          tester,
          engine,
          const BackupPage(),
          overrides: [
            backupFolderProvider.overrideWithValue(folder),
            if (places != null) backupPlacesProvider.overrideWithValue(places),
            desktopFolderPickerProvider.overrideWithValue(
              () async => '/Users/me/Backups',
            ),
          ],
        );

    testWidgets('shows the status, daily, keep 14, on this phone', (
      tester,
    ) async {
      await open(tester);
      expect(
        find.text('Last backup 09:05, kept on this device'),
        findsOneWidget,
      );
      expect(find.text('Every day'), findsOneWidget);
      expect(find.text('Backups kept'), findsOneWidget);
      expect(find.text('14'), findsOneWidget);
      for (final p in ['engine', 'device_folder', 'share']) {
        expect(find.byKey(ValueKey('backup-to-$p')), findsOneWidget);
      }
      expect(find.byKey(const ValueKey('backup-to-folder')), findsNothing);
    });

    testWidgets('weekly is one tap', (tester) async {
      await open(tester);
      await tapKey(tester, 'backup-every-weekly');
      expect(engine.callsOf('backup.auto.set').single.$2, {'every': 'weekly'});
    });

    testWidgets('a picked phone folder is kept and backed up to at once', (
      tester,
    ) async {
      folder.picked = (uri: 'content://tree/dl', label: 'Download/OmniFlow');
      await open(tester);
      await tapKey(tester, 'backup-to-device_folder');
      expect(engine.callsOf('backup.auto.set').single.$2, {
        'target': {
          'kind': 'device_folder',
          'uri': 'content://tree/dl',
          'label': 'Download/OmniFlow',
        },
        'now': true,
      });
    });

    testWidgets('closing the folder picker changes nothing', (tester) async {
      await open(tester);
      await tapKey(tester, 'backup-to-device_folder');
      expect(engine.callsOf('backup.auto.set'), isEmpty);
    });

    testWidgets('a lost folder shows as needing a look', (tester) async {
      engine.answers['backup.auto.get'] = status(
        lastAt: nineToday.toIso8601String(),
        target: {'kind': 'device_folder', 'uri': 'u', 'label': 'Download'},
        copy: {'error': folderLostText('Download')},
      );
      await open(tester);
      expect(find.text('Needs a look'), findsOneWidget);
      expect(find.textContaining('Pick the folder again'), findsOneWidget);
      expect(find.text('Download. Tap to pick another'), findsOneWidget);
    });

    testWidgets('off hides the schedule', (tester) async {
      engine.answers['backup.auto.get'] = status(on: false);
      await open(tester);
      expect(find.byKey(const ValueKey('backup-every')), findsNothing);
      await tapKey(tester, 'backup-auto-on');
      expect(engine.callsOf('backup.auto.set').single.$2, {'on': true});
    });

    testWidgets('on a computer, the folder is picked by path', (tester) async {
      await open(tester, places: const ['engine', 'folder']);
      expect(find.text('OmniFlow\'s own folder'), findsOneWidget);
      await tapKey(tester, 'backup-to-folder');
      expect(engine.callsOf('backup.auto.set').single.$2, {
        'target': {'kind': 'folder', 'path': '/Users/me/Backups'},
        'now': true,
      });
    });

    testWidgets('holds at 200% text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await open(tester);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('backup-to-share')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('backup-status')), findsOneWidget);
    });
  });

  testWidgets('the share link opens the share sheet for the newest backup', (
    tester,
  ) async {
    final engine = FakeEngine();
    engine.answers['backup.auto.get'] = status(
      target: {'kind': 'share'},
      backups: [
        {'file': '/data/omniflow/backups/omniflow-2026-12-02.json'},
        {'file': '/data/omniflow/backups/omniflow-2026-12-01.json'},
      ],
    );
    final shared = <String>[];
    await pumpScreen(
      tester,
      engine,
      const BackupPage(shareNewest: true),
      overrides: [
        shareFileProvider.overrideWithValue((p) async => shared.add(p)),
      ],
    );
    expect(shared, ['/data/omniflow/backups/omniflow-2026-12-02.json']);
    expect(
      ShellLink.parse('omniflow://open/settings/backup/share'),
      const BackupLink(share: true),
    );
    expect(ShellLink.parse('/settings/backup'), const BackupLink());
  });

  group('the copier in the service', () {
    Map<String, Object?> done(Map<String, Object?> target) => {
      'event': 'backup.done',
      'file': '/data/backups/omniflow-2026-12-02.json',
      'name': 'omniflow-2026-12-02.json',
      'keep': 5,
      'target': target,
    };

    test('copies into the phone folder and reports it', () async {
      final engine = FakeEngine();
      final folder = FakeBackupFolder();
      final posted = <String>[];
      final copier = BackupCopier(
        engine,
        folder: folder,
        post: ({
          required channel,
          required id,
          required title,
          body,
          link,
        }) async => posted.add(title),
      );
      await copier.handle(
        done({
          'kind': 'device_folder',
          'uri': 'content://tree/a',
          'label': 'A',
        }),
      );
      expect(folder.copies.single, {
        'uri': 'content://tree/a',
        'path': '/data/backups/omniflow-2026-12-02.json',
        'name': 'omniflow-2026-12-02.json',
        'keep': 5,
      });
      expect(engine.callsOf('backup.auto.copied').single.$2, {
        'ok': true,
        'file': 'omniflow-2026-12-02.json',
      });
      expect(posted, isEmpty);
    });

    test('a lost folder is reported and told', () async {
      final engine = FakeEngine();
      final folder = FakeBackupFolder(problem: folderLostText('A'));
      final posted = <String?>[];
      final copier = BackupCopier(
        engine,
        folder: folder,
        post: ({
          required channel,
          required id,
          required title,
          body,
          link,
        }) async => posted.add(link),
      );
      await copier.handle(
        done({
          'kind': 'device_folder',
          'uri': 'content://tree/a',
          'label': 'A',
        }),
      );
      final report = engine.callsOf('backup.auto.copied').single.$2;
      expect(report['ok'], isFalse);
      expect(report['error'], contains('Pick the folder again'));
      expect(posted, ['omniflow://open/settings/backup']);
    });

    test('share offers the file in a notification', () async {
      final engine = FakeEngine();
      final posted = <(String, String?)>[];
      final copier = BackupCopier(
        engine,
        folder: FakeBackupFolder(),
        post: ({
          required channel,
          required id,
          required title,
          body,
          link,
        }) async => posted.add((channel, link)),
      );
      await copier.handle(done({'kind': 'share'}));
      expect(posted, [('backups', 'omniflow://open/settings/backup/share')]);
      expect(engine.callsOf('backup.auto.copied').single.$2['ok'], isTrue);
    });

    test('the engine folder and a computer folder need nothing', () async {
      final engine = FakeEngine();
      final folder = FakeBackupFolder();
      final copier = BackupCopier(engine, folder: folder);
      await copier.handle(done({'kind': 'engine'}));
      await copier.handle(done({'kind': 'folder', 'path': '/x'}));
      expect(folder.copies, isEmpty);
      expect(engine.callsOf('backup.auto.copied'), isEmpty);
    });
  });
}
