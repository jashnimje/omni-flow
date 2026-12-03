import '../api/api_error.dart';
import '../api/things_runtime.dart' show defaultPhoneId, phoneDriverId;
import '../api/command_args.dart';
import '../devices/board.dart' show isBoardDriver, manifestFor;
import '../devices/device.dart';
import '../devices/device_service.dart';
import '../manifest/driver_registry.dart';
import 'ac_protocols.dart';
import 'board_ir.dart';
import 'ir_library.dart';
import 'ir_protocols.dart';
import 'ir_remote.dart';
import 'ir_runtime.dart';
import 'ir_signal.dart';

/// The host an `ir_remote` thing is stored with: it has no address of its
/// own, its sender has.
const irRemoteHost = 'ir';

/// The `ir.*` commands, and `phone.ir`, which the app sends once to say
/// whether the phone has an IR blaster.
class IrCommands {
  IrCommands(
    this._ir, {
    required this._devices,
    required this._registry,
    required Future<List<Device>> Function() allDevices,
    required this._phone,
    required CommandHandler addDevice,
  }) : _all = allDevices,
       _add = addDevice;

  final IrRuntime _ir;
  final DeviceService _devices;
  final DriverRegistry _registry;
  final Future<List<Device>> Function() _all;
  final Future<Device> Function([String? id]) _phone;

  /// `device.add`, so an IR remote is added as every thing is.
  final CommandHandler _add;

  Map<String, CommandHandler> get commands => {
    'ir.codesets': codesets,
    'ir.remote': remote,
    'ir.status': status,
    'ir.encode': encode,
    'ir.send': send,
    'ir.ac': ac,
    'ir.send.raw': sendRaw,
    'ir.add': add,
    'phone.ir': phoneIr,
  };

  /// `{kind?}` -> `{codesets, brands}`: the library, and each brand with
  /// the codesets to try in order. A brand with none is learned with a
  /// board (`learn: true`).
  Future<Map<String, Object?>> codesets(Map<String, Object?> args) async {
    final kindName = optStringArg(args, 'kind');
    final kind = kindName == null ? null : IrKind.fromWire(kindName);
    if (kindName != null && kind == null) {
      throw ApiError('invalid', 'kind is tv, stb or ac');
    }
    final shown = [
      for (final c in irLibrary)
        if (kind == null || c.kind == kind) c,
    ];
    final brands = <String, Map<String, Object?>>{};
    for (final c in shown) {
      final entry = brands.putIfAbsent(
        '${c.kind.wireName}|${c.brand}',
        () => {
          'kind': c.kind.wireName,
          'brand': c.brand,
          'codesets': <String>[],
        },
      );
      (entry['codesets'] as List<String>).add(c.id);
    }
    for (final MapEntry(key: k, value: names) in irBrandsToLearn.entries) {
      if (kind != null && k != kind) continue;
      for (final brand in names) {
        brands.putIfAbsent(
          '${k.wireName}|$brand',
          () => {
            'kind': k.wireName,
            'brand': brand,
            'codesets': const <String>[],
            'learn': true,
          },
        );
      }
    }
    final sorted = brands.values.toList()
      ..sort((a, b) {
        final byKind = IrKind.fromWire(a['kind'])!.index
            .compareTo(IrKind.fromWire(b['kind'])!.index);
        return byKind != 0
            ? byKind
            : '${a['brand']}'.toLowerCase().compareTo(
                '${b['brand']}'.toLowerCase(),
              );
      });
    return {
      'codesets': [for (final c in shown) c.toJson()],
      'brands': sorted,
    };
  }

  Future<Device> _remoteThing(String id) async {
    final device = await _devices.device(id);
    if (device == null) throw ApiError('not_found', 'no thing $id');
    if (device.driverId != irRemoteDriverId) {
      throw ApiError('invalid', '$id is not an IR remote');
    }
    return device;
  }

  /// `{id}` -> what an IR remote's page shows: its codeset, its keys with
  /// labels, whether it takes a channel number, and for an air
  /// conditioner what it takes and its last state.
  Future<Map<String, Object?>> remote(Map<String, Object?> args) async {
    final device = await _remoteThing(stringArg(args, 'id'));
    final codesetId = '${device.settings[irCodesetSetting] ?? ''}';
    final sender = '${device.settings[irSenderSetting] ?? ''}';
    final codeset = await _ir.codeset(codesetId);
    final ac = codeset.ac;
    String? problem;
    try {
      await _ir.sender(sender);
    } on ApiError catch (e) {
      problem = e.message;
    }
    return {
      'id': device.id,
      'name': device.name,
      'codeset': codeset.toJson(),
      'sender': sender,
      'senderProblem': ?problem,
      'keys': [
        for (final k in irKeys.keys)
          if (codeset.keys.containsKey(k)) {'key': k, 'label': irKeys[k]},
        // A learned remote's own button names come after the known keys.
        for (final k in codeset.keys.keys)
          if (!irKeys.containsKey(k))
            {'key': k, 'label': k.replaceAll('_', ' ')},
      ],
      'digits': codeset.hasDigits,
      if (ac != null)
        'ac': {
          ...ac.toJson(),
          'state': AcState.fromThing(device.state).toJson(),
          'known': device.state.containsKey(acStateKeys.power),
        },
    };
  }

