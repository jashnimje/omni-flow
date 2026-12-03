import 'dart:convert';
import 'dart:io';

import 'oui_table.g.dart';

final _macDigits = RegExp(r'^[0-9a-fA-F]{1,2}$');

/// [mac] as six upper-case pairs split by colons, `AA:BB:CC:DD:EE:FF`, or
/// null when it is not a MAC. Takes `:` or `-` between the bytes, single
/// digits (`0:1a:...`, as macOS prints them) and the 12 digits run together.
String? normalizeMac(String? mac) {
  if (mac == null) return null;
  final text = mac.trim();
  List<String> parts;
  if (RegExp(r'^[0-9a-fA-F]{12}$').hasMatch(text)) {
    parts = [for (var i = 0; i < 12; i += 2) text.substring(i, i + 2)];
  } else {
    parts = text.split(RegExp('[:-]'));
  }
  if (parts.length != 6 || !parts.every(_macDigits.hasMatch)) return null;
  final out = [for (final p in parts) p.padLeft(2, '0').toUpperCase()];
  final joined = out.join(':');
  // Nothing real answers as all zeros or as the broadcast address.
  if (joined == '00:00:00:00:00:00' || joined == 'FF:FF:FF:FF:FF:FF') {
    return null;
  }
  return joined;
}

/// Whether [mac] is one a device made up for itself rather than the one its
/// maker gave it: the locally administered bit. Phones use one per Wi-Fi
/// network to keep from being followed, so it names no maker.
bool isPrivateMac(String mac) {
  final first = int.tryParse(mac.substring(0, 2), radix: 16) ?? 0;
  return first & 0x02 != 0;
}

/// Whether [mac] is a multicast group rather than one device.
bool isMulticastMac(String mac) {
  final first = int.tryParse(mac.substring(0, 2), radix: 16) ?? 0;
  return first & 0x01 != 0;
}

/// Each MAC prefix and its maker, from the IEEE list
/// (`tool/refresh_oui.dart` refreshes it).
class OuiTable {
  OuiTable._(this._byPrefix);

  /// [table] is `PREFIX<TAB>Maker` lines, the prefix six hex digits.
  factory OuiTable.parse(String table) {
    final map = <int, String>{};
    for (final line in const LineSplitter().convert(table)) {
      final tab = line.indexOf('\t');
      if (tab != 6) continue;
      final prefix = int.tryParse(line.substring(0, 6), radix: 16);
      if (prefix != null) map[prefix] = line.substring(7);
    }
    return OuiTable._(map);
  }

  /// The list the engine ships, read the first time it is asked.
  static OuiTable get builtIn => _builtIn ??= OuiTable.parse(
    utf8.decode(gzip.decode(base64.decode(ouiTablePacked))),
  );
  static OuiTable? _builtIn;

  final Map<int, String> _byPrefix;

  int get length => _byPrefix.length;

  /// Who made the device with [mac], or null when the prefix is not listed
  /// or the address is a private one.
  String? makerOf(String? mac) {
    final m = normalizeMac(mac);
    if (m == null || isPrivateMac(m)) return null;
    final prefix = int.parse(m.substring(0, 8).replaceAll(':', ''), radix: 16);
    return _byPrefix[prefix];
  }
}
