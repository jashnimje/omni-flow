import '../../api/engine_calls.dart' show BoardGpio;
import 'pin_parts.dart';

/// What a header pin carries.
enum HeaderUse { gpio, fiveVolt, threeVolt, ground, other }

/// One pin of a board's header: its place, what is printed by it, and the
/// GPIO it is when it is one.
class HeaderPin {
  const HeaderPin(this.number, this.label, {this.gpio, this.use});

  /// A gap in the header row (the Uno's space between its two headers).
  const HeaderPin.gap() : number = 0, label = '', gpio = null, use = null;

  /// The pin's number on its header, counted from the top as drawn.
  final int number;

  /// What the board's pinout calls it: "GP15", "IO27", "D5", "5V".
  final String label;
  final int? gpio;
  final HeaderUse? use;

  bool get isGap => number == 0;

  HeaderUse get kind =>
      use ?? (gpio != null ? HeaderUse.gpio : HeaderUse.other);
}

/// How the wiring text names a pin: by the board's pin number (the Pico
/// W's 1 to 40), by header side and place (an ESP32 dev board's), or by
/// what is printed next to it (an Uno's).
enum PinNaming { numbered, sides, printed }

/// One side of a header pin.
enum HeaderSide { left, right }

/// A board's headers as seen from above with the USB socket where
/// [usbAtTop] says, each [left] and [right] row from the top down, and the
/// GPIOs to use first for each kind of part.
class BoardMap {
  const BoardMap({
    required this.id,
    required this.name,
    required this.logicVolts,
    required this.left,
    required this.right,
    required this.naming,
    required this.source,
    required this.usbAtTop,
    required this.digital,
    required this.analog,
    this.avoid = const {},
    this.servo,
  });

  final String id;
  final String name;

  /// The level the GPIOs work at: 3.3 or 5.
  final double logicVolts;
  final List<HeaderPin> left;
  final List<HeaderPin> right;
  final PinNaming naming;

  /// Where the map was checked.
  final String source;
  final bool usbAtTop;

  /// The GPIOs to suggest first for a digital part, best first: away from
  /// boot, serial and bus pins.
  final List<int> digital;
  final List<int> analog;
  final List<int>? servo;

  /// GPIOs never suggested even when the board offers them: flash, USB,
  /// serial and boot pins and the on-board LED.
  final Set<int> avoid;

  bool get is3v3 => logicVolts < 5;

  Iterable<(HeaderSide, HeaderPin)> get pins sync* {
    for (final p in left) {
      if (!p.isGap) yield (HeaderSide.left, p);
    }
    for (final p in right) {
      if (!p.isGap) yield (HeaderSide.right, p);
    }
  }

  (HeaderSide, HeaderPin)? pinForGpio(int gpio) =>
      pins.where((p) => p.$2.gpio == gpio).firstOrNull;

  /// The GPIOs on the headers, in header order.
  List<int> get gpios => [
    for (final (_, p) in pins)
      if (p.gpio != null) p.gpio!,
  ];

  /// The pin that powers a part: 5 V, or the logic voltage.
  (HeaderSide, HeaderPin)? powerPin(PartPower power) {
    final use = switch (power) {
      PartPower.none => null,
      PartPower.fiveVolt => HeaderUse.fiveVolt,
      PartPower.logic => is3v3 ? HeaderUse.threeVolt : HeaderUse.fiveVolt,
    };
    if (use == null) return null;
    return pins.where((p) => p.$2.kind == use).firstOrNull;
  }

  /// The ground pin nearest [near] on the drawing.
  (HeaderSide, HeaderPin) groundNear((HeaderSide, HeaderPin) near) {
    final grounds = pins.where((p) => p.$2.kind == HeaderUse.ground).toList();
    int row((HeaderSide, HeaderPin) p) =>
        (p.$1 == HeaderSide.left ? left : right).indexOf(p.$2);
    int distance((HeaderSide, HeaderPin) g) =>
        (row(g) - row(near)).abs() + (g.$1 == near.$1 ? 0 : 100);
    grounds.sort((a, b) => distance(a).compareTo(distance(b)));
    return grounds.first;
  }

