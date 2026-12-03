import '../api/api_error.dart';
import 'ir_signal.dart';

/// An air conditioner's remote sends its whole state with every press, so
/// the engine keeps that state and builds the frame from it.
enum AcMode {
  auto('auto'),
  cool('cool'),
  dry('dry'),
  fan('fan'),
  heat('heat');

  const AcMode(this.wireName);

  final String wireName;

  static AcMode? fromWire(Object? name) =>
      values.where((m) => m.wireName == name).firstOrNull;
}

enum AcFan {
  auto('auto'),
  low('low'),
  medium('medium'),
  high('high');

  const AcFan(this.wireName);

  final String wireName;

  static AcFan? fromWire(Object? name) =>
      values.where((f) => f.wireName == name).firstOrNull;
}

/// The state keys an AC remote thing keeps.
const acStateKeys = (
  power: 'ac_power',
  mode: 'ac_mode',
  temperature: 'ac_temperature',
  fan: 'ac_fan',
  swing: 'ac_swing',
);

/// What the remote last told the air conditioner.
class AcState {
  const AcState({
    this.power = false,
    this.mode = AcMode.cool,
    this.temperature = 24,
    this.fan = AcFan.auto,
    this.swing = false,
  });

  final bool power;
  final AcMode mode;
  final int temperature;
  final AcFan fan;
  final bool swing;

  /// The state as a thing keeps it, under [acStateKeys]. Keys missing or
  /// out of place read as the defaults.
  factory AcState.fromThing(Map<String, Object?> state) {
    final t = state[acStateKeys.temperature];
    return AcState(
      power: state[acStateKeys.power] == true,
      mode: AcMode.fromWire(state[acStateKeys.mode]) ?? AcMode.cool,
      temperature: t is num ? t.round() : 24,
      fan: AcFan.fromWire(state[acStateKeys.fan]) ?? AcFan.auto,
      swing: state[acStateKeys.swing] == true,
    );
  }

  /// This state with the fields [changes] gives (`power`, `mode`,
  /// `temperature`, `fan`, `swing`). Throws `invalid` for a value that is
  /// not one.
  AcState withChanges(Map<String, Object?> changes) {
    final power = changes['power'];
    final mode = changes['mode'];
    final temperature = changes['temperature'];
    final fan = changes['fan'];
    final swing = changes['swing'];
    if (power != null && power is! bool) {
      throw ApiError('invalid', 'power is true or false');
    }
    if (swing != null && swing is! bool) {
      throw ApiError('invalid', 'swing is true or false');
    }
    if (temperature != null && temperature is! num) {
      throw ApiError('invalid', 'temperature is a number in degrees C');
    }
    final m = mode == null ? this.mode : AcMode.fromWire(mode);
    if (m == null) {
      throw ApiError(
        'invalid',
        'mode is one of ${AcMode.values.map((m) => m.wireName).join(', ')}',
      );
    }
    final f = fan == null ? this.fan : AcFan.fromWire(fan);
    if (f == null) {
      throw ApiError(
        'invalid',
        'fan is one of ${AcFan.values.map((f) => f.wireName).join(', ')}',
      );
    }
    return AcState(
      power: power as bool? ?? this.power,
      mode: m,
      temperature: (temperature as num?)?.round() ?? this.temperature,
      fan: f,
      swing: swing as bool? ?? this.swing,
    );
  }

  Map<String, Object?> toThing() => {
    acStateKeys.power: power,
    acStateKeys.mode: mode.wireName,
    acStateKeys.temperature: temperature,
    acStateKeys.fan: fan.wireName,
    acStateKeys.swing: swing,
  };

  Map<String, Object?> toJson() => {
    'power': power,
    'mode': mode.wireName,
    'temperature': temperature,
    'fan': fan.wireName,
    'swing': swing,
  };

  @override
  bool operator ==(Object other) =>
      other is AcState &&
      other.power == power &&
      other.mode == mode &&
      other.temperature == temperature &&
      other.fan == fan &&
      other.swing == swing;

  @override
  int get hashCode => Object.hash(power, mode, temperature, fan, swing);