  /// `{phone?}` -> whether the phone has an IR blaster (null until the app
  /// said), the carrier ranges it sends, and every sender this engine can
  /// use: phones with a blaster and boards with an IR LED. The app shows
  /// IR remotes only when `available` is true.
  Future<Map<String, Object?>> status(Map<String, Object?> args) async {
    final phone = await _phone(optStringArg(args, 'phone'));
    final has = phone.state[irEmitterState];
    final senders = <Map<String, Object?>>[];
    for (final d in await _all()) {
      if (d.driverId == phoneDriverId && d.state[irEmitterState] == true) {
        senders.add({
          'id': d.id == defaultPhoneId ? irPhoneSender : d.id,
          'name': d.name,
          'kind': 'phone',
        });
      } else if (isBoardDriver(_registry[d.driverId]) &&
          manifestFor(_registry, d)?.capability(boardNecCapability) != null &&
          _sendsIr(d)) {
        senders.add({'id': d.id, 'name': d.name, 'kind': 'board'});
      }
    }
    return {
      'phone': phone.id,
      'hasEmitter': has is bool ? has : null,
      'frequencies': phone.state[irFrequenciesState] ?? const [],
      'senders': senders,
      'available': senders.isNotEmpty,
    };
  }

  /// A board counts as an IR sender once it reported an IR LED among its
  /// parts. One that never reported its parts is left out, so the remote
  /// is not offered on a board that may have none.
  static bool _sendsIr(Device board) {
    final periph = board.settings['periph'];
    return periph is List && periph.contains('ir');
  }

  /// `{codeset, key}` or `{code}` -> `{frequency, pattern}`: the signal
  /// that would be sent, without sending it.
  Future<Map<String, Object?>> encode(Map<String, Object?> args) async {
    final code = await _codeOf(args);
    return {
      ...code.encode(repeats: optIntArg(args, 'repeats') ?? 0).toJson(),
      'code': code.toJson(),
    };
  }

  Future<IrCode> _codeOf(Map<String, Object?> args) async {
    final raw = args['code'];
    if (raw != null) {
      if (raw is! Map) throw ApiError('invalid', 'code is an object');
      final json = Map<String, Object?>.from(raw);
      // A code as a board learned it: {kind: ir, protocol: NEC, ...}.
      if (json['kind'] == 'ir' ||
          const {'NEC', 'SONY', 'RC5'}.contains(json['protocol']) ||
          (json['protocol'] == 'raw' && json['raw'] is String)) {
        return irCodeFromBoard(json) ??
            (throw ApiError('invalid', 'that is not a code a board learned'));
      }
      return IrCode.fromJson(json);
    }
    final codeset = await _ir.codeset(stringArg(args, 'codeset'));
    final key = stringArg(args, 'key');
    return codeset.keys[key] ??
        (throw ApiError('not_found', '${codeset.name} has no $key key'));
  }

  /// `{id, key, repeats?}`, `{id, digits}`, `{sender, codeset, key}` or
  /// `{sender, code}`: sends one key of an IR remote, a channel number,
  /// one key of a codeset (to test it before the remote is added; an air
  /// conditioner takes `power_on` and `power_off`), or one code (a learned
  /// board code or `{protocol, ...}`).
  Future<Map<String, Object?>> send(Map<String, Object?> args) async {
    final id = optStringArg(args, 'id');
    final repeats = optIntArg(args, 'repeats') ?? 0;
    if (id != null) {
      final device = await _remoteThing(id);
      final digits = optStringArg(args, 'digits');
      if (digits != null) {
        final r = await _devices.invoke(id, 'channel_number', {
          'value': digits,
        });
        return {'id': id, ...?r.reply.json};
      }
      final key = stringArg(args, 'key');
      final manifest = manifestFor(_registry, device);
      if (repeats == 0 && manifest?.capability(key) != null) {
        final r = await _devices.invoke(id, key, const {});
        return {'id': id, ...?r.reply.json};
      }
      // A held key, or a learned button with a name of its own.
      final codeset = await _ir.codeset(
        '${device.settings[irCodesetSetting] ?? ''}',
      );
      final sent = await _ir.sendKey(
        '${device.settings[irSenderSetting] ?? ''}',
        codeset,
        key,
        repeats: repeats,
      );
      return {'id': id, 'sent': true, ...sent.toJson()};
    }
    final sender = stringArg(args, 'sender');
    if (args['code'] != null) {
      final sent = await _ir.sendCode(
        sender,
        await _codeOf(args),
        repeats: repeats,
      );
      return {'sent': true, ...sent.toJson()};
    }
    final codeset = await _ir.codeset(stringArg(args, 'codeset'));
    final key = stringArg(args, 'key');
    if (codeset.ac case final ac?) {
      // An air conditioner is tested by turning it on (cool, 24 C) or off.
      if (key != 'power_on' && key != 'power_off') {
        throw ApiError(
          'invalid',
          'an air conditioner codeset is tested with power_on or power_off',
        );
      }
      final state = ac.fit(AcState(power: key == 'power_on'));
      final sent = await _ir.sendAc(sender, ac, state);
      return {'sent': true, ...sent.toJson()};
    }
    final sent = await _ir.sendKey(sender, codeset, key, repeats: repeats);
    return {'sent': true, ...sent.toJson()};
  }

