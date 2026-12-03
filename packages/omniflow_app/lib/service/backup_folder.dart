import 'dart:async';

import 'package:flutter/services.dart';

import '../api/engine_client.dart';
import '../api/screen_calls.dart';
import '../ui/shell/links.dart';
import 'notifier.dart';

/// A folder on the phone the user picked once: [uri] is Android's handle
/// for it, [label] what the user reads ("Download/OmniFlow").
typedef PickedFolder = ({String uri, String label});

/// The folder on the phone that automatic backups are copied to, through
/// the system folder picker. Android only: elsewhere every call answers
/// that there is none.
abstract interface class BackupFolder {
  /// Opens the system folder picker. Null when the user closed it.
  Future<PickedFolder?> pick();

  /// Copies the backup at [path] into the folder [uri] as [name], and
  /// deletes the OmniFlow backups there past the newest [keep]. Null when
  /// it worked, else the problem in plain words with the next step.
  Future<String?> copy({
    required String uri,
    required String label,
    required String path,
    required String name,
    required int keep,
  });

  /// Whether OmniFlow can still write in [uri].
  Future<bool> canWrite(String uri);

  /// Gives back the permission for [uri], once another place is picked.
  Future<void> release(String uri);
}

/// What the user reads when the folder permission is gone.
String folderLostText(String label) =>
    'OmniFlow can no longer write in $label. Pick the folder again in '
    'Backup and restore';

class PlatformBackupFolder implements BackupFolder {
  const PlatformBackupFolder();

  static const channel = MethodChannel('omniflow/backup_folder');

  @override
  Future<PickedFolder?> pick() async {
    try {
      final picked = await channel.invokeMapMethod<String, Object?>('pick');
      final uri = picked?['uri'];
      if (uri is! String) return null;
      final label = picked?['label'];
      return (
        uri: uri,
        label: label is String ? label : 'the folder you picked',
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  @override
  Future<String?> copy({
    required String uri,
    required String label,
    required String path,
    required String name,
    required int keep,
  }) async {
    try {
      await channel.invokeMethod<Object?>('copy', {
        'uri': uri,
        'path': path,
        'name': name,
        'keep': keep,
      });
      return null;
    } on MissingPluginException {
      return 'This device cannot copy to a picked folder';
    } on PlatformException catch (e) {
      if (e.code == 'lost') return folderLostText(label);
      return 'The backup could not be copied to $label. It is still on '
          'this phone, and OmniFlow tries again with the next one';
    }
  }

  @override
  Future<bool> canWrite(String uri) async {
    try {
      return await channel.invokeMethod<bool>('check', {'uri': uri}) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<void> release(String uri) async {
    try {
      await channel.invokeMethod<void>('release', {'uri': uri});
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    }
  }
}

/// The notification id of the "Backup ready to share" offer: one at a time.
const backupShareNotificationId = 0x0bac;

/// Runs in the service next to the phone's own engine, so a backup written
/// with the screen off still reaches the place the user picked: on each
/// `backup.done` it copies the file into the picked phone folder, or posts
/// a notification whose tap opens the share sheet for it, and reports how
/// that went with `backup.auto.copied`. The engine keeps the status.
class BackupCopier {
  BackupCopier(this._engine, {BackupFolder? folder, PostNotification? post})
    : _folder = folder ?? const PlatformBackupFolder(),
      _post = post ?? _platformPost;

  final EngineClient _engine;
  final BackupFolder _folder;
  final PostNotification _post;
  StreamSubscription<Map<String, Object?>>? _sub;
  Future<void> _last = Future.value();

  static Future<void> _platformPost({
    required String channel,
    required int id,
    required String title,
    String? body,
    String? link,
  }) => AutomationNotifier.platformPost(
    channel: channel,
    id: id,
    title: title,
    body: body,
    link: link,
  );

  void start() {
    _sub ??= _engine.events.listen((e) {
      if (e['event'] != BackupCalls.doneEvent) return;
      // One copy at a time, in the order the backups were written.
      _last = _last.then((_) => handle(e)).catchError((Object _) {});
    });
  }

  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
    await _last;
  }

  /// Copies or offers the backup a `backup.done` event names.
  Future<void> handle(Map<String, Object?> event) async {
    final target = event['target'];
    final path = event['file'];
    final name = event['name'];
    if (target is! Map || path is! String || name is! String) return;
    switch (target['kind']) {
      case 'device_folder':
        final uri = target['uri'];
        if (uri is! String) return;
        final label = target['label'] is String
            ? target['label'] as String
            : 'the folder you picked';
        final keep = event['keep'] is int ? event['keep'] as int : 14;
        final problem = await _folder.copy(
          uri: uri,
          label: label,
          path: path,
          name: name,
          keep: keep,
        );
        await _report(name, problem);
        if (problem != null) {
          await _post(
            channel: 'problems',
            id: backupShareNotificationId + 1,
            title: 'The backup was not copied',
            body: problem,
            link: _link(const BackupLink()),
          );
        }
      case 'share':
        await _post(
          channel: 'backups',
          id: backupShareNotificationId,
          title: 'Your backup is ready',
          body: 'Tap to choose where it goes',
          link: _link(const BackupLink(share: true)),
        );
        await _report(name, null);
    }
  }

  static String _link(ShellLink link) => 'omniflow://open${link.location}';

  Future<void> _report(String name, String? problem) async {
    try {
      await _engine.call(BackupCalls.autoCopied, {
        'ok': problem == null,
        'file': name,
        'error': ?problem,
      });
    } on Object {
      // The engine closed: the next backup reports again.
    }
  }
}
