import 'package:omniflow_engine/src/api/api_error.dart';
import 'package:omniflow_engine/src/ir/ir_protocols.dart';
import 'package:omniflow_engine/src/ir/ir_signal.dart';
import 'package:test/test.dart';

import 'ir_decode.dart';

void main() {
  group('NEC (sbprojects.net NEC page)', () {
    test('a frame is the leader, 32 bits LSB first and a stop burst', () {
      final s = necSignal(0x04, 0x08);
      expect(s.frequency, 38000);
      expect(s.pattern.take(2), [9000, 4500]);
      expect(s.pattern, hasLength(2 + 64 + 1));
      expect(s.pattern.last, 562);
      final bits = pulseDistanceBits(
        s.pattern,
        from: 2,
        count: 32,
        threshold: 1100,
      );
      expect(lsbBytes(bits), [0x04, 0xFB, 0x08, 0xF7]);
      // The LG TV power code as LG lists it, 0x20DF10EF, first bit first.
      expect(msbValue(bits), 0x20DF10EF);
      expect(necHex(0x04, 0x08), 0x20DF10EF);
    });

    test('marks and spaces are 562 us, a 1 has a 1687 us space', () {
      final s = necSignal(0x00, 0xFF);
      for (var i = 2; i < 66; i += 2) {
        expect(s.pattern[i], 562);
        expect(s.pattern[i + 1], anyOf(562, 1687));
      }
    });

    test('extended NEC sends a 16-bit address, low byte first', () {
      final s = necSignal(0x1234, 0x56);
      final bits = pulseDistanceBits(
        s.pattern,
        from: 2,
        count: 32,
        threshold: 1100,
      );
      expect(lsbBytes(bits), [0x34, 0x12, 0x56, 0xA9]);
    });

    test('a held key adds repeat codes 110 ms apart, start to start', () {
      final one = necSignal(0x04, 0x02);
      final held = necSignal(0x04, 0x02, repeats: 2);
      expect(held.pattern.sublist(0, one.pattern.length), one.pattern);
      final rest = held.pattern.sublist(one.pattern.length);
      // gap, 9000, 2250, 562, gap, 9000, 2250, 562
      expect(rest, hasLength(8));
      expect(rest.sublist(1, 4), [9000, 2250, 562]);
      expect(one.durationUs + rest[0], 110000);
      expect(9000 + 2250 + 562 + rest[4], 110000);
    });
  });

  group('Samsung32 (Arduino-IRremote ir_Samsung.hpp)', () {
    List<int> bitsOf(IrSignal s) =>
        pulseDistanceBits(s.pattern, from: 2, count: 32, threshold: 1100);

    test('a 4480 us header, the address twice, command and inverse', () {
      final s = samsung32Signal(0x07, 0x02);
      expect(s.pattern.take(2), [4480, 4480]);
      expect(s.pattern, hasLength(67));
      expect(lsbBytes(bitsOf(s)), [0x07, 0x07, 0x02, 0xFD]);
      expect(msbValue(bitsOf(s)), 0xE0E040BF);
    });

    test('Samsung TV power on is E0E09966 (IRremoteESP8266 test)', () {
      expect(msbValue(bitsOf(samsung32Signal(0x07, 0x99))), 0xE0E09966);
    });
  });

  group('Sony SIRC (sbprojects.net SIRC page)', () {
    test('12 bits: 7 command bits then 5 address bits, three frames', () {
      final s = sircSignal(12, 1, 21);
      expect(s.frequency, 40000);
      // Each frame is the start burst and 12 bits, no trailing space.
      const frame = 2 + 12 * 2 - 1;
      expect(s.pattern, hasLength(3 * frame + 2));
      expect(s.pattern.take(2), [2400, 600]);
      final first = s.pattern.sublist(0, frame);
      expect(sircValueOf(first, 12), sircValue(12, 1, 21));
      // IRremoteESP8266's encodeSony(12, 21, 1) gives 0xA90, the bits
      // first sent first.
      final bits = [
        for (var i = 0; i < 12; i++) (first[2 + 2 * i] > 900 ? 1 : 0),
      ];
      expect(msbValue(bits), 0xA90);
      // Frames start every 45 ms.
      final frameUs = first.fold(0, (a, b) => a + b);
      expect(s.pattern[frame], 45000 - frameUs);
      expect(s.pattern.sublist(frame + 1, 2 * frame + 1), first);
    });

    test('15 and 20 bits match IRremoteESP8266 encodeSony', () {
      List<int> bits(IrSignal s, int n) => [
        for (var i = 0; i < n; i++) (s.pattern[2 + 2 * i] > 900 ? 1 : 0),
      ];
      expect(msbValue(bits(sircSignal(15, 1, 21), 15)), 0x5480);
      expect(msbValue(bits(sircSignal(15, 0xAA, 21), 15)), 0x5455);
      expect(msbValue(bits(sircSignal(20, 1, 1, extended: 1), 20)), 0x81080);
    });

    test('Sony BRAVIA Back (IRCC type 2, device 0x97) is 0x62E9', () {
      final s = sircSignal(15, 0x97, 0x23);
      final bits = [
        for (var i = 0; i < 15; i++) (s.pattern[2 + 2 * i] > 900 ? 1 : 0),
      ];
      expect(msbValue(bits), 0x62E9);
    });
  });

  group('RC5 (sbprojects.net RC5 page)', () {
    test('14 bits of 1.778 ms, start bits, toggle, address, command', () {
      final s = rc5Signal(5, 12);
      expect(s.frequency, 36000);
      expect(rc5WordOf(s.pattern), 0x3000 | (5 << 6) | 12);
      for (final t in s.pattern) {
        expect(t, anyOf(889, 1778));
      }
      // About 25 ms, less the idle first half.
      expect(s.durationUs, lessThanOrEqualTo(14 * 1778 - 889));
    });

    test('the toggle bit and the extended command range', () {
      expect(rc5WordOf(rc5Signal(0, 12, toggle: true).pattern) & 0x800, 0x800);
      // Command 64 and over clears the second start bit (RC5X).
      final word = rc5WordOf(rc5Signal(0, 80).pattern);
      expect(word & 0x1000, 0);
      expect(word & 0x3F, 80 & 0x3F);
    });

    test('a held key repeats the frame every 114 ms', () {
      final one = rc5Signal(0, 16);
      final held = rc5Signal(0, 16, repeats: 1);
      expect(held.pattern, [
        ...one.pattern,
        rc5PeriodUs - one.durationUs,
        ...one.pattern,
      ]);
    });
  });

  group('RC6 mode 0 (sbprojects.net RC6 page)', () {
    test('leader, start bit, mode 0, double trailer, 8 + 8 bits', () {
      final s = rc6Signal(0x00, 0x0C);
      expect(s.frequency, 36000);
      expect(s.pattern.take(2), [2666, 889]);
      expect(rc6FieldsOf(s.pattern), (1, 0, 0, 0x00, 0x0C));
      expect(rc6FieldsOf(rc6Signal(0x12, 0xA5, toggle: true).pattern), (
        1,
        0,
        1,
        0x12,
        0xA5,
      ));
      for (final t in s.pattern.skip(2)) {
        expect(t % 444 <= 2 || t % 444 >= 442, isTrue, reason: '$t');
      }
    });
  });

  group('Kaseikyo (Arduino-IRremote ir_Kaseikyo.hpp)', () {
    List<int> bitsOf(IrSignal s) =>
        pulseDistanceBits(s.pattern, from: 2, count: 48, threshold: 864);

    test('vendor, parity and address, command, XOR', () {
      final s = kaseikyoSignal(panasonicVendor, 0x008, 0x3D);
      expect(s.frequency, 37000);
      expect(s.pattern.take(2), [3456, 1728]);
      expect(s.pattern, hasLength(2 + 96 + 1));
      expect(lsbBytes(bitsOf(s)), [0x02, 0x20, 0x80, 0x00, 0x3D, 0xBD]);
      // The Panasonic TV power code as older libraries print it.
      expect(msbValue(bitsOf(s)), 0x40040100BCBD);
    });

    test('matches IRremoteESP8266 encodePanasonic(0x4004, 1, 0x90, 0xED)', () {
      final s = kaseikyoSignal(panasonicVendor, 0x098, 0xB7);
      expect(msbValue(bitsOf(s)), 0x40040190ED7C);
    });
  });

  group('JVC (Arduino-IRremote ir_JVC.hpp)', () {
    test('header on the first frame only, 8 + 8 bits LSB first', () {
      final s = jvcSignal(0x03, 0x17, repeats: 1);
      expect(s.pattern.take(2), [8416, 4208]);
      final first = pulseDistanceBits(
        s.pattern,
        from: 2,
        count: 16,
        threshold: 1000,
      );
      expect(lsbBytes(first), [0x03, 0x17]);
      // Frame: 2 + 32 + 1; then the 45-unit gap, then 32 + 1 with no header.
      expect(s.pattern[35], 45 * 526);
      expect(s.pattern, hasLength(35 + 1 + 33));
      final again = pulseDistanceBits(
        s.pattern,
        from: 36,
        count: 16,
        threshold: 1000,
      );
      expect(lsbBytes(again), [0x03, 0x17]);
    });
  });

  group('Pronto hex', () {
    test('carrier and times from the learned format', () {
      final s = prontoSignal('0000 006D 0002 0000 0157 00AC 0015 0689');
      expect(s.frequency, 38029);
      expect(s.pattern, [9019, 4523, 552]);
    });

    test('the repeat sequence follows the once sequence when held', () {
      final s = prontoSignal(
        '0000 006D 0001 0001 0157 00AC 0157 0055',
        repeats: 2,
      );
      expect(s.pattern, [9019, 4523, 9019, 2235, 9019]);
    });

    test('a repeat-only code sends its repeat once', () {
      expect(prontoSignal('0000 006D 0000 0001 0157 00AC').pattern, [9019]);
    });

    test('bad codes are refused in words', () {
      for (final bad in [
        '0100 006D 0001 0000 0157 00AC',
        '0000 006D 0002 0000 0157 00AC',
        '0000 0000 0001 0000 0157 00AC',
        'zz',
      ]) {
        expect(
          () => prontoSignal(bad),
          throwsA(isA<ApiError>().having((e) => e.type, 'type', 'invalid')),
          reason: bad,
        );
      }
    });
  });

  group('IrCode JSON', () {
    test('every protocol round-trips and encodes', () {
      final codes = [
        const IrCode.nec(4, 8),
        const IrCode.samsung32(7, 2),
        const IrCode.sirc(12, 1, 21),
        const IrCode.sirc(20, 1, 1, extended: 9),
        const IrCode.rc5(0, 12),
        const IrCode.rc6(0, 12),
        const IrCode.kaseikyo(8, 0x3D),
        const IrCode.jvc(3, 0x17),
        const IrCode.pronto('0000 006D 0002 0000 0157 00AC 0015 0689'),
        IrCode.raw(IrSignal(38000, [9000, 4500, 560])),
      ];
      for (final c in codes) {
        expect(IrCode.fromJson(c.toJson()), c);
        expect(c.encode().pattern, isNotEmpty);
      }
      expect(
        IrCode.fromJson({
          'protocol': 'panasonic',
          'address': 8,
          'command': 0x3D,
        }),
        const IrCode.kaseikyo(8, 0x3D),
      );
    });

    test('out of range values are refused', () {
      for (final bad in <Map<String, Object?>>[
        {'protocol': 'nec', 'address': 70000, 'command': 1},
        {'protocol': 'sirc', 'bits': 13, 'address': 1, 'command': 1},
        {'protocol': 'sirc', 'bits': 12, 'address': 40, 'command': 1},
        {'protocol': 'rc5', 'address': 32, 'command': 1},
        {
          'protocol': 'raw',
          'frequency': 38000,
          'pattern': [0],
        },
        {
          'protocol': 'raw',
          'frequency': 1000,
          'pattern': [500],
        },
        {'protocol': 'morse'},
      ]) {
        expect(
          () => IrCode.fromJson(bad),
          throwsA(isA<ApiError>()),
          reason: '$bad',
        );
      }
    });
  });

  test('a pattern a phone would refuse is refused before it is sent', () {
    expect(
      () => checkedSignal(38000, List.filled(irMaxPatternLength + 1, 100)),
      throwsA(isA<ApiError>()),
    );
    expect(
      () => checkedSignal(38000, [1500000, 1000, 1500000]),
      throwsA(isA<ApiError>()),
    );
    expect(checkedSignal(38000, [9000, 4500, 560]).durationUs, 14060);
  });
}
