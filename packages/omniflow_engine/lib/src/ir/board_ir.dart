import '../api/api_error.dart';
import '../devices/board.dart' show boardCodeOf, boardRawMaxLength;
import 'ir_protocols.dart';
import 'ir_signal.dart';

/// The code a board learned (`board.learn`, the board's `buttons`
/// setting: `{kind: ir, protocol: NEC|SONY|RC5|raw, ...}`) as an [IrCode]
/// the phone can send. Null when [learned] is not an IR code a board
/// keeps.
IrCode? irCodeFromBoard(Map<String, Object?> learned) {
  final code = boardCodeOf({...learned, 'kind': 'ir'});
  if (code == null || learned['kind'] == 'rf') return null;
  final address = code['address'];
  final command = code['command'];
  switch (code['protocol']) {
    case 'NEC':
      return IrCode.nec(address as int, command as int);
    case 'SONY':
      final bits = code['bits'] as int;
      final value = code['code'] as int;
      return switch (bits) {
        15 => IrCode.sirc(15, value >> 7, value & 0x7F),
        20 => IrCode.sirc(
          20,
          (value >> 7) & 0x1F,
          value & 0x7F,
          extended: value >> 12,
        ),
        _ => IrCode.sirc(12, value >> 7, value & 0x7F),
      };
    case 'RC5':
      return IrCode.rc5(address as int, command as int);
    case 'raw':
      final times = [
        for (final t in (code['raw'] as String).split(',')) int.parse(t.trim()),
      ];
      return IrCode.raw(IrSignal((code['khz'] as int) * 1000, times));
  }
  return null;
}

/// The board's own capability for an NEC code, and the params it takes.
const boardNecCapability = 'ir_nec';

/// How a board sends [code]: by its `ir_nec` capability for NEC, as its
/// firmware's own SONY or RC5 frame, and as raw marks and spaces for the
/// rest. [toggle] is the RC5 toggle bit. Throws `invalid` for a code
/// longer than a board takes.
({String? capability, Map<String, Object?> payload}) boardSendOf(
  IrCode code, {
  bool toggle = false,
  IrSignal? signal,
}) {
  switch (code.protocol) {
    case IrProtocol.nec:
      return (
        capability: boardNecCapability,
        payload: {'address': code.address, 'command': code.command},
      );
    case IrProtocol.sirc:
      return (
        capability: null,
        payload: {
          'cmd': 'ir.send',
          'protocol': 'SONY',
          'code': sircValue(
            code.bits,
            code.address,
            code.command,
            extended: code.extended,
          ),
          'bits': code.bits,
        },
      );
    case IrProtocol.rc5:
      return (
        capability: null,
        payload: {
          'cmd': 'ir.send',
          'protocol': 'RC5',
          'address': code.address,
          'command': code.command,
          'toggle': toggle ? 1 : 0,
        },
      );
    default:
      return (
        capability: null,
        payload: boardRawOf(signal ?? code.encode(toggle: toggle)),
      );
  }
}

/// The firmware's limits for a raw code (`ir.send` raw in
/// `omni_core.cpp`): up to 200 times of 1 to 65535 us, a carrier of 30 to
/// 60 kHz, and a line short enough to fit the board's 1 KB buffer.
const boardRawMaxTimes = 200;

/// [signal] as the board's raw `ir.send`. Throws `invalid` when it does
/// not fit.
Map<String, Object?> boardRawOf(IrSignal signal) {
  final khz = (signal.frequency / 1000).round();
  if (khz < 30 || khz > 60) {
    throw ApiError(
      'invalid',
      'a board sends carriers of 30 to 60 kHz, and this code is at $khz kHz',
    );
  }
  if (signal.pattern.length > boardRawMaxTimes ||
      signal.pattern.any((t) => t > 65535)) {
    throw ApiError(
      'invalid',
      'this code has ${signal.pattern.length} marks and spaces, and a board '
          'sends up to $boardRawMaxTimes of at most 65 ms each. Send it from '
          'the phone instead',
    );
  }
  final raw = signal.pattern.join(',');
  if (raw.length > boardRawMaxLength) {
    throw ApiError(
      'invalid',
      'this code is too long for a board to take in one command. Send it '
          'from the phone instead',
    );
  }
  return {'cmd': 'ir.send', 'protocol': 'raw', 'raw': raw, 'khz': khz};
}
