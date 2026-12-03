import 'dart:io';

import 'package:omniflow_engine/src/devices/device.dart';
import 'package:omniflow_engine/src/manifest/driver_manifest.dart';
import 'package:omniflow_engine/src/media/media_backend.dart';
import 'package:omniflow_engine/src/storage/secret_store.dart';

/// A built-in driver read straight from `drivers/`, so a test does not
/// wait for the embedded copy to be regenerated.
DriverManifest builtInDriver(String id) => DriverManifest.parseJson(
  File('../../drivers/$id.omni_driver.json').readAsStringSync(),
);

Device mediaDevice(
  String id,
  String driver, {
  String host = '127.0.0.1',
  int? port,
  String? stableId,
  String name = '',
  Map<String, Object?> settings = const {},
}) => Device(
  id: id,
  name: name,
  driverId: driver,
  host: host,
  port: port,
  stableId: stableId,
  settings: settings,
);

MediaTarget mediaTarget(
  String driver, {
  String id = 'thing',
  String host = '127.0.0.1',
  int? port,
  String? stableId,
  String name = 'Living room',
  Map<String, Object?> settings = const {},
  SecretStore? secrets,
}) => MediaTarget(
  mediaDevice(
    id,
    driver,
    host: host,
    port: port,
    stableId: stableId,
    name: name,
    settings: settings,
  ),
  builtInDriver(driver),
  secrets ?? InMemorySecretStore(),
);