  /// "pin 40 (VBUS 5V)", "left pin 19 (5V)", "5V": where a wire goes, in
  /// the board's own words. [named] adds what the pin is for ground pins
  /// too, when the wire's own end does not already say GND.
  String place((HeaderSide, HeaderPin) at, {bool named = true}) {
    final (side, pin) = at;
    final what = pin.kind == HeaderUse.ground && !named ? null : pin.label;
    return switch (naming) {
      PinNaming.numbered =>
        what == null ? 'pin ${pin.number}' : 'pin ${pin.number} ($what)',
      PinNaming.sides =>
        what == null
            ? '${side.name} pin ${pin.number}'
            : '${side.name} pin ${pin.number} ($what)',
      PinNaming.printed => pin.label,
    };
  }

  /// What a person calls GPIO [gpio] on this board: "GP15", "IO27", "D5".
  String gpioLabel(int gpio) => pinForGpio(gpio)?.$2.label ?? 'GPIO $gpio';
}

/// The map for the board type a describe reports, or null for a board
/// this app has no drawing of.
BoardMap? boardMapFor(String? board) => switch (board) {
  'pico_w' || 'picow' || 'rp2040' => picoW,
  'esp32' => esp32DevKitC,
  'esp32s3' || 'esp32-s3' => esp32S3DevKitC1,
  'esp8266' => nodeMcu,
  'uno' => arduinoUno,
  _ => null,
};

const _g = HeaderUse.ground;

HeaderPin _gp(int number, int gpio, [String? label]) =>
    HeaderPin(number, label ?? 'GP$gpio', gpio: gpio);

/// Raspberry Pi Pico W, USB at the top: pins 1 to 20 down the left, 40 to
/// 21 down the right. GP23, 24, 25 and 29 belong to the radio and are not
/// on the headers.
final picoW = BoardMap(
  id: 'pico_w',
  name: 'Pico W',
  logicVolts: 3.3,
  naming: PinNaming.numbered,
  usbAtTop: true,
  source:
      'Raspberry Pi Pico W datasheet and pinout diagram (raspberrypi.com, '
      'documentation/microcontrollers/images/picow-pinout.svg)',
  left: [
    _gp(1, 0),
    _gp(2, 1),
    const HeaderPin(3, 'GND', use: _g),
    _gp(4, 2),
    _gp(5, 3),
    _gp(6, 4),
    _gp(7, 5),
    const HeaderPin(8, 'GND', use: _g),
    _gp(9, 6),
    _gp(10, 7),
    _gp(11, 8),
    _gp(12, 9),
    const HeaderPin(13, 'GND', use: _g),
    _gp(14, 10),
    _gp(15, 11),
    _gp(16, 12),
    _gp(17, 13),
    const HeaderPin(18, 'GND', use: _g),
    _gp(19, 14),
    _gp(20, 15),
  ],
  right: [
    const HeaderPin(40, 'VBUS 5V', use: HeaderUse.fiveVolt),
    const HeaderPin(39, 'VSYS'),
    const HeaderPin(38, 'GND', use: _g),
    const HeaderPin(37, '3V3_EN'),
    const HeaderPin(36, '3V3', use: HeaderUse.threeVolt),
    const HeaderPin(35, 'ADC_VREF'),
    _gp(34, 28),
    const HeaderPin(33, 'AGND', use: _g),
    _gp(32, 27),
    _gp(31, 26),
    const HeaderPin(30, 'RUN'),
    _gp(29, 22),
    const HeaderPin(28, 'GND', use: _g),
    _gp(27, 21),
    _gp(26, 20),
    _gp(25, 19),
    _gp(24, 18),
    const HeaderPin(23, 'GND', use: _g),
    _gp(22, 17),
    _gp(21, 16),
  ],
  // The firmware's SPI (16, 18, 19) and I2C (4, 5) pins come last, so an
  // NFC reader can still be added later.
  digital: [
    15,
    14,
    13,
    12,
    11,
    10,
    22,
    21,
    20,
    9,
    8,
    7,
    6,
    3,
    2,
    17,
    0,
    1,
    16,
    18,
    19,
    4,
    5,
  ],
  analog: [26, 27, 28],
);

