import 'dart:async';

import '../api/api_error.dart';
import '../devices/board.dart' show isBoardDriver, manifestFor;
import '../devices/channels.dart';
import '../devices/device.dart';
import '../devices/device_service.dart';
import '../manifest/driver_registry.dart';
import '../template/template_renderer.dart';
import 'ac_protocols.dart';
import 'board_ir.dart';
import 'ir_library.dart';
import 'ir_protocols.dart';
import 'ir_remote.dart';
import 'ir_signal.dart';

/// The phone thing's state keys for its IR blaster, set by `phone.ir`.
const irEmitterState = 'ir_emitter';
const irFrequenciesState = 'ir_frequencies';

/// The driver of a phone thing.
const _phoneDriver = 'phone';

/// How long between the digits of a channel number, so the TV reads two
/// presses and not one held key.
const irDigitGap = Duration(milliseconds: 250);

/// Who sends a code, once resolved.
class IrSender {
  const IrSender._(this.device, {required this.isPhone});

  final Device device;
  final bool isPhone;

  String get id => device.id;
}

/// What was sent, for a command's result.
class IrSent {
  const IrSent(this.sender, this.via, this.signal);

  final String sender;

  /// `phone` or `board`.
  final String via;
  final IrSignal? signal;

  Map<String, Object?> toJson() => {
    'sender': sender,
    'via': via,
    if (signal case final s?) 'frequency': s.frequency,
    if (signal case final s?) 'times': s.pattern.length,
  };
}

/// Sends infrared through a phone's IR blaster or an OmniFlow board. A
/// phone is asked with the phone action path ([irTransmitAction], answered
/// by `phone.actionDone`), a board through its own capabilities.
class IrRuntime {
  IrRuntime({this.digitGap = irDigitGap});

  final Duration digitGap;

  DeviceService? _devices;
  DriverRegistry? _registry;
  Future<Device> Function([String? id])? _phone;
  Future<ChannelReply> Function(ChannelRequest request, String action)? _act;

  /// The RC5 and RC6 toggle bit, by sender and codeset: each press flips
  /// it, so the receiver sees a new press and not a held key.
  final _toggles = <String, bool>{};

  /// State writes scheduled behind an AC send, by thing.
  final _writes = <String, Future<void>>{};

  /// Connects the runtime once the engine is open. [phone] is
  /// `ThingsRuntime.phone` (the default phone for null), [act] is
  /// `PhoneActions.act`.
  void attach({
    required DeviceService devices,
    required DriverRegistry registry,
    required Future<Device> Function([String? id]) phone,
    required Future<ChannelReply> Function(ChannelRequest, String) act,
  }) {
    _devices = devices;
    _registry = registry;
    _phone = phone;
    _act = act;
  }

  DeviceService get _service =>
      _devices ?? (throw ApiError('not_ready', 'the engine is still opening'));

  DriverRegistry get _drivers =>
      _registry ?? (throw ApiError('not_ready', 'the engine is still opening'));

  /// The codeset [id] names: one from the library, or the buttons a board
  /// learned (`learned.<board>`).
  Future<IrCodeset> codeset(String id) async {
    if (id.startsWith(irLearnedPrefix)) {
      final boardId = id.substring(irLearnedPrefix.length);
      final board = await _service.device(boardId);
      if (board == null || !isBoardDriver(_drivers[board.driverId])) {
        throw ApiError('not_found', 'no OmniFlow board $boardId');
      }
      final buttons = board.settings['buttons'];
      final keys = <String, IrCode>{
        if (buttons is Map)
          for (final MapEntry(:key, :value) in buttons.entries)
            if (value is Map)
              '$key': ?irCodeFromBoard(Map<String, Object?>.from(value)),
      };
      return IrCodeset(
        id: id,
        kind: IrKind.tv,
        brand: board.name.isEmpty ? board.id : board.name,
        name: 'Learned on ${board.name.isEmpty ? board.id : board.name}',
        keys: keys,
        source: 'learned from the remote',
        checked: true,
      );
    }
    return irCodeset(id) ??
        (throw ApiError('not_found', 'no codeset $id. ir.codesets lists them'));
  }