  @override
  String toString() => 'AcState(${toJson()})';
}

/// One air conditioner protocol: what it takes, and its frames.
abstract class AcProtocol {
  const AcProtocol();

  String get id;
  List<AcMode> get modes;
  List<AcFan> get fans;
  int get minTemperature;
  int get maxTemperature;

  /// [state] brought into what this protocol takes: a temperature inside
  /// its range, and a mode and fan it has. Throws `invalid` for a mode or
  /// fan it does not have.
  AcState fit(AcState state) {
    if (!modes.contains(state.mode)) {
      throw ApiError(
        'invalid',
        'this air conditioner has no ${state.mode.wireName} mode. It takes '
            '${modes.map((m) => m.wireName).join(', ')}',
      );
    }
    if (!fans.contains(state.fan)) {
      throw ApiError(
        'invalid',
        'this air conditioner has no ${state.fan.wireName} fan. It takes '
            '${fans.map((f) => f.wireName).join(', ')}',
      );
    }
    return AcState(
      power: state.power,
      mode: state.mode,
      temperature: state.temperature.clamp(minTemperature, maxTemperature),
      fan: state.fan,
      swing: state.swing,
    );
  }

  /// The signal that takes the unit from [before] (null when unknown) to
  /// [after], which [fit] has already brought in range.
  IrSignal encode(AcState after, {AcState? before});

  Map<String, Object?> toJson() => {
    'protocol': id,
    'modes': [for (final m in modes) m.wireName],
    'fans': [for (final f in fans) f.wireName],
    'minTemperature': minTemperature,
    'maxTemperature': maxTemperature,
  };
}

// ---------------------------------------------------------------- LG

/// LG's 28-bit AC frame (IRremoteESP8266 `ir_LG.h` and `ir_LG.cpp`): the
/// signature 0x88, 2 power bits, 3 mode bits at 12, the temperature less
/// 15 at 8, the fan at 4, and a checksum nibble, the sum of the nibbles
/// above it. Sent most significant bit first at 38 kHz. Off and the
/// vertical swing are their own fixed frames; swing is a toggle, so it is
/// sent only when it changes.
class LgAc extends AcProtocol {
  const LgAc();

  static const signature = 0x88;
  static const offFrame = 0x88C0051;
  static const swingToggle = 0x8810001;
  static const headerMark = 8500;
  static const headerSpace = 4250;
  static const bitMark = 550;
  static const oneSpace = 1600;
  static const zeroSpace = 550;
  static const gapUs = 39750;

  static const _modes = {
    AcMode.cool: 0,
    AcMode.dry: 1,
    AcMode.fan: 2,
    AcMode.auto: 3,
    AcMode.heat: 4,
  };
  static const _fans = {
    AcFan.low: 1,
    AcFan.medium: 2,
    AcFan.high: 4,
    AcFan.auto: 5,
  };

  @override
  String get id => 'lg_ac';

  @override
  List<AcMode> get modes => _modes.keys.toList();

  @override
  List<AcFan> get fans => _fans.keys.toList();

  @override
  int get minTemperature => 16;

  @override
  int get maxTemperature => 30;

  /// The 28-bit frame for [state].
  static int frameOf(AcState state) {
    if (!state.power) return offFrame;
    final body =
        (signature << 20) |
        (_modes[state.mode]! << 12) |
        ((state.temperature - 15) << 8) |
        (_fans[state.fan]! << 4);
    return body | checksum(body);
  }

  /// The sum of the six nibbles above the checksum, low nibble.
  static int checksum(int frame) {
    var sum = 0;
    for (var v = frame >> 4; v > 0; v >>= 4) {
      sum += v & 0xF;
    }
    return sum & 0xF;
  }

  static IrSignal signalOf(int frame) {
    final p = PatternBuilder()
      ..mark(headerMark)
      ..space(headerSpace);
    for (var i = 27; i >= 0; i--) {
      p
        ..mark(bitMark)
        ..space((frame >> i) & 1 == 1 ? oneSpace : zeroSpace);
    }
    p.mark(bitMark);
    return IrSignal(38000, p.build());
  }