HeaderPin _io(int number, int gpio) => HeaderPin(number, 'IO$gpio', gpio: gpio);

/// Espressif ESP32-DevKitC V4, USB at the bottom: J2 on the left and J3
/// on the right, each 1 to 19 from the top.
final esp32DevKitC = BoardMap(
  id: 'esp32',
  name: 'ESP32 DevKitC',
  logicVolts: 3.3,
  naming: PinNaming.sides,
  usbAtTop: false,
  source:
      'Espressif ESP32-DevKitC V4 user guide, header blocks J2 and J3 '
      '(docs.espressif.com, esp-dev-kits/esp32/esp32-devkitc)',
  left: [
    const HeaderPin(1, '3V3', use: HeaderUse.threeVolt),
    const HeaderPin(2, 'EN'),
    const HeaderPin(3, 'VP', gpio: 36),
    const HeaderPin(4, 'VN', gpio: 39),
    _io(5, 34),
    _io(6, 35),
    _io(7, 32),
    _io(8, 33),
    _io(9, 25),
    _io(10, 26),
    _io(11, 27),
    _io(12, 14),
    _io(13, 12),
    const HeaderPin(14, 'GND', use: _g),
    _io(15, 13),
    const HeaderPin(16, 'D2', gpio: 9),
    const HeaderPin(17, 'D3', gpio: 10),
    const HeaderPin(18, 'CMD', gpio: 11),
    const HeaderPin(19, '5V', use: HeaderUse.fiveVolt),
  ],
  right: [
    const HeaderPin(1, 'GND', use: _g),
    _io(2, 23),
    _io(3, 22),
    const HeaderPin(4, 'TX', gpio: 1),
    const HeaderPin(5, 'RX', gpio: 3),
    _io(6, 21),
    const HeaderPin(7, 'GND', use: _g),
    _io(8, 19),
    _io(9, 18),
    _io(10, 5),
    _io(11, 17),
    _io(12, 16),
    _io(13, 4),
    _io(14, 0),
    _io(15, 2),
    _io(16, 15),
    const HeaderPin(17, 'D1', gpio: 8),
    const HeaderPin(18, 'D0', gpio: 7),
    const HeaderPin(19, 'CLK', gpio: 6),
  ],
  // 0, 2, 5, 12 and 15 set how it boots, 6 to 11 are the flash and 1 and
  // 3 the USB serial port. The SPI and I2C pins (18, 19, 21, 22, 23) come
  // late, for an NFC reader.
  avoid: {0, 1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 15},
  digital: [
    27,
    26,
    25,
    33,
    32,
    14,
    13,
    4,
    16,
    17,
    34,
    35,
    36,
    39,
    23,
    22,
    21,
    19,
    18,
  ],
  // Only ADC1 reads while Wi-Fi is on.
  analog: [34, 35, 32, 33, 36, 39],
);

HeaderPin _s3(int number, int gpio) => HeaderPin(number, '$gpio', gpio: gpio);