  /// Resolves [sender]: `phone` (this engine's phone), a phone thing or an
  /// OmniFlow board.
  Future<IrSender> sender(String sender) async {
    if (sender == irPhoneSender) {
      final phone = _phone;
      if (phone == null) {
        throw ApiError('not_ready', 'the engine is still opening');
      }
      return IrSender._(await phone(), isPhone: true);
    }
    final device = await _service.device(sender);
    if (device == null) throw ApiError('not_found', 'no thing $sender');
    if (device.driverId == _phoneDriver) {
      return IrSender._(device, isPhone: true);
    }
    if (isBoardDriver(_drivers[device.driverId])) {
      return IrSender._(device, isPhone: false);
    }
    throw ApiError(
      'invalid',
      '$sender cannot send infrared. The sender is phone, a phone or an '
          'OmniFlow board',
    );
  }

  /// Sends [key] of [codeset] from [sender]. The toggle bit is kept per
  /// sender and codeset.
  Future<IrSent> sendKey(
    String sender,
    IrCodeset codeset,
    String key, {
    int repeats = 0,
  }) async {
    final code = codeset.keys[key];
    if (code == null) {
      throw ApiError(
        'not_found',
        '${codeset.name} has no $key key. It has '
            '${codeset.keys.keys.join(', ')}',
      );
    }
    return sendCode(
      sender,
      code,
      repeats: repeats,
      scope: '$sender|${codeset.id}',
    );
  }

  /// Sends [digits] one press at a time, [digitGap] apart.
  Future<IrSent> sendDigits(
    String sender,
    IrCodeset codeset,
    String digits,
  ) async {
    if (!RegExp(r'^[0-9]{1,4}$').hasMatch(digits)) {
      throw ApiError('invalid', 'a channel number is 1 to 4 digits');
    }
    IrSent? last;
    for (var i = 0; i < digits.length; i++) {
      if (i > 0) await Future<void>.delayed(digitGap);
      last = await sendKey(sender, codeset, 'digit_${digits[i]}');
    }
    return last!;
  }

  /// Sends one code from [sender].
  Future<IrSent> sendCode(
    String sender,
    IrCode code, {
    int repeats = 0,
    String? scope,
  }) async {
    if (repeats < 0 || repeats > 20) {
      throw ApiError('invalid', 'repeats is 0 to 20');
    }
    final from = await this.sender(sender);
    var toggle = false;
    if (code.toggles) {
      final key = scope ?? '$sender|${code.protocol.wireName}';
      toggle = _toggles[key] = !(_toggles[key] ?? true);
    }
    if (from.isPhone) {
      final signal = code.encode(repeats: repeats, toggle: toggle);
      checkLimits(signal);
      await _viaPhone(from.device, signal);
      return IrSent(from.id, 'phone', signal);
    }
    await _viaBoard(from.device, code, toggle: toggle, repeats: repeats);
    return IrSent(from.id, 'board', null);
  }

  /// Sends [signal] as it is from [sender].
  Future<IrSent> sendSignal(String sender, IrSignal signal) async {
    checkLimits(signal);
    final from = await this.sender(sender);
    if (from.isPhone) {
      await _viaPhone(from.device, signal);
      return IrSent(from.id, 'phone', signal);
    }
    await _sendToBoard(from.device, null, boardRawOf(signal));
    return IrSent(from.id, 'board', signal);
  }

  /// Sets an air conditioner to [after], from [before] as the thing last
  /// knew it, and sends the frame from [sender].
  Future<IrSent> sendAc(
    String sender,
    AcProtocol ac,
    AcState after, {
    AcState? before,
  }) async {
    final signal = ac.encode(after, before: before);
    final from = await this.sender(sender);
    if (from.isPhone) {
      checkLimits(signal);
      await _viaPhone(from.device, signal);
      return IrSent(from.id, 'phone', signal);
    }
    await _sendToBoard(from.device, null, boardRawOf(signal));
    return IrSent(from.id, 'board', signal);
  }

  /// Writes [state] to the AC thing [id] after the command that sent it
  /// has saved its own state. A command to a thing runs in order with its
  /// other commands, so the write queues behind it.
  void writeAcState(String id, AcState state) {
    final write = _service
        .mergeState(id, state.toThing())
        .then<void>((_) {}, onError: (_) {});
    _writes[id] = write;
    write.whenComplete(() {
      if (identical(_writes[id], write)) _writes.remove(id);
    });
  }

  /// Waits for the AC state write for [id], if one is queued.
  Future<void> written(String id) => _writes[id] ?? Future<void>.value();