  @override
  IrSignal encode(AcState after, {AcState? before}) {
    var signal = signalOf(frameOf(after));
    final swingChanged = after.power && after.swing != (before?.swing ?? false);
    if (swingChanged) signal = signal.followedBy(signalOf(swingToggle), gapUs);
    return signal;
  }
}

// ---------------------------------------------------------------- Samsung

/// Samsung's 14-byte AC state in two 7-byte sections (IRremoteESP8266
/// `ir_Samsung.h` and `ir_Samsung.cpp`), least significant bit first at
/// 38 kHz. Each section carries its own checksum: the set bits of the
/// section outside the checksum nibbles, XOR 0xFF, its high nibble in
/// byte 2's low nibble and its low nibble in byte 1's high nibble. Off is
/// the fixed 21-byte off message.
class SamsungAc extends AcProtocol {
  const SamsungAc();

  static const headerMark = 690;
  static const headerSpace = 17844;
  static const sectionMark = 3086;
  static const sectionSpace = 8864;
  static const sectionGap = 2886;
  static const bitMark = 586;
  static const oneSpace = 1432;
  static const zeroSpace = 436;

  /// The remote's default state, as `kReset` in `ir_Samsung.cpp`: on,
  /// cool, 16 C, fan low, swing on. Its checksums are set when sent.
  static const base = [
    0x02, 0x92, 0x0F, 0x00, 0x00, 0x00, 0xF0, //
    0x01, 0x02, 0xAE, 0x71, 0x00, 0x15, 0xF0,
  ];

  /// `sendOff()` in `ir_Samsung.cpp`.
  static const offMessage = [
    0x02, 0xB2, 0x0F, 0x00, 0x00, 0x00, 0xC0, //
    0x01, 0xD2, 0x0F, 0x00, 0x00, 0x00, 0x00,
    0x01, 0x02, 0xFF, 0x71, 0x80, 0x11, 0xC0,
  ];

  static const _modes = {
    AcMode.auto: 0,
    AcMode.cool: 1,
    AcMode.dry: 2,
    AcMode.fan: 3,
    AcMode.heat: 4,
  };
  static const _fans = {
    AcFan.auto: 0,
    AcFan.low: 2,
    AcFan.medium: 4,
    AcFan.high: 5,
  };

  /// Auto mode takes its own fan value only.
  static const _autoModeFan = 6;
  static const _swingOn = 0x2;
  static const _swingOff = 0x7;

  @override
  String get id => 'samsung_ac';

  @override
  List<AcMode> get modes => _modes.keys.toList();

  @override
  List<AcFan> get fans => _fans.keys.toList();

  @override
  int get minTemperature => 16;

  @override
  int get maxTemperature => 30;

  /// The 14 bytes for [state], checksums set. Power off is [offMessage].
  static List<int> bytesOf(AcState state) {
    if (!state.power) return [...offMessage];
    final b = [...base];
    b[9] = (b[9] & 0x8F) | ((state.swing ? _swingOn : _swingOff) << 4);
    b[11] = (b[11] & 0x0F) | ((state.temperature - 16) << 4);
    final fan = state.mode == AcMode.auto ? _autoModeFan : _fans[state.fan]!;
    b[12] = (b[12] & 0x81) | (fan << 1) | (_modes[state.mode]! << 4);
    // Both power fields on.
    b[6] |= 0x30;
    b[13] |= 0x30;
    return withChecksums(b);
  }

  /// [bytes] with each 7-byte section's checksum set.
  static List<int> withChecksums(List<int> bytes) {
    final out = [...bytes];
    for (var s = 0; s + 7 <= out.length; s += 7) {
      final sum = sectionChecksum(out.sublist(s, s + 7));
      out[s + 1] = (out[s + 1] & 0x0F) | ((sum & 0x0F) << 4);
      out[s + 2] = (out[s + 2] & 0xF0) | (sum >> 4);
    }
    return out;
  }