/// Espressif ESP32-S3-DevKitC-1 v1.1, USB at the bottom: J1 on the left and
/// J3 on the right, each 1 to 22 from the top.
final esp32S3DevKitC1 = BoardMap(
  id: 'esp32s3',
  name: 'ESP32-S3 DevKitC-1',
  logicVolts: 3.3,
  naming: PinNaming.sides,
  usbAtTop: false,
  source:
      'Espressif ESP32-S3-DevKitC-1 v1.1 user guide, header blocks J1 and J3 '
      '(docs.espressif.com, esp-dev-kits/esp32s3/esp32-s3-devkitc-1)',
  left: [
    const HeaderPin(1, '3V3', use: HeaderUse.threeVolt),
    const HeaderPin(2, '3V3', use: HeaderUse.threeVolt),
    const HeaderPin(3, 'RST'),
    _s3(4, 4),
    _s3(5, 5),
    _s3(6, 6),
    _s3(7, 7),
    _s3(8, 15),
    _s3(9, 16),
    _s3(10, 17),
    _s3(11, 18),
    _s3(12, 8),
    _s3(13, 3),
    _s3(14, 46),
    _s3(15, 9),
    _s3(16, 10),
    _s3(17, 11),
    _s3(18, 12),
    _s3(19, 13),
    _s3(20, 14),
    const HeaderPin(21, '5V', use: HeaderUse.fiveVolt),
    const HeaderPin(22, 'G', use: _g),
  ],
  right: [
    const HeaderPin(1, 'G', use: _g),
    const HeaderPin(2, 'TX', gpio: 43),
    const HeaderPin(3, 'RX', gpio: 44),
    _s3(4, 1),
    _s3(5, 2),
    _s3(6, 42),
    _s3(7, 41),
    _s3(8, 40),
    _s3(9, 39),
    _s3(10, 38),
    _s3(11, 37),
    _s3(12, 36),
    _s3(13, 35),
    _s3(14, 0),
    _s3(15, 45),
    _s3(16, 48),
    _s3(17, 47),
    _s3(18, 21),
    _s3(19, 20),
    _s3(20, 19),
    const HeaderPin(21, 'G', use: _g),
    const HeaderPin(22, 'G', use: _g),
  ],
  // 0, 3, 45 and 46 set how it boots, 19 and 20 are USB, 35 to 37 the
  // octal flash and PSRAM, 38 the RGB LED and 43 and 44 the serial port.
  // The engine takes GPIOs up to 39, so 40 to 48 are not suggested.
  avoid: {0, 3, 19, 20, 35, 36, 37, 38, 43, 44, 45, 46},
  digital: [4, 5, 6, 7, 15, 16, 17, 18, 8, 9, 10, 11, 12, 13, 14, 1, 2, 21, 39],
  analog: [4, 5, 6, 7, 1, 2, 8, 9, 10],
);

/// NodeMCU DevKit 1.0 (ESP8266), USB at the bottom: 15 pins a side, A0
/// and D0 at the top.
final nodeMcu = BoardMap(
  id: 'esp8266',
  name: 'ESP8266 NodeMCU',
  logicVolts: 3.3,
  naming: PinNaming.sides,
  usbAtTop: false,
  source:
      'NodeMCU DevKit 1.0 pin map (github.com/nodemcu/nodemcu-devkit-v1.0, '
      'Documents/NODEMCU_DEVKIT_V1.0_PINMAP.png)',
  left: [
    // The firmware reads A0 as GPIO 17.
    const HeaderPin(1, 'A0', gpio: 17),
    const HeaderPin(2, 'RSV'),
    const HeaderPin(3, 'RSV'),
    const HeaderPin(4, 'SD3', gpio: 10),
    const HeaderPin(5, 'SD2', gpio: 9),
    const HeaderPin(6, 'SD1', gpio: 8),
    const HeaderPin(7, 'CMD', gpio: 11),
    const HeaderPin(8, 'SD0', gpio: 7),
    const HeaderPin(9, 'CLK', gpio: 6),
    const HeaderPin(10, 'GND', use: _g),
    const HeaderPin(11, '3V3', use: HeaderUse.threeVolt),
    const HeaderPin(12, 'EN'),
    const HeaderPin(13, 'RST'),
    const HeaderPin(14, 'GND', use: _g),
    const HeaderPin(15, 'Vin 5V', use: HeaderUse.fiveVolt),
  ],
  right: [
    const HeaderPin(1, 'D0', gpio: 16),
    const HeaderPin(2, 'D1', gpio: 5),
    const HeaderPin(3, 'D2', gpio: 4),
    const HeaderPin(4, 'D3', gpio: 0),
    const HeaderPin(5, 'D4', gpio: 2),
    const HeaderPin(6, '3V3', use: HeaderUse.threeVolt),
    const HeaderPin(7, 'GND', use: _g),
    const HeaderPin(8, 'D5', gpio: 14),
    const HeaderPin(9, 'D6', gpio: 12),
    const HeaderPin(10, 'D7', gpio: 13),
    const HeaderPin(11, 'D8', gpio: 15),
    const HeaderPin(12, 'RX', gpio: 3),
    const HeaderPin(13, 'TX', gpio: 1),
    const HeaderPin(14, 'GND', use: _g),
    const HeaderPin(15, '3V3', use: HeaderUse.threeVolt),
  ],
  // D3 (0), D4 (2) and D8 (15) set how it boots, 6 to 11 are the flash
  // and 1 and 3 the USB serial port.
  avoid: {0, 1, 2, 3, 6, 7, 8, 9, 10, 11, 15},
  digital: [14, 12, 13, 5, 4, 16],
  analog: [17],
);