  /// `{id, power?, mode?, temperature?, fan?, swing?}`: sets an air
  /// conditioner remote's state and sends it.
  Future<Map<String, Object?>> ac(Map<String, Object?> args) async {
    final id = stringArg(args, 'id');
    await _remoteThing(id);
    final params = {
      for (final k in const ['power', 'mode', 'temperature', 'fan', 'swing'])
        if (args[k] != null) k: args[k],
    };
    if (params.isEmpty) {
      throw ApiError(
        'invalid',
        'say what to set: power, mode, temperature, fan or swing',
      );
    }
    final r = await _devices.invoke(id, 'ac_state', params);
    await _ir.written(id);
    final now = await _devices.device(id);
    return {
      'id': id,
      ...?r.reply.json,
      'ac': AcState.fromThing(now?.state ?? const {}).toJson(),
    };
  }

  /// `{sender, frequency, pattern}`: sends on and off times as they are.
  Future<Map<String, Object?>> sendRaw(Map<String, Object?> args) async {
    final sender = stringArg(args, 'sender');
    final signal = checkedSignal(args['frequency'], args['pattern']);
    final sent = await _ir.sendSignal(sender, signal);
    return {'sent': true, ...sent.toJson()};
  }

  /// `{codeset, sender, name?, room?, id?}`: adds an IR remote thing for
  /// [codeset], sent by [sender].
  Future<Map<String, Object?>> add(Map<String, Object?> args) async {
    final codesetId = stringArg(args, 'codeset');
    final sender = stringArg(args, 'sender');
    final codeset = await _ir.codeset(codesetId);
    await _ir.sender(sender);
    final taken = {for (final d in await _all()) d.id};
    var id = optStringArg(args, 'id');
    if (id == null) {
      final base = codesetId
          .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
          .replaceAll(RegExp(r'^_+|_+$'), '');
      id = base;
      for (var n = 2; taken.contains(id); n++) {
        id = '${base}_$n';
      }
    }
    return _add({
      'id': id,
      'driver': irRemoteDriverId,
      'host': irRemoteHost,
      'name': optStringArg(args, 'name') ?? codeset.name,
      if (args.containsKey('room')) 'room': args['room'],
      'settings': {irCodesetSetting: codesetId, irSenderSetting: sender},
    });
  }

  /// `{hasEmitter, frequencies?, phone?}`: the phone says whether it has
  /// an IR blaster and the carrier ranges it sends (`[[min, max], ...]`
  /// in Hz). Kept on the phone thing.
  Future<Map<String, Object?>> phoneIr(Map<String, Object?> args) async {
    final has = args['hasEmitter'];
    if (has is! bool) {
      throw ApiError('invalid', 'hasEmitter must be true or false');
    }
    final raw = args['frequencies'] ?? const [];
    if (raw is! List) {
      throw ApiError('invalid', 'frequencies is a list of [min, max] in Hz');
    }
    final ranges = <List<int>>[];
    for (final r in raw) {
      if (r is! List ||
          r.length != 2 ||
          r[0] is! int ||
          r[1] is! int ||
          (r[0] as int) > (r[1] as int)) {
        throw ApiError('invalid', 'frequencies is a list of [min, max] in Hz');
      }
      ranges.add([r[0] as int, r[1] as int]);
    }
    final phone = await _phone(optStringArg(args, 'phone'));
    await _devices.mergeState(phone.id, {
      irEmitterState: has,
      irFrequenciesState: has ? ranges : const [],
    });
    return {'phone': phone.id, 'hasEmitter': has, 'frequencies': ranges};
  }
}
