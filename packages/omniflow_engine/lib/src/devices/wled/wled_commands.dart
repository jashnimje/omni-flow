import '../../api/api_error.dart';
import '../../api/command_args.dart';
import '../device_service.dart';

/// The built-in WLED driver.
const wledDriverId = 'wled';

/// WLED marks the effect slots it keeps free with these names, and the app
/// should not offer them.
const _reservedEffects = {'RSVD', '-', ''};

/// `wled.info`: the names behind a WLED device's numbers, so the app can
/// show effects, palettes and presets by name.
///
/// Reads go through the device's own HTTP channel ([DeviceService.sendCommand]),
/// so they are serialised with its commands and show in the packet tap.
/// Shapes are the WLED JSON API's (kno.wled.ge/interfaces/json-api):
/// `GET /json` holds `state`, `info`, `effects` and `palettes`, the last two
/// lists of names whose index is the id, and `GET /presets.json` maps each
/// preset id to an object whose `n` is its name.
class WledCommands {
  WledCommands(this._devices);

  final DeviceService _devices;

  Map<String, CommandHandler> get commands => {'wled.info': info};

  /// `{id}` -> `{effects: [{id, name}], palettes: [{id, name}],
  /// presets: [{id, name}], segments: [{id, start, stop, on, bri, fx, pal,
  /// col, sx, ix, name?}], version, leds, name, mac}`.
  Future<Map<String, Object?>> info(Map<String, Object?> args) async {
    final id = stringArg(args, 'id');
    final device = await _devices.device(id);
    if (device == null) throw ApiError('not_found', 'no device $id');
    if (device.driverId != wledDriverId) {
      throw ApiError('invalid', '${device.name} is not a WLED device');
    }
    final all =
        (await _devices.sendCommand(id, const {'path': '/json'})).json ??
        (throw ApiError('unavailable', '${device.name} sent no JSON'));
    // An older build without presets answers 404, and that is no presets.
    Map<String, Object?> presets;
    try {
      presets =
          (await _devices.sendCommand(id, const {
            'path': '/presets.json',
          })).json ??
          const {};
    } on Exception {
      presets = const {};
    }
    final state = _map(all['state']);
    final info = _map(all['info']);
    final leds = _map(info['leds']);
    final mac = info['mac'];
    if (mac is String && mac.isNotEmpty && device.stableId == null) {
      // A device added by address learns its MAC, so it can be found again
      // after its address changes.
      await _devices.updateDevice(
        id,
        (d) => d.copyWith(stableId: mac.toLowerCase()),
      );
    }
    return {
      'effects': _named(all['effects']),
      'palettes': _named(all['palettes']),
      'presets': [
        for (final e in presets.entries)
          if (int.tryParse(e.key) case final n? when n > 0)
            {
              'id': n,
              'name': switch (_map(e.value)['n']) {
                final String s when s.isNotEmpty => s,
                _ => 'Preset $n',
              },
            },
      ]..sort((a, b) => (a['id'] as int).compareTo(b['id'] as int)),
      'segments': [
        for (final s in state['seg'] as List? ?? const [])
          if (s is Map)
            {
              'id': s['id'],
              'start': s['start'],
              'stop': s['stop'],
              'on': s['on'],
              'bri': s['bri'],
              'fx': s['fx'],
              'pal': s['pal'],
              'sx': s['sx'],
              'ix': s['ix'],
              'col': s['col'],
              if (s['n'] case final String n when n.isNotEmpty) 'name': n,
            },
      ],
      'version': info['ver'],
      'leds': leds['count'],
      if (info['name'] case final String n) 'name': n,
      'mac': ?mac,
    };
  }

  static Map<String, Object?> _map(Object? value) =>
      value is Map ? Map<String, Object?>.from(value) : const {};

  static List<Map<String, Object?>> _named(Object? names) => [
    if (names is List)
      for (var i = 0; i < names.length; i++)
        if (names[i] is String && !_reservedEffects.contains(names[i]))
          {'id': i, 'name': names[i]},
  ];
}
