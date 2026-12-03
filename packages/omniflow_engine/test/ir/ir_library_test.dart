import 'package:omniflow_engine/src/api/api_error.dart';
import 'package:omniflow_engine/src/ir/ac_protocols.dart';
import 'package:omniflow_engine/src/ir/board_ir.dart';
import 'package:omniflow_engine/src/ir/ir_library.dart';
import 'package:omniflow_engine/src/ir/ir_protocols.dart';
import 'package:omniflow_engine/src/ir/ir_signal.dart';
import 'package:test/test.dart';

import 'ir_decode.dart';

/// Reads [signal] back as a receiver of [code]'s protocol would, and
/// returns what it decoded as the same kind of code.
IrCode decode(IrCode code, IrSignal signal) {
  final p = signal.pattern;
  switch (code.protocol) {
    case IrProtocol.nec:
      expect(p.take(2), [9000, 4500]);
      expect(signal.frequency, 38000);
      final b = lsbBytes(
        pulseDistanceBits(p, from: 2, count: 32, threshold: 1100),
      );
      expect(b[3], (~b[2]) & 0xFF, reason: 'command inverse');
      final standard = b[1] == (~b[0]) & 0xFF;
      return IrCode.nec(standard ? b[0] : b[0] | (b[1] << 8), b[2]);
    case IrProtocol.samsung32:
      expect(p.take(2), [4480, 4480]);
      final b = lsbBytes(
        pulseDistanceBits(p, from: 2, count: 32, threshold: 1100),
      );
      expect(b[0], b[1]);
      expect(b[3], (~b[2]) & 0xFF);
      return IrCode.samsung32(b[0], b[2]);
    case IrProtocol.sirc:
      expect(p.take(2), [2400, 600]);
      expect(signal.frequency, 40000);
      final frame = 2 + code.bits * 2 - 1;
      // Three identical frames.
      expect(p, hasLength(3 * frame + 2));
      expect(p.sublist(frame + 1, 2 * frame + 1), p.sublist(0, frame));
      final v = sircValueOf(p, code.bits);
      return switch (code.bits) {
        15 => IrCode.sirc(15, v >> 7, v & 0x7F),
        20 => IrCode.sirc(20, (v >> 7) & 0x1F, v & 0x7F, extended: v >> 12),
        _ => IrCode.sirc(12, v >> 7, v & 0x7F),
      };
    case IrProtocol.rc5:
      final w = rc5WordOf(p);
      final command = (w & 0x3F) | ((w & 0x1000) == 0 ? 0x40 : 0);
      return IrCode.rc5((w >> 6) & 0x1F, command);
    case IrProtocol.rc6:
      final (start, mode, _, address, command) = rc6FieldsOf(p);
      expect((start, mode), (1, 0));
      return IrCode.rc6(address, command);
    case IrProtocol.kaseikyo:
      expect(p.take(2), [3456, 1728]);
      final b = lsbBytes(
        pulseDistanceBits(p, from: 2, count: 48, threshold: 864),
      );
      expect(b[5], b[2] ^ b[3] ^ b[4], reason: 'parity');
      return IrCode.kaseikyo(
        (b[2] >> 4) | (b[3] << 4),
        b[4],
        vendor: b[0] | (b[1] << 8),
      );
    default:
      fail('no decoder for ${code.protocol}');
  }
}

void main() {
  test('codeset ids are unique and name their kind', () {
    final ids = {for (final c in irLibrary) c.id};
    expect(ids, hasLength(irLibrary.length));
    for (final c in irLibrary) {
      expect(c.id, startsWith('${c.kind.wireName}.'));
      expect(c.source, isNotEmpty);
      expect(c.keys.isEmpty, c.ac != null, reason: c.id);
    }
  });

  test('the brands asked for are in the library or listed to learn', () {
    final brands = {
      for (final c in irLibrary) '${c.kind.wireName}|${c.brand}',
      for (final e in irBrandsToLearn.entries)
        for (final b in e.value) '${e.key.wireName}|$b',
    };
    for (final b in [
      'Samsung',
      'LG',
      'Sony',
      'Panasonic',
      'Philips',
      'TCL',
      'Hisense',
      'Mi',
      'OnePlus',
      'Vu',
    ]) {
      expect(brands, contains('tv|$b'));
    }
    expect(irLibrary.where((c) => c.kind == IrKind.stb), hasLength(2));
    expect(
      [
        for (final c in irLibrary)
          if (c.ac != null) c.id,
      ],
      ['ac.lg', 'ac.samsung', 'ac.voltas'],
    );
  });

  for (final codeset in irLibrary.where((c) => c.ac == null)) {
    test('${codeset.id}: every key decodes back to its code', () {
      for (final MapEntry(key: key, value: code) in codeset.keys.entries) {
        expect(irKeys, contains(key), reason: '${codeset.id} $key');
        final signal = code.encode();
        expect(signal.pattern.first > 0, isTrue);
        expect(signal.pattern.every((t) => t > 0), isTrue);
        expect(signal.pattern.length.isOdd, isTrue, reason: 'ends on a mark');
        expect(signal.durationUs, lessThan(irMaxPatternUs));
        expect(decode(code, signal), code, reason: '${codeset.id} $key');
        // A board takes each of them, by its own frame or as raw times.
        final board = boardSendOf(code);
        expect(board.payload, isNotEmpty);
      }
      // No two keys send the same code.
      expect(codeset.keys.values.toSet(), hasLength(codeset.keys.length));
    });
  }

  for (final codeset in irLibrary.where((c) => c.ac != null)) {
    test('${codeset.id}: every mode, fan and temperature encodes', () {
      final ac = codeset.ac!;
      final seen = <String>{};
      for (final mode in ac.modes) {
        for (final fan in ac.fans) {
          for (var t = ac.minTemperature; t <= ac.maxTemperature; t++) {
            final state = ac.fit(
              AcState(power: true, mode: mode, temperature: t, fan: fan),
            );
            final s = ac.encode(state, before: state);
            expect(s.frequency, 38000);
            expect(s.pattern.every((x) => x > 0), isTrue);
            checkLimits(s);
            seen.add(s.pattern.join(','));
          }
        }
      }
      // Each state its own frame, but dry and fan settings the unit
      // overrides may coincide.
      expect(seen.length, greaterThan(ac.modes.length * 10));
      final off = ac.encode(const AcState(power: false));
      expect(off.pattern, isNotEmpty);
    });
  }

  test('a board sends the short AC frames and refuses the Samsung one', () {
    const on = AcState(power: true, temperature: 24);
    expect(boardRawOf(const LgAc().encode(on))['protocol'], 'raw');
    expect(boardRawOf(const VoltasAc().encode(on))['khz'], 38);
    expect(
      () => boardRawOf(const SamsungAc().encode(on)),
      throwsA(isA<ApiError>()),
    );
  });

  test('toJson lists the keys in remote order', () {
    final json = irCodeset('tv.lg')!.toJson();
    expect(json['protocol'], 'nec');
    expect((json['keys'] as List).first, 'power');
    expect(
      irCodeset('ac.voltas')!.toJson()['ac'],
      containsPair('protocol', 'voltas_ac'),
    );
  });
}
