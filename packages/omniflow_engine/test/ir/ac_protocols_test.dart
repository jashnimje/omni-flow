import 'package:omniflow_engine/src/api/api_error.dart';
import 'package:omniflow_engine/src/ir/ac_protocols.dart';
import 'package:test/test.dart';

import 'ir_decode.dart';

/// The test vectors here are the captures and expected states in
/// IRremoteESP8266's `test/ir_LG_test.cpp`, `ir_Samsung_test.cpp` and
/// `ir_Voltas_test.cpp` (real remotes, decoded by that library's
/// authors), so the frames are checked against what real units sent.
void main() {
  group('LG 28-bit', () {
    test('cool 25 C, fan max is 0x8800A4E', () {
      const state = AcState(
        power: true,
        mode: AcMode.cool,
        temperature: 25,
        fan: AcFan.high,
      );
      expect(LgAc.frameOf(state), 0x8800A4E);
    });

    test('off is the fixed off frame 0x88C0051', () {
      expect(LgAc.frameOf(const AcState(power: false)), 0x88C0051);
      expect(LgAc.checksum(0x88C0051), 0x1);
    });

    test('the checksum is the nibble sum of a real capture', () {
      // Cool, 22 C, fan medium from a GE6711AR2853M remote.
      expect(LgAc.checksum(0x8808721), 0x1);
    });

    test('timings match the capture: 8500/4250 header, 550 us bits', () {
      final s = LgAc.signalOf(0x8808721);
      expect(s.frequency, 38000);
      expect(s.pattern.take(12), [
        8500, 4250, //
        550, 1600, 550, 550, 550, 550, 550, 550, 550, 1600,
      ]);
      expect(s.pattern, hasLength(2 + 56 + 1));
      final bits = pulseDistanceBits(
        s.pattern,
        from: 2,
        count: 28,
        threshold: 1000,
      );
      expect(msbValue(bits), 0x8808721);
    });

    test('swing is a toggle frame, sent only when it changes', () {
      const ac = LgAc();
      const off = AcState(power: true, temperature: 24);
      final same = ac.encode(off, before: off);
      final turned = ac.encode(
        const AcState(power: true, temperature: 24, swing: true),
        before: off,
      );
      expect(same.pattern, hasLength(59));
      expect(turned.pattern, hasLength(59 + 1 + 59));
      expect(turned.pattern[59], LgAc.gapUs);
      final bits = pulseDistanceBits(
        turned.pattern,
        from: 62,
        count: 28,
        threshold: 1000,
      );
      expect(msbValue(bits), LgAc.swingToggle);
    });
  });

  group('Samsung', () {
    test('the default state is the capture with its checksums', () {
      const state = AcState(
        power: true,
        mode: AcMode.cool,
        temperature: 16,
        fan: AcFan.low,
        swing: true,
      );
      expect(SamsungAc.bytesOf(state), [
        0x02, 0x92, 0x0F, 0x00, 0x00, 0x00, 0xF0, //
        0x01, 0x02, 0xAF, 0x71, 0x00, 0x15, 0xF0,
      ]);
    });

    test('24 C cool, fan auto, swing on and off match real remotes', () {
      const on = AcState(
        power: true,
        mode: AcMode.cool,
        temperature: 24,
        fan: AcFan.auto,
        swing: true,
      );
      expect(SamsungAc.bytesOf(on).sublist(7), [
        0x01, 0x02, 0xAF, 0x71, 0x80, 0x11, 0xF0, //
      ]);
      expect(SamsungAc.bytesOf(on.withChanges({'swing': false})).sublist(7), [
        0x01, 0xE2, 0xFE, 0x71, 0x80, 0x11, 0xF0, //
      ]);
    });

    test('off is the 21-byte off message, its checksums valid', () {
      final off = SamsungAc.bytesOf(const AcState(power: false));
      expect(off, SamsungAc.offMessage);
      expect(SamsungAc.withChecksums(off), off);
    });

    test('timings match sendSamsungAC: header, section marks, LSB first', () {
      final s = SamsungAc.signalOf(
        SamsungAc.bytesOf(
          const AcState(
            power: true,
            mode: AcMode.cool,
            temperature: 16,
            fan: AcFan.low,
            swing: true,
          ),
        ),
      );
      expect(s.pattern.take(8), [690, 17844, 3086, 8864, 586, 436, 586, 1432]);
      // Header 2, per section 2 + 112 + 2, the last gap dropped.
      expect(s.pattern, hasLength(2 + 2 * 116 - 1));
      expect(s.pattern[2 + 114], 586);
      expect(s.pattern[2 + 115], 2886);
      final bits = pulseDistanceBits(
        s.pattern,
        from: 4,
        count: 56,
        threshold: 900,
      );
      expect(lsbBytes(bits), [0x02, 0x92, 0x0F, 0x00, 0x00, 0x00, 0xF0]);
    });
  });

  group('Voltas', () {
    test('kReset is off, cool, 23 C, fan high', () {
      expect(
        VoltasAc.bytesOf(
          const AcState(
            power: false,
            mode: AcMode.cool,
            temperature: 23,
            fan: AcFan.high,
          ),
        ),
        VoltasAc.base,
      );
    });

    test('dry 24 C on matches a real remote (with its Wi-Fi bit)', () {
      final b = VoltasAc.bytesOf(
        const AcState(
          power: true,
          mode: AcMode.dry,
          temperature: 24,
          fan: AcFan.auto,
        ),
      );
      // Dry runs the fan low. The capture also had the Wi-Fi bit set.
      b[2] |= 0x08;
      b[9] = VoltasAc.checksum(b);
      expect(b, [0x33, 0x84, 0x88, 0x18, 0x3B, 0x3B, 0x3B, 0x11, 0x00, 0xE6]);
    });

    test('timings: no header, MSB first, 1026 us marks', () {
      final s = VoltasAc.signalOf(VoltasAc.base);
      expect(s.pattern, hasLength(161));
      // The capture's first byte, 0x33: 0 0 1 1 0 0 1 1.
      expect(s.pattern.take(8), [1026, 554, 1026, 554, 1026, 2553, 1026, 2553]);
      final bits = [
        for (var i = 0; i < 80; i++) s.pattern[2 * i + 1] > 1500 ? 1 : 0,
      ];
      expect(msbBytes(bits), VoltasAc.base);
    });

    test('the fan mode has no auto speed', () {
      final b = VoltasAc.bytesOf(
        const AcState(power: true, mode: AcMode.fan, fan: AcFan.auto),
      );
      expect(b[1] >> 5, 0x1);
    });
  });

  group('state', () {
    test('fit refuses a mode the unit lacks and clamps the temperature', () {
      expect(
        () => const VoltasAc().fit(const AcState(mode: AcMode.auto)),
        throwsA(isA<ApiError>()),
      );
      expect(const LgAc().fit(const AcState(temperature: 40)).temperature, 30);
    });

    test('changes are checked and kept as thing state', () {
      const before = AcState();
      final after = before.withChanges({
        'power': true,
        'mode': 'heat',
        'temperature': 27,
        'fan': 'low',
        'swing': true,
      });
      expect(AcState.fromThing(after.toThing()), after);
      expect(
        () => before.withChanges({'mode': 'turbo'}),
        throwsA(isA<ApiError>()),
      );
      expect(
        () => before.withChanges({'power': 'yes'}),
        throwsA(isA<ApiError>()),
      );
    });
  });
}
