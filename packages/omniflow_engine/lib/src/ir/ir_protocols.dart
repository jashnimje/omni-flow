import '../api/api_error.dart';
import 'ir_signal.dart';

/// The IR protocols the engine encodes. Timings and frame layouts follow
/// the public write-ups named in `SOURCES.md` beside this file.
enum IrProtocol {
  /// NEC: address, inverted address (or a 16-bit extended address),
  /// command, inverted command. 38 kHz.
  nec('nec'),

  /// Samsung32: NEC's bits with a 4.5 ms header mark, the address byte
  /// twice. 38 kHz.
  samsung32('samsung32'),

  /// Sony SIRC, 12, 15 or 20 bits, sent three times. 40 kHz.
  sirc('sirc'),

  /// Philips RC5, bi-phase, 14 bits. 36 kHz.
  rc5('rc5'),

  /// Philips RC6 mode 0, bi-phase, 8-bit address and command. 36 kHz.
  rc6('rc6'),

  /// Kaseikyo (Panasonic and others): 48 bits with a vendor id. 37 kHz.
  kaseikyo('kaseikyo'),

  /// JVC: 8-bit address and command. 38 kHz.
  jvc('jvc'),

  /// A Pronto hex code (learned format, `0000 ...`).
  pronto('pronto'),

  /// On and off times as they are.
  raw('raw');

  const IrProtocol(this.wireName);

  final String wireName;

  static IrProtocol? fromWire(Object? name) => name == 'panasonic'
      ? kaseikyo
      : values.where((p) => p.wireName == name).firstOrNull;
}

/// The vendor id Panasonic sends in a Kaseikyo frame.
const panasonicVendor = 0x2002;

/// One code in one protocol, as the library and `ir.send` give it:
/// `{protocol: nec, address: 4, command: 8}`.
class IrCode {
  const IrCode._(
    this.protocol, {
    this.address = 0,
    this.command = 0,
    this.bits = 0,
    this.extended = 0,
    this.vendor = panasonicVendor,
    this.pronto,
    this.raw,
  });

  const IrCode.nec(int address, int command)
    : this._(IrProtocol.nec, address: address, command: command);

  const IrCode.samsung32(int address, int command)
    : this._(IrProtocol.samsung32, address: address, command: command);

  /// [bits] is 12, 15 or 20. [extended] is the 20-bit form's last 8 bits.
  const IrCode.sirc(int bits, int address, int command, {int extended = 0})
    : this._(
        IrProtocol.sirc,
        bits: bits,
        address: address,
        command: command,
        extended: extended,
      );

  /// [command] is 0 to 127: 64 and over is the extended RC5 range, sent
  /// with the second start bit low.
  const IrCode.rc5(int address, int command)
    : this._(IrProtocol.rc5, address: address, command: command);

  const IrCode.rc6(int address, int command)
    : this._(IrProtocol.rc6, address: address, command: command);

  /// [address] is the 12 bits after the vendor parity.
  const IrCode.kaseikyo(
    int address,
    int command, {
    int vendor = panasonicVendor,
  }) : this._(
         IrProtocol.kaseikyo,
         address: address,
         command: command,
         vendor: vendor,
       );

  const IrCode.jvc(int address, int command)
    : this._(IrProtocol.jvc, address: address, command: command);

  const IrCode.pronto(String hex) : this._(IrProtocol.pronto, pronto: hex);

  IrCode.raw(IrSignal signal) : this._(IrProtocol.raw, raw: signal);

  final IrProtocol protocol;
  final int address;
  final int command;
  final int bits;
  final int extended;
  final int vendor;
  final String? pronto;
  final IrSignal? raw;