HeaderPin _d(int number, int pin) => HeaderPin(number, 'pin $pin', gpio: pin);

HeaderPin _a(int number, int n) => HeaderPin(number, 'A$n', gpio: 14 + n);

/// Arduino Uno R3 seen from above as on its official pinout, USB at the
/// top: the power and analog headers down the left, the two digital
/// headers down the right.
final arduinoUno = BoardMap(
  id: 'uno',
  name: 'Arduino Uno',
  logicVolts: 5,
  naming: PinNaming.printed,
  usbAtTop: true,
  source:
      'Arduino Uno Rev3 full pinout, A000066 (docs.arduino.cc, '
      'resources/pinouts/A000066-full-pinout.pdf)',
  left: [
    const HeaderPin(1, 'NC'),
    const HeaderPin(2, 'IOREF'),
    const HeaderPin(3, 'RESET'),
    const HeaderPin(4, '3.3V', use: HeaderUse.threeVolt),
    const HeaderPin(5, '5V', use: HeaderUse.fiveVolt),
    const HeaderPin(6, 'GND', use: _g),
    const HeaderPin(7, 'GND', use: _g),
    const HeaderPin(8, 'VIN'),
    const HeaderPin.gap(),
    _a(9, 0),
    _a(10, 1),
    _a(11, 2),
    _a(12, 3),
    _a(13, 4),
    _a(14, 5),
  ],
  right: [
    const HeaderPin(1, 'SCL', gpio: 19),
    const HeaderPin(2, 'SDA', gpio: 18),
    const HeaderPin(3, 'AREF'),
    const HeaderPin(4, 'GND', use: _g),
    _d(5, 13),
    _d(6, 12),
    _d(7, 11),
    _d(8, 10),
    _d(9, 9),
    _d(10, 8),
    const HeaderPin.gap(),
    _d(11, 7),
    _d(12, 6),
    _d(13, 5),
    _d(14, 4),
    _d(15, 3),
    _d(16, 2),
    _d(17, 1),
    _d(18, 0),
  ],
  // 0 and 1 are the USB serial port and 13 has the on-board LED.
  avoid: {0, 1, 13},
  digital: [2, 4, 7, 8, 12, 3, 5, 6, 9, 10, 11],
  analog: [14, 15, 16, 17, 18, 19],
  // The Servo library takes Timer1, so 9 and 10 offer no servo.
  servo: [5, 6, 3, 2, 4, 7, 8, 11, 12],
);

