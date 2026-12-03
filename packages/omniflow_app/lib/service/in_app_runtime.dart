import 'dart:io';

import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:path_provider/path_provider.dart';

import '../api/engine_client.dart';
import '../startup.dart';
import 'place_geofences.dart';

/// iOS and the desktop have no background service, so the engine runs in
/// the app's own isolate while the app is open and stops with it. Its home
/// is the app's own, apart from the CLI's `~/.omniflow`. On iOS the phone's
/// region monitoring watches the places with an area on the map; a desktop
/// has no location, so its places go by Wi-Fi.
Future<Started> openInAppEngine() async {
  final support = await getApplicationSupportDirectory();
  final started = await startEngine(
    home: Directory('${support.path}/omniflow'),
    secrets: SecureStorageSecretStore(),
    tap: PacketTap(),
  );
  if (Platform.isIOS) iosGeofences = PlaceGeofences(started.client)..start();
  return started;
}

/// The iOS app's geofences, kept for the app's life. Null elsewhere.
PlaceGeofences? iosGeofences;