  /// Parses `{protocol, ...}`. Throws `invalid` saying what is wrong.
  factory IrCode.fromJson(Map<String, Object?> json) {
    final protocol = IrProtocol.fromWire(json['protocol']);
    if (protocol == null) {
      throw ApiError(
        'invalid',
        'protocol is one of ${IrProtocol.values.map((p) => p.wireName).join(', ')}',
      );
    }
    int whole(String key, int min, int max, {int? orElse}) {
      final v = json[key] ?? orElse;
      if (v is! int || v < min || v > max) {
        throw ApiError(
          'invalid',
          '$key is a whole number from $min to $max for ${protocol.wireName}',
        );
      }
      return v;
    }

    final code = switch (protocol) {
      IrProtocol.nec => IrCode.nec(
        whole('address', 0, 0xFFFF),
        whole('command', 0, 0xFF),
      ),
      IrProtocol.samsung32 => IrCode.samsung32(
        whole('address', 0, 0xFFFF),
        whole('command', 0, 0xFF),
      ),
      IrProtocol.sirc => () {
        final bits = whole('bits', 12, 20);
        if (bits != 12 && bits != 15 && bits != 20) {
          throw ApiError('invalid', 'bits is 12, 15 or 20 for sirc');
        }
        return IrCode.sirc(
          bits,
          whole('address', 0, bits == 15 ? 0xFF : 0x1F),
          whole('command', 0, 0x7F),
          extended: bits == 20 ? whole('extended', 0, 0xFF, orElse: 0) : 0,
        );
      }(),
      IrProtocol.rc5 => IrCode.rc5(
        whole('address', 0, 31),
        whole('command', 0, 127),
      ),
      IrProtocol.rc6 => IrCode.rc6(
        whole('address', 0, 0xFF),
        whole('command', 0, 0xFF),
      ),
      IrProtocol.kaseikyo => IrCode.kaseikyo(
        whole('address', 0, 0xFFF),
        whole('command', 0, 0xFF),
        vendor: whole('vendor', 0, 0xFFFF, orElse: panasonicVendor),
      ),
      IrProtocol.jvc => IrCode.jvc(
        whole('address', 0, 0xFF),
        whole('command', 0, 0xFF),
      ),
      IrProtocol.pronto => () {
        final hex = json['hex'];
        if (hex is! String) {
          throw ApiError('invalid', 'hex is the Pronto code, 0000 ...');
        }
        // Parsed now, so a bad code fails where it is given.
        prontoSignal(hex);
        return IrCode.pronto(hex);
      }(),
      IrProtocol.raw => IrCode.raw(
        checkedSignal(json['frequency'], json['pattern']),
      ),
    };
    return code;
  }

  Map<String, Object?> toJson() => switch (protocol) {
    IrProtocol.pronto => {'protocol': protocol.wireName, 'hex': pronto},
    IrProtocol.raw => {'protocol': protocol.wireName, ...raw!.toJson()},
    IrProtocol.sirc => {
      'protocol': protocol.wireName,
      'bits': bits,
      'address': address,
      'command': command,
      if (bits == 20) 'extended': extended,
    },
    IrProtocol.kaseikyo => {
      'protocol': protocol.wireName,
      'vendor': vendor,
      'address': address,
      'command': command,
    },
    _ => {
      'protocol': protocol.wireName,
      'address': address,
      'command': command,
    },
  };

  /// Whether a receiver tells two presses apart by a toggle bit.
  bool get toggles => protocol == IrProtocol.rc5 || protocol == IrProtocol.rc6;

  /// The signal for one press. [repeats] adds that many repeat frames (a
  /// held key). [toggle] is the RC5 and RC6 toggle bit, which the sender
  /// flips on each new press.
  IrSignal encode({int repeats = 0, bool toggle = false}) => switch (protocol) {
    IrProtocol.nec => necSignal(address, command, repeats: repeats),
    IrProtocol.samsung32 => samsung32Signal(address, command, repeats: repeats),
    IrProtocol.sirc => sircSignal(
      bits,
      address,
      command,
      extended: extended,
      repeats: repeats,
    ),
    IrProtocol.rc5 => rc5Signal(
      address,
      command,
      toggle: toggle,
      repeats: repeats,
    ),
    IrProtocol.rc6 => rc6Signal(
      address,
      command,
      toggle: toggle,
      repeats: repeats,
    ),
    IrProtocol.kaseikyo => kaseikyoSignal(
      vendor,
      address,
      command,
      repeats: repeats,
    ),
    IrProtocol.jvc => jvcSignal(address, command, repeats: repeats),
    IrProtocol.pronto => prontoSignal(pronto!, repeats: repeats),
    IrProtocol.raw => raw!,
  };

  @override
  bool operator ==(Object other) =>
      other is IrCode &&
      other.protocol == protocol &&
      other.address == address &&
      other.command == command &&
      other.bits == bits &&
      other.extended == extended &&
      other.vendor == vendor &&
      other.pronto == pronto &&
      _samePattern(other.raw, raw);

