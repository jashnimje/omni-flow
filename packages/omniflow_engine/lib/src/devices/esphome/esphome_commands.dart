import 'dart:convert';

import '../../api/api_error.dart';
import '../../api/command_args.dart';
import '../device_service.dart';
import 'esphome_api.dart';
import 'esphome_channel.dart';
import 'esphome_manifest.dart';

/// `esphome.info`, and keeping each device's entity list in its settings so
/// its capabilities are there before the next connection.
class EsphomeCommands {
  EsphomeCommands(this._devices);

  final DeviceService _devices;

  Map<String, CommandHandler> get commands => {'esphome.info': info};

  /// `{id}` -> `{name, mac?, model?, esphomeVersion?, project?,
  /// encrypted, entities: [{kind, objectId, key, name, capability, ...}]}`.
  /// Connects when needed.
  Future<Map<String, Object?>> info(Map<String, Object?> args) async {
    final id = stringArg(args, 'id');
    final device = await _devices.device(id);
    if (device == null) throw ApiError('not_found', 'no device $id');
    if (device.driverId != esphomeDriverId) {
      throw ApiError('invalid', '${device.name} is not an ESPHome device');
    }
    final reply =
        (await _devices.sendCommand(id, const {'esphome': 'info'})).json ??
        const {};
    final entities = [
      for (final row in reply[esphomeEntitiesSetting] as List? ?? const [])
        ?EsphomeEntity.fromJson(row),
    ];
    return {
      for (final e in reply.entries)
        if (e.key != esphomeEntitiesSetting) e.key: e.value,
      'entities': [
        for (final e in entities)
          {...e.toJson(), 'capability': esphomeCapabilityId(e)},
      ],
    };
  }

  /// Stores what a fresh connection listed: the entities, which become the
  /// device's capabilities, and the MAC as its stable id when it has none.
  /// Unchanged entities write nothing.
  Future<void> saveListing(EsphomeListing listing) async {
    final device = await _devices.device(listing.deviceId);
    if (device == null) return;
    final rows = [for (final e in listing.entities) e.toJson()];
    final mac = _mac(listing.mac ?? listing.info['mac']);
    final same =
        jsonEncode(device.settings[esphomeEntitiesSetting]) == jsonEncode(rows);
    if (same && (device.stableId != null || mac == null)) return;
    await _devices.updateDevice(
      listing.deviceId,
      (d) => d.copyWith(
        settings: {...d.settings, esphomeEntitiesSetting: rows},
        stableId: d.stableId ?? mac,
      ),
    );
  }

  /// The MAC as the mDNS TXT `mac` gives it: lower case hex, no colons.
  static String? _mac(Object? mac) {
    if (mac is! String) return null;
    final hex = mac.toLowerCase().replaceAll(RegExp('[^0-9a-f]'), '');
    return hex.length == 12 ? hex : null;
  }
}
