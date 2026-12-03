import 'dart:io';

import 'package:flutter/services.dart';

/// What a phone's Wi-Fi scan found, or why it found nothing.
enum WifiScanState {
  /// The networks in reach.
  ok,

  /// Android throttled the scan: these are the last results it had.
  throttled,

  /// Location access is not allowed, and Android lists no network without.
  denied,

  /// Location is switched off, and Android lists no network without.
  locationOff,

  /// Wi-Fi is off.
  wifiOff,

  /// The engine scans itself (a computer), or the system allows no scan.
  notHere,
}

typedef WifiScan = ({WifiScanState state, List<Map<String, Object?>> networks});

/// Lists the Wi-Fi networks around the phone. Only Android's app can: on a
/// computer the engine runs the system's own scan, and iOS allows neither.
abstract interface class WifiScanner {
  /// Whether this app lists the networks and passes them to the engine.
  bool get scansInApp;

  Future<WifiScan> scan();
}

/// Android's scan results, on omniflow/wifi_scan (`WifiScanBridge`).
class ChannelWifiScanner implements WifiScanner {
  const ChannelWifiScanner();

  static const _channel = MethodChannel('omniflow/wifi_scan');

  @override
  bool get scansInApp => true;

  @override
  Future<WifiScan> scan() async {
    final Map<Object?, Object?>? r;
    try {
      r = await _channel.invokeMapMethod<Object?, Object?>('scan');
    } on PlatformException {
      return (
        state: WifiScanState.notHere,
        networks: const <Map<String, Object?>>[],
      );
    } on MissingPluginException {
      return (
        state: WifiScanState.notHere,
        networks: const <Map<String, Object?>>[],
      );
    }
    final state = switch (r?['state']) {
      'ok' => WifiScanState.ok,
      'throttled' => WifiScanState.throttled,
      'denied' => WifiScanState.denied,
      'location_off' => WifiScanState.locationOff,
      'wifi_off' => WifiScanState.wifiOff,
      _ => WifiScanState.notHere,
    };
    return (
      state: state,
      networks: [
        for (final n in (r?['networks'] as List?) ?? const [])
          if (n is Map) Map<String, Object?>.from(n),
      ],
    );
  }
}

/// No scan in the app: a computer's engine scans itself.
class EngineWifiScanner implements WifiScanner {
  const EngineWifiScanner();

  @override
  bool get scansInApp => false;

  @override
  Future<WifiScan> scan() async =>
      (state: WifiScanState.notHere, networks: const <Map<String, Object?>>[]);
}

/// The scanner for this platform.
WifiScanner platformWifiScanner() =>
    Platform.isAndroid ? const ChannelWifiScanner() : const EngineWifiScanner();
