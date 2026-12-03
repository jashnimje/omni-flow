import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../service/wifi_scan.dart';

/// Where the network tools run, for what each can do there.
enum NetSystem {
  /// A phone: no MAC addresses, the app lists Wi-Fi networks.
  android,

  /// iOS: no MAC addresses and no Wi-Fi list at all.
  ios,

  /// A computer: everything, the engine reads it itself.
  computer,
}

final netSystemProvider = Provider<NetSystem>(
  (ref) => Platform.isAndroid
      ? NetSystem.android
      : Platform.isIOS
      ? NetSystem.ios
      : NetSystem.computer,
);

/// The phone's own Wi-Fi scan. Tests stand in.
final wifiScannerProvider = Provider<WifiScanner>(
  (ref) => platformWifiScanner(),
);

/// The icons of the network tools.
abstract final class NetIcons {
  static const IconData scanner = Symbols.lan_rounded;
  static const IconData ping = Symbols.network_ping_rounded;
  static const IconData wake = Symbols.power_settings_new_rounded;
  static const IconData speed = Symbols.speed_rounded;
  static const IconData channels = Symbols.wifi_find_rounded;
  static const IconData router = Symbols.router_rounded;
  static const IconData port = Symbols.settings_ethernet_rounded;
  static const IconData other = Symbols.devices_other_rounded;
}
