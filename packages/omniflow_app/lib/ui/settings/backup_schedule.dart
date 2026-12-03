import 'dart:async';
import 'dart:io' show Platform;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../api/screen_calls.dart';
import '../../service/backup_folder.dart';
import '../../state/clock.dart' show hour12Provider;
import '../../state/device_features.dart';
import '../../state/providers.dart';
import '../automations/form_parts.dart' show ChoiceRow;
import '../design/design.dart';
import '../devices/device_text.dart' show when;

/// The automatic backup as the engine has it (`backup.auto.get`), read
/// again whenever it writes one or its settings or copy status change.
final autoBackupProvider = FutureProvider<Json>((ref) async {
  final client = ref.watch(engineClientProvider);
  final sub = client.events
      .where(
        (e) => const {
          BackupCalls.changedEvent,
          BackupCalls.doneEvent,
          'backup.failed',
        }.contains(e['event']),
      )
      .listen((_) => ref.invalidateSelf());
  ref.onDispose(sub.cancel);
  final r = await client.call(BackupCalls.autoGet);
  if (r['ok'] != true) throw StateError(errorMessage(r));
  return r;
});

/// The phone folder picker. Tests stand in for it.
final backupFolderProvider = Provider<BackupFolder>(
  (ref) => const PlatformBackupFolder(),
);

/// The folder picker of a computer: the whole path picked, or null.
final desktopFolderPickerProvider = Provider<Future<String?> Function()>(
  (ref) =>
      () =>
          FilePicker.getDirectoryPath(dialogTitle: 'Where should backups go?'),
);

/// Where backups can go on this device, as `target.kind` names it: a phone
/// with the background service copies to a picked folder or offers each
/// one to share, a computer writes to a folder itself, and iOS keeps them
/// in the app.
final backupPlacesProvider = Provider<List<String>>((ref) {
  if (ref.watch(deviceFeaturesProvider).backgroundService) {
    return const ['engine', 'device_folder', 'share'];
  }
  return Platform.isIOS ? const ['engine'] : const ['engine', 'folder'];
});

/// The status line of the automatic backup: when the last one was written
/// and where it went, or the problem and the next step.
String autoBackupStatus(Json s, {bool hour12 = false, DateTime? now}) {
  if (s['on'] != true) return 'Off. Turn it on to keep a copy by itself';
  if (s['lastError'] != null) {
    return 'The last backup could not be written. OmniFlow tries again '
        'within the hour';
  }
  final copy = s['copy'];
  if (copy is Map && copy['error'] is String) return copy['error'] as String;
  final at = DateTime.tryParse('${s['lastAt']}');
  if (at == null) return 'No backup yet. The first one is written soon';
  final target = s['target'] is Map ? s['target'] as Map : const {};
  final time = when(at, now: now, hour12: hour12);
  return switch (target['kind']) {
    'device_folder' ||
    'folder' => 'Last backup $time to ${target['label'] ?? target['path']}',
    'share' => 'Last backup $time, offered to share',
    _ => 'Last backup $time, kept on this device',
  };
}

/// Whether [s] says something is wrong that the user can fix.
bool autoBackupHasProblem(Json s) =>
    s['on'] == true &&
    (s['lastError'] != null ||
        (s['copy'] is Map && (s['copy'] as Map)['error'] != null));

/// The automatic backup section of Backup and restore: on or off, daily
/// or weekly, how many are kept, where they go, and how the last one went.
class AutoBackupSection extends ConsumerStatefulWidget {
  const AutoBackupSection({super.key});

  @override
  ConsumerState<AutoBackupSection> createState() => _AutoBackupSectionState();
}

class _AutoBackupSectionState extends ConsumerState<AutoBackupSection> {
  String? _error;
  double? _keep;
  var _busy = false;

