@Tags(['live'])
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:omniflow_engine/src/devices/mirror/mirror_commands.dart';
import 'package:omniflow_engine/src/devices/mirror/mirror_link.dart';
import 'package:omniflow_engine/src/devices/mirror/mirror_packets.dart';
import 'package:test/test.dart';

/// Mirrors a real Android screen through the engine. Run on purpose only,
/// against the emulator:
///
///     adb -s emulator-5554 forward tcp:15555 tcp:5555
///     OMNI_MIRROR_PORT=15555 \
///     OMNI_MIRROR_SERVER=../omniflow_app/assets/mirror/scrcpy-server-v5.0.1 \
///     dart test -t live test/devices/mirror/mirror_live_test.dart
///
/// The first run makes a key, kept in the keychain under the service
/// `omniflow-mirror-live`, and the emulator asks "Allow USB debugging?".
/// `OMNI_MIRROR_OUT` names the file the stream is saved to,
/// `OMNI_MIRROR_SECONDS` how long it runs (10 by default).
void main() {
  final env = Platform.environment;
  final port = int.tryParse(env['OMNI_MIRROR_PORT'] ?? '');
  final serverPath = env['OMNI_MIRROR_SERVER'];
  final seconds = int.tryParse(env['OMNI_MIRROR_SECONDS'] ?? '') ?? 10;

  test('mirrors the screen for a while', () async {
    if (port == null || serverPath == null) {
      markTestSkipped('set OMNI_MIRROR_PORT and OMNI_MIRROR_SERVER');
      return;
    }
    final home = await Directory.systemTemp.createTemp('omni_mirror_live');
    final adb = AdbChannel(
      KeychainSecretStore(service: 'omniflow-mirror-live'),
      keyName: 'omniflow-mirror-live@test',
      onPairingPrompt: (_) => print('Allow USB debugging on the emulator'),
    );
    final device = Device(
      id: 'emulator',
      name: 'Emulator',
      driverId: 'android_phone_adb',
      host: InternetAddress.loopbackIPv4.address,
      port: port,
    );
    final manifest = DriverRegistry.withBuiltIns()['android_phone_adb']!;
    final events = <Map<String, Object?>>[];
    final mirror = MirrorCommands(
      home: home,
      emit: events.add,
      link: (id, {required offerKey}) async =>
          AdbMirrorLink(adb, device, manifest, offerKey: true),
    );
    try {
      final clock = Stopwatch()..start();
      final started = await mirror.start({
        'id': 'emulator',
        'server': serverPath,
        'maxSize': 1280,
        'maxFps': 60,
      });
      final startMs = clock.elapsedMilliseconds;
      print(
        'started in $startMs ms: ${started['width']}x${started['height']}, '
        'pushed ${started['pushedServer']}',
      );
      final socket = await Socket.connect(
        InternetAddress(
          started['socket']! as String,
          type: InternetAddressType.unix,
        ),
        0,
      );
      socket.add(ascii.encode(started['token']! as String));
      final out = env['OMNI_MIRROR_OUT'];
      final sink = out == null ? null : File(out).openWrite();
      var bytes = 0;
      var packets = 0;
      final reader = MirrorPacketReader();
      final sub = socket.listen((data) {
        for (final p in reader.add(data)) {
          packets++;
          bytes += p.payload.length;
          sink?.add(p.payload);
        }
      });
      await Future<void>.delayed(Duration(seconds: seconds));
      final mid = await mirror.status({'session': started['session']});
      final stopped = await mirror.stop({'session': started['session']});
      await sub.cancel();
      socket.destroy();
      await sink?.close();
      print('status: ${jsonEncode(mid)}');
      print('stopped: ${jsonEncode(stopped)}');
      print('decoder received $packets packets, $bytes bytes of H.264');
      expect(stopped['frames'], greaterThan(0));
      expect(bytes, stopped['bytes']);
      final left = await adb.run(
        device,
        manifest,
        'pidof app_process; ls /data/local/tmp',
      );
      print('left on the device: ${left.trim()}');
      expect(left, isNot(contains('omniflow-scrcpy-server')));
    } finally {
      await mirror.close();
      await adb.close();
      await home.delete(recursive: true);
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