  static int sectionChecksum(List<int> section) {
    int bits(int v) {
      var n = 0;
      for (; v > 0; v >>= 1) {
        n += v & 1;
      }
      return n;
    }

    var sum =
        bits(section[0]) + bits(section[1] & 0x0F) + bits(section[2] >> 4);
    for (final b in section.sublist(3)) {
      sum += bits(b);
    }
    return sum ^ 0xFF;
  }

  static IrSignal signalOf(List<int> bytes) {
    final p = PatternBuilder()
      ..mark(headerMark)
      ..space(headerSpace);
    for (var s = 0; s < bytes.length; s += 7) {
      p
        ..mark(sectionMark)
        ..space(sectionSpace);
      for (final byte in bytes.sublist(s, s + 7)) {
        for (var i = 0; i < 8; i++) {
          p
            ..mark(bitMark)
            ..space((byte >> i) & 1 == 1 ? oneSpace : zeroSpace);
        }
      }
      p
        ..mark(bitMark)
        ..space(sectionGap);
    }
    return IrSignal(38000, p.build());
  }

  @override
  IrSignal encode(AcState after, {AcState? before}) => signalOf(bytesOf(after));
}

// ---------------------------------------------------------------- Voltas

/// Voltas's 10-byte AC state (IRremoteESP8266 `ir_Voltas.h` and
/// `ir_Voltas.cpp`): no header, most significant bit first at 38 kHz,
/// marks of 1026 us, spaces of 2553 or 554 us. Byte 1 holds the mode (low
/// nibble) and fan (top 3 bits), byte 2 the vertical swing (low 3 bits)
/// and power (top bit), byte 3 the temperature less 16. The last byte is
/// the sum of the others, inverted. Voltas has no auto mode.
class VoltasAc extends AcProtocol {
  const VoltasAc();

  static const bitMark = 1026;
  static const oneSpace = 2553;
  static const zeroSpace = 554;

  /// `kReset` in `ir_Voltas.cpp`: off, cool, 23 C, fan high.
  static const base = [
    0x33, 0x28, 0x00, 0x17, 0x3B, 0x3B, 0x3B, 0x11, 0x00, 0xCB, //
  ];

  static const _modes = {
    AcMode.cool: 0x8,
    AcMode.dry: 0x4,
    AcMode.fan: 0x1,
    AcMode.heat: 0x2,
  };
  static const _fans = {
    AcFan.high: 0x1,
    AcFan.medium: 0x2,
    AcFan.low: 0x4,
    AcFan.auto: 0x7,
  };

  @override
  String get id => 'voltas_ac';

  @override
  List<AcMode> get modes => _modes.keys.toList();

  @override
  List<AcFan> get fans => _fans.keys.toList();

  @override
  int get minTemperature => 16;

  @override
  int get maxTemperature => 30;

  static List<int> bytesOf(AcState state) {
    final b = [...base];
    // The fan mode has no auto speed, and dry runs the fan low
    // (IRVoltas::setFan and setMode).
    var fan = state.fan;
    if (state.mode == AcMode.fan && fan == AcFan.auto) fan = AcFan.high;
    if (state.mode == AcMode.dry) fan = AcFan.low;
    b[1] = (b[1] & 0x10) | _modes[state.mode]! | (_fans[fan]! << 5);
    b[2] = (b[2] & 0x78) | (state.swing ? 0x7 : 0) | (state.power ? 0x80 : 0);
    b[3] = (b[3] & 0xF0) | (state.temperature - 16);
    b[9] = checksum(b);
    return b;
  }

  static int checksum(List<int> bytes) {
    var sum = 0;
    for (final b in bytes.sublist(0, bytes.length - 1)) {
      sum += b;
    }
    return (~sum) & 0xFF;
  }

  static IrSignal signalOf(List<int> bytes) {
    final p = PatternBuilder();
    for (final byte in bytes) {
      for (var i = 7; i >= 0; i--) {
        p
          ..mark(bitMark)
          ..space((byte >> i) & 1 == 1 ? oneSpace : zeroSpace);
      }
    }
    p.mark(bitMark);
    return IrSignal(38000, p.build());
  }

  @override
  IrSignal encode(AcState after, {AcState? before}) => signalOf(bytesOf(after));
}