/// The free, safe pin to suggest for [part] on [map]: one the board offers
/// for the part's job ([gpios] from its describe, every header GPIO when it
/// did not answer), not used by another pin, not a boot pin and not one
/// the map avoids, the map's preferred order first. Null when none is left.
int? suggestPin({
  required BoardMap? map,
  required PinPart part,
  required List<BoardGpio> gpios,
  Set<int> used = const {},
  Set<int> boot = const {},
}) {
  final needed = part.capability;
  // Firmware that names no pull-ups takes any input for in_pullup.
  final pullups = gpios.any((g) => g.caps.contains('pullup'));
  final want = needed == 'pullup' && !pullups ? 'in' : needed;
  final offered = {
    for (final g in gpios)
      if (g.caps.contains(want)) g.pin,
  };
  bool fits(int pin) =>
      (gpios.isEmpty
          ? (map?.gpios.contains(pin) ?? false)
          : offered.contains(pin)) &&
      !used.contains(pin) &&
      !boot.contains(pin) &&
      !(map?.avoid.contains(pin) ?? false);
  final preferred = switch (part) {
    PinPart.light => map?.analog,
    PinPart.servo => map?.servo ?? map?.digital,
    _ => map?.digital,
  };
  final rest = gpios.isEmpty
      ? (map?.gpios ?? const <int>[])
      : [for (final g in gpios) g.pin];
  for (final pin in [...?preferred, ...rest]) {
    if (fits(pin)) return pin;
  }
  return null;
}

/// The wiring of [part] on [map] with its signal on GPIO [gpio], one line
/// per wire: "PIR VCC -> pin 40 (VBUS 5V)", "GND -> pin 38", "OUT -> pin
/// 20 (GP15)". The ground is the one nearest the power pin when the part
/// takes power, else the one nearest the signal, so the wires sit together.
List<String> wiringLines(BoardMap map, PinPart part, int gpio) {
  final signal = map.pinForGpio(gpio);
  final power = map.powerPin(part.power);
  final ground = map.groundNear(power ?? signal ?? map.pins.first);
  final lines = <String>[];
  for (final (i, w) in part.wires.indexed) {
    final end = i == 0 ? '${part.wireName} ${w.end}' : w.end;
    final at = switch (w.to) {
      BoardEnd.power => power == null ? null : map.place(power),
      BoardEnd.ground => map.place(ground, named: w.end != 'GND'),
      BoardEnd.signal => signal == null ? 'GPIO $gpio' : map.place(signal),
    };
    if (at != null) lines.add('$end -> $at');
  }
  return lines;
}

/// The header pins to light up in the picture for [part] on GPIO [gpio].
({HeaderPin? power, HeaderPin ground, HeaderPin? signal}) wiringPins(
  BoardMap map,
  PinPart part,
  int gpio,
) {
  final signal = map.pinForGpio(gpio);
  final power = map.powerPin(part.power);
  return (
    power: power?.$2,
    ground: map.groundNear(power ?? signal ?? map.pins.first).$2,
    signal: signal?.$2,
  );
}

/// What to know about the voltages of [part] on [map], each line with
/// whether it is a warning. A PIR's output is 3.3 V, so it needs none.
List<({bool warn, String text})> voltageNotes(BoardMap map, PinPart part) => [
  if (part == PinPart.relay && map.is3v3)
    (
      warn: true,
      text:
          'This board\'s pins give 3.3 V. Most 5 V relay boards still switch '
          'from that. If yours does not click, use a relay board made for '
          '3.3 V.',
    ),
  if (part == PinPart.light && map.is3v3)
    (
      warn: true,
      text:
          'Use the 3.3 V pin, not 5 V. More than 3.3 V on an analog pin can '
          'damage this board.',
    ),
  if (part == PinPart.servo)
    (
      warn: false,
      text:
          'A small servo runs from the 5 V pin. A bigger one needs its own 5 V '
          'supply, with its ground joined to the board\'s.',
    ),
  if (map.id == 'pico_w' && part.power == PartPower.fiveVolt)
    (warn: false, text: 'VBUS gives 5 V while the Pico W is powered over USB.'),
];

/// The wiring of [part] with its signal on GPIO [gpio] for a board with no
/// map: each wire to the kind of pin it needs.
List<String> genericWiringLines(PinPart part, int gpio) => [
  for (final (i, w) in part.wires.indexed)
    '${i == 0 ? '${part.wireName} ${w.end}' : w.end} -> ${switch (w.to) {
      BoardEnd.power => part.power == PartPower.logic ? 'a 3.3V pin' : 'a 5V pin',
      BoardEnd.ground => 'a GND pin',
      BoardEnd.signal => 'GPIO $gpio',
    }}',
];