  static bool _samePattern(IrSignal? a, IrSignal? b) {
    if (a == null || b == null) return a == b;
    if (a.frequency != b.frequency || a.pattern.length != b.pattern.length) {
      return false;
    }
    for (var i = 0; i < a.pattern.length; i++) {
      if (a.pattern[i] != b.pattern[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode =>
      Object.hash(protocol, address, command, bits, extended, vendor, pronto);

  @override
  String toString() => 'IrCode(${toJson()})';
}

/// Frames of one press, [repeats] more after the first, each [periodUs]
/// from start to start (or [gapUs] after the end when given).
IrSignal _repeated(
  IrSignal first,
  int repeats, {
  IrSignal? again,
  int? periodUs,
  int? gapUs,
}) {
  var out = first;
  var last = first;
  for (var i = 0; i < repeats; i++) {
    final next = again ?? first;
    final gap = gapUs ?? (periodUs! - last.durationUs);
    out = out.followedBy(next, gap);
    last = next;
  }
  return out;
}

/// Pulse distance bits, least significant first: a mark of [bitMark], then
/// [oneSpace] or [zeroSpace].
void _lsbFirst(
  PatternBuilder p,
  List<int> bytes, {
  required int bitMark,
  required int oneSpace,
  required int zeroSpace,
}) {
  for (final byte in bytes) {
    for (var i = 0; i < 8; i++) {
      p
        ..mark(bitMark)
        ..space((byte >> i) & 1 == 1 ? oneSpace : zeroSpace);
    }
  }
}

// ---------------------------------------------------------------- NEC

/// NEC timings, the same the OmniFlow firmware sends (sbprojects.net: a 9
/// ms burst, 4.5 ms space, 560 us bursts, 1.125 or 2.25 ms bits, a repeat
/// code every 110 ms).
const necHeaderMark = 9000;
const necHeaderSpace = 4500;
const necBitMark = 562;
const necOneSpace = 1687;
const necZeroSpace = 562;
const necRepeatSpace = 2250;
const necPeriodUs = 110000;
const necFrequency = 38000;

/// The four bytes of an NEC frame. An [address] of 0 to 255 is standard
/// NEC (the address, then its inverse); a larger one is extended NEC, its
/// low byte first.
List<int> necBytes(int address, int command) => [
  address & 0xFF,
  address <= 0xFF ? (~address) & 0xFF : (address >> 8) & 0xFF,
  command & 0xFF,
  (~command) & 0xFF,
];

/// One NEC press, and [repeats] repeat codes (a held key).
IrSignal necSignal(int address, int command, {int repeats = 0}) {
  final p = PatternBuilder()
    ..mark(necHeaderMark)
    ..space(necHeaderSpace);
  _lsbFirst(
    p,
    necBytes(address, command),
    bitMark: necBitMark,
    oneSpace: necOneSpace,
    zeroSpace: necZeroSpace,
  );
  p.mark(necBitMark);
  final frame = IrSignal(necFrequency, p.build());
  final repeat = IrSignal(necFrequency, [
    necHeaderMark,
    necRepeatSpace,
    necBitMark,
  ]);
  return _repeated(frame, repeats, again: repeat, periodUs: necPeriodUs);
}

/// The 32-bit "hex" form of an NEC code that the board's `ir_code` takes
/// and many remote lists print: the frame's bits, first sent first.
int necHex(int address, int command) {
  var out = 0;
  final bytes = necBytes(address, command);
  for (final byte in bytes) {
    for (var i = 0; i < 8; i++) {
      out = (out << 1) | ((byte >> i) & 1);
    }
  }
  return out;
}

// ---------------------------------------------------------------- Samsung32

/// Samsung32 timings (Arduino-IRremote `ir_Samsung.hpp`, unit 560 us).
const samsungHeader = 4480;
const samsungBitMark = 560;
const samsungOneSpace = 1680;
const samsungZeroSpace = 560;
const samsungPeriodUs = 110000;

/// A Samsung32 press. An [address] under 256 is sent twice, as Samsung
/// TVs (device 7, `0x0707`) do.
IrSignal samsung32Signal(int address, int command, {int repeats = 0}) {
  final low = address & 0xFF;
  final high = address <= 0xFF ? low : (address >> 8) & 0xFF;
  final p = PatternBuilder()
    ..mark(samsungHeader)
    ..space(samsungHeader);
  _lsbFirst(
    p,
    [low, high, command & 0xFF, (~command) & 0xFF],
    bitMark: samsungBitMark,
    oneSpace: samsungOneSpace,
    zeroSpace: samsungZeroSpace,
  );
  p.mark(samsungBitMark);
  final frame = IrSignal(necFrequency, p.build());
  return _repeated(frame, repeats, periodUs: samsungPeriodUs);
}

// ---------------------------------------------------------------- Sony SIRC

/// SIRC (sbprojects.net): 40 kHz, a 2.4 ms start burst, 1.2 ms for a 1,
/// 0.6 ms for a 0, 0.6 ms spaces, least significant bit first, a frame
/// every 45 ms. A Sony receiver wants it three times.
const sircFrequency = 40000;
const sircHeaderMark = 2400;
const sircSpace = 600;
const sircOneMark = 1200;
const sircZeroMark = 600;
const sircPeriodUs = 45000;
const sircMinFrames = 3;

/// The SIRC code as one number, bit 0 sent first: the 7-bit command, then
/// the address (5 bits, or 8 for the 15-bit form), then for 20 bits the 8
/// extended bits. The OmniFlow board's `SONY` code is this number.
int sircValue(int bits, int address, int command, {int extended = 0}) =>
    switch (bits) {
      12 => (command & 0x7F) | ((address & 0x1F) << 7),
      15 => (command & 0x7F) | ((address & 0xFF) << 7),
      _ =>
        (command & 0x7F) | ((address & 0x1F) << 7) | ((extended & 0xFF) << 12),
    };

/// A SIRC press: three frames, and [repeats] more.
IrSignal sircSignal(
  int bits,
  int address,
  int command, {
  int extended = 0,
  int repeats = 0,
}) {
  final value = sircValue(bits, address, command, extended: extended);
  final p = PatternBuilder()
    ..mark(sircHeaderMark)
    ..space(sircSpace);
  for (var i = 0; i < bits; i++) {
    p
      ..mark((value >> i) & 1 == 1 ? sircOneMark : sircZeroMark)
      ..space(sircSpace);
  }
  final frame = IrSignal(sircFrequency, p.build());
  return _repeated(frame, sircMinFrames - 1 + repeats, periodUs: sircPeriodUs);
}

// ---------------------------------------------------------------- RC5

/// RC5 (sbprojects.net): 36 kHz, bits of 1.778 ms in two halves, a 0 is a
/// burst in the first half and a 1 in the second, most significant bit
/// first, repeated every 114 ms while held.
const rc5Frequency = 36000;
const rc5Half = 889;
const rc5PeriodUs = 113778;

/// The 14-bit RC5 word: two start bits (the second low for commands 64 to
/// 127), the toggle, 5 address bits and 6 command bits.
int rc5Word(int address, int command, {bool toggle = false}) =>
    0x2000 |
    (command & 0x40 == 0 ? 0x1000 : 0) |
    (toggle ? 0x800 : 0) |
    ((address & 0x1F) << 6) |
    (command & 0x3F);

IrSignal rc5Signal(
  int address,
  int command, {
  bool toggle = false,
  int repeats = 0,
}) {
  final word = rc5Word(address, command, toggle: toggle);
  final p = PatternBuilder();
  for (var bit = 13; bit >= 0; bit--) {
    if ((word >> bit) & 1 == 1) {
      p
        ..space(rc5Half)
        ..mark(rc5Half);
    } else {
      p
        ..mark(rc5Half)
        ..space(rc5Half);
    }
  }
  final frame = IrSignal(rc5Frequency, p.build());
  return _repeated(frame, repeats, periodUs: rc5PeriodUs);
}

// ---------------------------------------------------------------- RC6

/// RC6 mode 0 (sbprojects.net): 36 kHz, t = 444 us, a 6t leader and 2t
/// space, the start bit, three mode bits, the double-width trailer bit
/// (the toggle), 8 address and 8 command bits, most significant first. A 1
/// is a mark then a space, the opposite of RC5. 6t of signal-free time
/// ends a frame.
const rc6Frequency = 36000;
const rc6Unit = 444;
const rc6LeaderMark = 2666;
const rc6LeaderSpace = 889;
const rc6SignalFree = 2666;

IrSignal rc6Signal(
  int address,
  int command, {
  bool toggle = false,
  int repeats = 0,
}) {
  final p = PatternBuilder()
    ..mark(rc6LeaderMark)
    ..space(rc6LeaderSpace);
  void bit(bool one, [int width = rc6Unit]) {
    if (one) {
      p
        ..mark(width)
        ..space(width);
    } else {
      p
        ..space(width)
        ..mark(width);
    }
  }

  bit(true);
  for (var i = 0; i < 3; i++) {
    bit(false);
  }
  bit(toggle, 2 * rc6Unit);
  for (final byte in [address & 0xFF, command & 0xFF]) {
    for (var i = 7; i >= 0; i--) {
      bit((byte >> i) & 1 == 1);
    }
  }
  final frame = IrSignal(rc6Frequency, p.build());
  return _repeated(frame, repeats, gapUs: rc6SignalFree);
}

// ---------------------------------------------------------------- Kaseikyo

/// Kaseikyo timings (Arduino-IRremote `ir_Kaseikyo.hpp`, unit 432 us): an
/// 8-unit header mark, 4-unit space, 1 or 3 unit spaces, 37 kHz, a frame
/// every 130 ms.
const kaseikyoFrequency = 37000;
const kaseikyoUnit = 432;
const kaseikyoPeriodUs = 130000;

/// The six bytes of a Kaseikyo frame: the vendor id (low byte first), its
/// 4-bit parity with the low 4 address bits, the high 8 address bits, the
/// command, and the XOR of the three bytes before it.
List<int> kaseikyoBytes(int vendor, int address, int command) {
  var parity = vendor ^ (vendor >> 8);
  parity = (parity ^ (parity >> 4)) & 0xF;
  final b2 = parity | ((address & 0xF) << 4);
  final b3 = (address >> 4) & 0xFF;
  final b4 = command & 0xFF;
  return [vendor & 0xFF, (vendor >> 8) & 0xFF, b2, b3, b4, b2 ^ b3 ^ b4];
}

IrSignal kaseikyoSignal(
  int vendor,
  int address,
  int command, {
  int repeats = 0,
}) {
  final p = PatternBuilder()
    ..mark(8 * kaseikyoUnit)
    ..space(4 * kaseikyoUnit);
  _lsbFirst(
    p,
    kaseikyoBytes(vendor, address, command),
    bitMark: kaseikyoUnit,
    oneSpace: 3 * kaseikyoUnit,
    zeroSpace: kaseikyoUnit,
  );
  p.mark(kaseikyoUnit);
  final frame = IrSignal(kaseikyoFrequency, p.build());
  return _repeated(frame, repeats, periodUs: kaseikyoPeriodUs);
}

// ---------------------------------------------------------------- JVC

/// JVC timings (Arduino-IRremote `ir_JVC.hpp`, unit 526 us): a 16-unit
/// header mark and 8-unit space on the first frame only, 1 or 3 unit
/// spaces, least significant bit first, repeats 45 units after the stop
/// bit.
const jvcUnit = 526;

IrSignal jvcSignal(int address, int command, {int repeats = 0}) {
  IrSignal frame({required bool header}) {
    final p = PatternBuilder();
    if (header) {
      p
        ..mark(16 * jvcUnit)
        ..space(8 * jvcUnit);
    }
    _lsbFirst(
      p,
      [address & 0xFF, command & 0xFF],
      bitMark: jvcUnit,
      oneSpace: 3 * jvcUnit,
      zeroSpace: jvcUnit,
    );
    p.mark(jvcUnit);
    return IrSignal(necFrequency, p.build());
  }

  return _repeated(
    frame(header: true),
    repeats,
    again: frame(header: false),
    gapUs: 45 * jvcUnit,
  );
}

// ---------------------------------------------------------------- Pronto

/// One Pronto clock tick in microseconds: a carrier word of N is a period
/// of N ticks.
const prontoTickUs = 0.241246;

/// A Pronto hex code in the learned format (`0000 FREQ ONCE REPEAT
/// pairs...`, counts in carrier periods): the once sequence, then the
/// repeat sequence [repeats] times. A code with no once sequence sends its
/// repeat sequence once, and [repeats] more.
IrSignal prontoSignal(String hex, {int repeats = 0}) {
  final words = [
    for (final w in hex.trim().split(RegExp(r'\s+')))
      if (w.isNotEmpty) int.tryParse(w, radix: 16),
  ];
  Never bad(String why) => throw ApiError('invalid', 'not a Pronto code: $why');
  if (words.length < 6 || words.any((w) => w == null || w > 0xFFFF)) {
    bad('it is 4-digit hex words, 0000 FFFF NNNN NNNN and pairs');
  }
  final w = words.cast<int>();
  if (w[0] != 0) bad('only learned codes (starting 0000) are taken');
  if (w[1] == 0) bad('the carrier word is 0');
  final once = w[2];
  final again = w[3];
  if (w.length != 4 + 2 * (once + again) || once + again == 0) {
    bad('it says ${once + again} pairs but has ${(w.length - 4) / 2}');
  }
  final periodUs = w[1] * prontoTickUs;
  final frequency = (1000000 / periodUs).round();
  List<int> times(int from, int pairs) => [
    for (var i = 0; i < 2 * pairs; i++)
      (w[4 + from * 2 + i] * periodUs).round().clamp(1, irMaxPatternUs),
  ];
  final first = times(0, once);
  final repeat = times(once, again);
  final out = <int>[
    ...first,
    for (var i = 0; i < (first.isEmpty ? 1 : 0) + repeats; i++) ...repeat,
  ];
  // Each sequence ends on its lead-out space; the last one is the idle
  // line.
  if (out.length.isEven) out.removeLast();
  final signal = IrSignal(frequency, out);
  checkLimits(signal);
  return signal;
}