  Future<void> _viaPhone(Device phone, IrSignal signal) async {
    final name = phone.name.trim().isEmpty ? phone.id : phone.name;
    if (phone.state[irEmitterState] == false) {
      throw ApiError(
        'unavailable',
        '$name has no IR blaster. Pick an OmniFlow board with an IR LED as '
            'the sender',
      );
    }
    final ranges = phone.state[irFrequenciesState];
    if (ranges is List && ranges.isNotEmpty && !_inRange(ranges, signal)) {
      throw ApiError(
        'unavailable',
        '$name\'s IR blaster cannot send at ${signal.frequency ~/ 1000} kHz',
      );
    }
    final act = _act;
    final manifest = _drivers[_phoneDriver];
    if (act == null || manifest == null) {
      throw ApiError('not_ready', 'the engine is still opening');
    }
    await act(
      ChannelRequest(
        device: phone,
        manifest: manifest.withCapabilities(const [irTransmitCapability]),
        command: const {'phoneAction': irTransmitAction},
        context: TemplateContext(
          params: signal.toJson(),
          state: phone.state,
          device: phone.settings,
        ),
      ),
      irTransmitAction,
    );
  }

  static bool _inRange(List ranges, IrSignal signal) {
    for (final r in ranges) {
      if (r is List &&
          r.length == 2 &&
          r[0] is num &&
          r[1] is num &&
          signal.frequency >= (r[0] as num) &&
          signal.frequency <= (r[1] as num)) {
        return true;
      }
    }
    return false;
  }

  Future<void> _viaBoard(
    Device board,
    IrCode code, {
    required bool toggle,
    required int repeats,
  }) async {
    // A held key needs the frames in one burst, which only raw gives.
    final send = repeats > 0
        ? (
            capability: null,
            payload: boardRawOf(code.encode(repeats: repeats, toggle: toggle)),
          )
        : boardSendOf(code, toggle: toggle);
    await _sendToBoard(board, send.capability, send.payload);
  }

  Future<void> _sendToBoard(
    Device board,
    String? capability,
    Map<String, Object?> payload,
  ) async {
    final name = board.name.trim().isEmpty ? board.id : board.name;
    final manifest = manifestFor(_drivers, board);
    if (manifest?.capability(boardNecCapability) == null) {
      throw ApiError(
        'unavailable',
        '$name has no IR LED set up. Add one in its parts, then try again',
      );
    }
    if (capability != null) {
      await _service.invoke(board.id, capability, payload);
    } else {
      await _service.sendCommand(board.id, payload);
    }
  }
}

/// The channel for things on the `ir` transport: it reads the thing's
/// codeset and sender and sends the key, digits or AC state the command
/// names through [IrRuntime].
class IrChannel implements DriverChannel {
  IrChannel(this._ir);

  final IrRuntime _ir;

  @override
  Future<ChannelReply> send(ChannelRequest request) async {
    final device = request.device;
    final codesetId = device.settings[irCodesetSetting];
    final sender = device.settings[irSenderSetting];
    if (codesetId is! String || codesetId.isEmpty) {
      throw ApiError('invalid', '${device.id} has no codeset set');
    }
    if (sender is! String || sender.isEmpty) {
      throw ApiError('invalid', '${device.id} has no sender set');
    }
    final command = request.command;
    if (command is! Map) {
      throw ApiError('invalid', 'an IR command names irKey, irDigits or irAc');
    }
    final codeset = await _ir.codeset(codesetId);
    final params = request.context.params;
    final IrSent sent;
    if (command[irKeyCommand] case final String key) {
      sent = await _ir.sendKey(sender, codeset, key);
    } else if (command.containsKey(irDigitsCommand)) {
      sent = await _ir.sendDigits(sender, codeset, '${params['value'] ?? ''}');
    } else if (command[irAcCommand] case final String field) {
      final ac = codeset.ac;
      if (ac == null) {
        throw ApiError('invalid', '${codeset.name} is not an air conditioner');
      }
      final known = device.state.containsKey(acStateKeys.power);
      final before = AcState.fromThing(device.state);
      final changes = field == 'state'
          ? {
              for (final k in const [
                'power',
                'mode',
                'temperature',
                'fan',
                'swing',
              ])
                if (params[k] != null) k: params[k],
            }
          : {field: params['value']};
      var after = ac.fit(before.withChanges(changes));
      // Setting anything but power on an AC that is off turns it on, as
      // pressing a key on its remote does.
      if (!changes.containsKey('power') && !after.power) {
        after = ac.fit(after.withChanges(const {'power': true}));
      }
      sent = await _ir.sendAc(sender, ac, after, before: known ? before : null);
      _ir.writeAcState(device.id, after);
    } else {
      throw ApiError('invalid', 'an IR command names irKey, irDigits or irAc');
    }
    return ChannelReply({'sent': true, ...sent.toJson()});
  }
}
