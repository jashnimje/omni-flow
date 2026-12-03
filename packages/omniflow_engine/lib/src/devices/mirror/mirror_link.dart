import 'dart:io';

import '../../manifest/driver_manifest.dart';
import '../adb/adb_channel.dart';
import '../adb/adb_connection.dart';
import '../adb/adb_sync.dart';
import '../channels.dart' show CommandFailedException;
import '../device.dart';

/// What a mirror session needs from the TV's ADB connection: a shell line,
/// the sync service and long-lived streams.
abstract interface class MirrorLink {
  /// Runs [command] (built only from fixed text and validated numbers) and
  /// returns what it printed.
  Future<String> shell(String command, {Duration? timeout});

  Future<AdbSyncEntry?> stat(String path);

  Future<void> push(File file, String path);

  /// Opens [service] (`exec:...`, `localabstract:...`) as a two-way stream
  /// that stays open until either side closes it. Throws
  /// [AdbStreamRefusedException] when the TV refuses it.
  Future<AdbStream> open(String service);
}

/// [MirrorLink] over the engine's [AdbChannel], on the connection it holds
/// for the device, so pairing, TLS pinning and reconnecting stay the
/// channel's.
class AdbMirrorLink implements MirrorLink {
  AdbMirrorLink(
    this._adb,
    this._device,
    this._manifest, {
    this.offerKey = false,
  });

  final AdbChannel _adb;
  final Device _device;
  final DriverManifest _manifest;
  final bool offerKey;

  @override
  Future<String> shell(String command, {Duration? timeout}) => _adb.run(
    _device,
    _manifest,
    command,
    timeout: timeout,
    offerKey: offerKey,
  );

  @override
  Future<AdbSyncEntry?> stat(String path) => _adb.sync(
    _device,
    _manifest,
    (sync) => sync.stat(path),
    offerKey: offerKey,
  );

  @override
  Future<void> push(File file, String path) => _adb.sync(
    _device,
    _manifest,
    (sync) => sync.push(file, path),
    offerKey: offerKey,
    timeout: const Duration(seconds: 60),
  );

  @override
  Future<AdbStream> open(String service) async {
    // The channel keeps one connection per device and opens it on the
    // first command, which also runs its pairing and identity checks.
    var held = _adb.connectionOf(_device.id);
    if (held is! AdbConnection) {
      await shell('true');
      held = _adb.connectionOf(_device.id);
    }
    if (held is! AdbConnection) {
      throw CommandFailedException('${_device.id} has no ADB connection open');
    }
    try {
      return await held.openStream(service);
    } on AdbConnectionClosedException {
      throw CommandFailedException('${_device.id} closed the ADB connection');
    } on AdbShellTimeoutException {
      throw CommandFailedException(
        'no reply from ${_device.id} to the ADB stream request',
      );
    }
  }
}