  Future<void> _set(Json args) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final r = await ref
        .read(engineClientProvider)
        .call(BackupCalls.autoSet, args);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (r['ok'] != true) _error = errorMessage(r);
    });
    ref.invalidate(autoBackupProvider);
  }

  Future<void> _pick(String kind, Json current) async {
    final target = current['target'] is Map
        ? Map<String, Object?>.from(current['target'] as Map)
        : const <String, Object?>{};
    final oldUri = target['uri'];
    switch (kind) {
      case 'device_folder':
        final picked = await ref.read(backupFolderProvider).pick();
        if (picked == null || !mounted) return;
        await _set({
          'target': {'kind': kind, 'uri': picked.uri, 'label': picked.label},
          'now': true,
        });
        if (oldUri is String && oldUri != picked.uri) {
          await ref.read(backupFolderProvider).release(oldUri);
        }
        return;
      case 'folder':
        final path = await ref.read(desktopFolderPickerProvider)();
        if (path == null || !mounted) return;
        await _set({
          'target': {'kind': kind, 'path': path},
          'now': true,
        });
      default:
        if (target['kind'] == kind) return;
        await _set({
          'target': {'kind': kind},
        });
    }
    if (oldUri is String) await ref.read(backupFolderProvider).release(oldUri);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(autoBackupProvider);
    final s = state.value;
    final hour12 = ref.watch(hour12Provider);
    final places = ref.watch(backupPlacesProvider);
    final palette = OmniPalette.of(context);
    if (s == null) {
      return state.hasError
          ? OmniBanner.error(
              'The automatic backup did not load.',
              key: const ValueKey('backup-auto-error'),
              actionLabel: 'Try again',
              onAction: () => ref.invalidate(autoBackupProvider),
            )
          : const OmniListSkeleton(rows: 3, label: 'Loading the schedule');
    }
    final on = s['on'] == true;
    final every = s['every'] == 'weekly' ? 'weekly' : 'daily';
    final keep = _keep ?? ((s['keep'] as num?)?.toDouble() ?? 14);
    final target = s['target'] is Map ? s['target'] as Map : const {};
    final kind = places.contains(target['kind']) ? target['kind'] : 'engine';
    final problem = autoBackupHasProblem(s);
    final desktop = !places.contains('device_folder');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const OmniSectionHeader('Automatic backup'),
        OmniListRow(
          key: const ValueKey('backup-status'),
          icon: problem ? OmniIcons.warning : OmniIcons.backup,
          iconForeground: problem ? palette.warn : null,
          title: problem ? 'Needs a look' : (on ? 'On' : 'Off'),
          subtitle: autoBackupStatus(s, hour12: hour12),
          subtitleLines: 3,
          dot: !on ? null : (problem ? StatusKind.warning : StatusKind.online),
          divider: false,
        ),
        OmniListRow(
          key: const ValueKey('backup-auto-on'),
          icon: OmniIcons.repeat,
          title: 'Back up by itself',
          subtitle: on ? 'A copy of the whole home, kept for you' : 'Off',
          trailing: Switch(
            value: on,
            onChanged: _busy ? null : (v) => _set({'on': v}),
          ),
          onTap: _busy ? null : () => _set({'on': !on}),
        ),
        if (on) ...[
          const SizedBox(height: OmniSpace.sm),
          OmniSegmented<String>(
            key: const ValueKey('backup-every'),
            segments: const [
              OmniSegment(
                'daily',
                'Every day',
                key: ValueKey('backup-every-daily'),
              ),
              OmniSegment(
                'weekly',
                'Every week',
                key: ValueKey('backup-every-weekly'),
              ),
            ],
            selected: every,
            onChanged: (v) {
              if (v != every) _set({'every': v});
            },
          ),
          const SizedBox(height: OmniSpace.md),
          OmniLabelledSlider(
            key: const ValueKey('backup-keep'),
            label: 'Backups kept',
            value: keep.clamp(1, 30),
            min: 1,
            max: 30,
            step: 1,
            format: (v) => '${v.round()}',
            onChanged: (v) => setState(() => _keep = v),
            onChangeEnd: (v) {
              setState(() => _keep = null);
              _set({'keep': v.round()});
            },
          ),
          const OmniSectionHeader('Where they go'),
          for (final place in places)
            ChoiceRow(
              key: ValueKey('backup-to-$place'),
              title: switch (place) {
                'device_folder' || 'folder' => 'A folder you pick',
                'share' => 'Share each one',
                _ => desktop ? 'OmniFlow\'s own folder' : 'On this phone',
              },
              subtitle: switch (place) {
                'device_folder' when kind == place =>
                  '${target['label']}. Tap to pick another',
                'device_folder' =>
                  'Pick it once, such as Download or a memory card',
                'folder' when kind == place =>
                  '${target['label'] ?? target['path']}. Tap to pick another',
                'folder' => 'A folder of yours on this computer',
                'share' => 'A notification offers each one, to send to any app',
                _ =>
                  desktop
                      ? 'Kept with OmniFlow\'s own files'
                      : 'Kept in OmniFlow\'s own storage. Removing the app '
                            'removes them',
              },
              selected: kind == place,
              onTap: _busy ? null : () => _pick(place, s),
            ),
        ],
        if (_error case final e?)
          OmniBanner.error(e, key: const ValueKey('backup-auto-set-error')),
      ],
    );
  }
}