/// Espressif ESP32-C3-DevKitM-1, USB at the bottom: J1 on the left and J3
/// on the right, each 1 to 15 from the top. GPIO 11 (the flash supply) and
/// 12 to 17 (the flash) are not on the headers.
final esp32C3DevKitM1 = BoardMap(
  id: 'esp32c3',
  name: 'ESP32-C3 DevKitM-1',
  logicVolts: 3.3,
  naming: PinNaming.sides,
  usbAtTop: false,
  source:
      'Espressif ESP32-C3-DevKitM-1 user guide, header blocks J1 and J3 and '
      'pin layout (docs.espressif.com, esp-dev-kits/esp32c3/esp32-c3-devkitm-1)',
  left: [
    const HeaderPin(1, 'GND', use: _g),
    const HeaderPin(2, '3V3', use: HeaderUse.threeVolt),
    const HeaderPin(3, '3V3', use: HeaderUse.threeVolt),
    _io(4, 2),
    _io(5, 3),
    const HeaderPin(6, 'GND', use: _g),
    const HeaderPin(7, 'RST'),
    const HeaderPin(8, 'GND', use: _g),
    _io(9, 0),
    _io(10, 1),
    _io(11, 10),
    const HeaderPin(12, 'GND', use: _g),
    const HeaderPin(13, '5V', use: HeaderUse.fiveVolt),
    const HeaderPin(14, '5V', use: HeaderUse.fiveVolt),
    const HeaderPin(15, 'GND', use: _g),
  ],
  right: [
    const HeaderPin(1, 'GND', use: _g),
    const HeaderPin(2, 'TX', gpio: 21),
    const HeaderPin(3, 'RX', gpio: 20),
    const HeaderPin(4, 'GND', use: _g),
    _io(5, 9),
    _io(6, 8),
    const HeaderPin(7, 'GND', use: _g),
    _io(8, 7),
    _io(9, 6),
    _io(10, 5),
    _io(11, 4),
    const HeaderPin(12, 'GND', use: _g),
    _io(13, 18),
    _io(14, 19),
    const HeaderPin(15, 'GND', use: _g),
  ],
  // 2, 8 and 9 set how it boots (8 also drives the RGB LED), 12 to 17 are
  // the flash, 18 and 19 the chip's own USB and 20 and 21 the serial port.
  avoid: {2, 8, 9, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21},
  // The ADC pins come last, so they stay free for an analog part.
  digital: [10, 7, 6, 5, 4, 3, 1, 0],
  // ADC1 is GPIO 0 to 4. GPIO 5 is on ADC2, which Wi-Fi shares, and 2 is a
  // boot pin.
  analog: [4, 3, 0, 1],
);

/// LOLIN (WEMOS) D1 mini (ESP8266), USB at the bottom: 8 pins a side, RST
/// and TX at the top.
final d1Mini = BoardMap(
  id: 'd1_mini',
  name: 'D1 mini',
  logicVolts: 3.3,
  naming: PinNaming.sides,
  usbAtTop: false,
  source:
      'LOLIN D1 mini pin table and V4.0.0 pinout (wemos.cc, en/latest/d1/'
      'd1_mini.html and d1_mini_3.1.0.html)',
  left: [
    const HeaderPin(1, 'RST'),
    // The firmware reads A0 as GPIO 17. It takes up to 3.2 V.
    const HeaderPin(2, 'A0', gpio: 17),
    const HeaderPin(3, 'D0', gpio: 16),
    const HeaderPin(4, 'D5', gpio: 14),
    const HeaderPin(5, 'D6', gpio: 12),
    const HeaderPin(6, 'D7', gpio: 13),
    const HeaderPin(7, 'D8', gpio: 15),
    const HeaderPin(8, '3V3', use: HeaderUse.threeVolt),
  ],
  right: [
    const HeaderPin(1, 'TX', gpio: 1),
    const HeaderPin(2, 'RX', gpio: 3),
    const HeaderPin(3, 'D1', gpio: 5),
    const HeaderPin(4, 'D2', gpio: 4),
    const HeaderPin(5, 'D3', gpio: 0),
    const HeaderPin(6, 'D4', gpio: 2),
    const HeaderPin(7, 'GND', use: _g),
    const HeaderPin(8, '5V', use: HeaderUse.fiveVolt),
  ],
  // D3 (0), D4 (2, also the on-board LED) and D8 (15) set how it boots,
  // TX (1) and RX (3) are the USB serial port and 6 to 11, not on the
  // headers, are the flash.
  avoid: {0, 1, 2, 3, 6, 7, 8, 9, 10, 11, 15},
  digital: [14, 12, 13, 5, 4, 16],
  analog: [17],
);

/// Arduino Nano (ATmega328P) seen from above as on its official pinout,
/// USB at the top: D13, power and the analog pins down the left, D12 to D0
/// down the right.
final arduinoNano = BoardMap(
  id: 'nano',
  name: 'Arduino Nano',
  logicVolts: 5,
  naming: PinNaming.printed,
  usbAtTop: true,
  source:
      'Arduino Nano full pinout, A000005 (docs.arduino.cc, '
      'resources/pinouts/A000005-full-pinout.pdf)',
  left: [
    _d(1, 13),
    const HeaderPin(2, '+3V3', use: HeaderUse.threeVolt),
    const HeaderPin(3, 'AREF'),
    _a(4, 0),
    _a(5, 1),
    _a(6, 2),
    _a(7, 3),
    _a(8, 4),
    _a(9, 5),
    // A6 and A7 read analog only. They have no digital pin number, so they
    // take the next two after A5: 20 and 21.
    _a(10, 6),
    _a(11, 7),
    const HeaderPin(12, '+5V', use: HeaderUse.fiveVolt),
    const HeaderPin(13, 'RESET'),
    const HeaderPin(14, 'GND', use: _g),
    const HeaderPin(15, 'VIN'),
  ],
  right: [
    _d(1, 12),
    _d(2, 11),
    _d(3, 10),
    _d(4, 9),
    _d(5, 8),
    _d(6, 7),
    _d(7, 6),
    _d(8, 5),
    _d(9, 4),
    _d(10, 3),
    _d(11, 2),
    const HeaderPin(12, 'GND', use: _g),
    const HeaderPin(13, 'RESET'),
    _d(14, 0),
    _d(15, 1),
  ],
  // 0 and 1 are the USB serial port and 13 has the on-board LED.
  avoid: {0, 1, 13},
  digital: [2, 4, 7, 8, 12, 3, 5, 6, 9, 10, 11],
  // A4 and A5 (18, 19) are the I2C pins, so they come last.
  analog: [14, 15, 16, 17, 20, 21, 18, 19],
  // The Servo library takes Timer1, so 9 and 10 offer no servo.
  servo: [5, 6, 3, 2, 4, 7, 8, 11, 12],
);

/// Raspberry Pi Pico 2 W: the Pico W's 40 pins, pin for pin, with the same
/// GP23, 24, 25 and 29 kept for the radio. What differs is the chip: an
/// RP2350 with 520 kB of RAM and 4 MB of flash in place of the RP2040.
final pico2W = BoardMap(
  id: 'pico2_w',
  name: 'Pico 2 W',
  logicVolts: 3.3,
  naming: PinNaming.numbered,
  usbAtTop: true,
  source:
      'Raspberry Pi Pico 2 W datasheet and pinout diagram (raspberrypi.com, '
      'documentation/microcontrollers/images/pico2w-pinout.svg)',
  left: picoW.left,
  right: picoW.right,
  digital: picoW.digital,
  analog: picoW.analog,
);
