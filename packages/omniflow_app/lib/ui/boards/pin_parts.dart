import 'package:flutter/widgets.dart';
import 'package:material_symbols_icons/symbols.dart';

/// What a part needs from the board besides its signal pin: 5 V, the
/// board's own logic voltage (3.3 V, or 5 V on an Uno), or nothing.
enum PartPower { none, fiveVolt, logic }

/// Where one wire of a part goes on the board.
enum BoardEnd { power, ground, signal }

/// One wire of a part: the end on the part ("VCC", "Long leg") and where it
/// goes on the board.
typedef PartWire = ({String end, BoardEnd to});

/// The parts the add pin flow knows, each with how it is set up: the pin
/// mode, whether it reads on when the pin is low, how often the board
/// checks it, the `kind` the engine words its events by, and how it is
/// wired. [other] is the generic form for anything else.
enum PinPart {
  motion(
    label: 'Motion sensor',
    detail: 'A PIR sensor, on when someone moves',
    icon: Symbols.motion_sensor_active_rounded,
    defaultName: 'Motion',
    mode: 'in',
    kind: 'motion',
    // The output stays high for seconds, so a slower look is enough.
    watchMs: 100,
    power: PartPower.fiveVolt,
    wireName: 'PIR',
    wires: [
      (end: 'VCC', to: BoardEnd.power),
      (end: 'GND', to: BoardEnd.ground),
      (end: 'OUT', to: BoardEnd.signal),
    ],
  ),
  button(
    label: 'Button',
    detail: 'A push button or a switch',
    icon: Symbols.radio_button_checked_rounded,
    defaultName: 'Button',
    mode: 'in_pullup',
    kind: 'button',
    // Short enough to catch a quick press, long enough that a bouncing
    // contact is read once.
    watchMs: 30,
    wireName: 'Button',
    wires: [
      (end: 'one leg', to: BoardEnd.signal),
      (end: 'Other leg', to: BoardEnd.ground),
    ],
  ),
  contact(
    label: 'Door or window sensor',
    detail: 'A reed switch and its magnet',
    icon: Symbols.sensor_door_rounded,
    defaultName: 'Door',
    mode: 'in_pullup',
    kind: 'contact',
    watchMs: 100,
    wireName: 'Reed switch',
    wires: [
      (end: 'one wire', to: BoardEnd.signal),
      (end: 'Other wire', to: BoardEnd.ground),
    ],
  ),
  relay(
    label: 'Relay',
    detail: 'Switches a lamp, fan or pump',
    icon: Symbols.electric_bolt_rounded,
    defaultName: 'Relay',
    mode: 'out',
    kind: 'relay',
    power: PartPower.fiveVolt,
    wireName: 'Relay',
    wires: [
      (end: 'VCC', to: BoardEnd.power),
      (end: 'GND', to: BoardEnd.ground),
      (end: 'IN', to: BoardEnd.signal),
    ],
  ),
  buzzer(
    label: 'Buzzer',
    detail: 'An active buzzer that beeps',
    icon: Symbols.campaign_rounded,
    defaultName: 'Buzzer',
    mode: 'out',
    kind: 'buzzer',
    wireName: 'Buzzer',
    wires: [(end: '+', to: BoardEnd.signal), (end: '-', to: BoardEnd.ground)],
  ),
  led(
    label: 'LED',
    detail: 'A single light',
    icon: Symbols.lightbulb_rounded,
    defaultName: 'LED',
    mode: 'out',
    kind: 'led',
    wireName: 'LED',
    wires: [
      (end: 'long leg, through a 220 ohm resistor', to: BoardEnd.signal),
      (end: 'Short leg', to: BoardEnd.ground),
    ],
  ),
  servo(
    label: 'Servo',
    detail: 'Turns to an angle',
    icon: Symbols.rotate_right_rounded,
    defaultName: 'Servo',
    mode: 'servo',
    kind: 'servo',
    power: PartPower.fiveVolt,
    wireName: 'Servo',
    wires: [
      (end: 'red wire', to: BoardEnd.power),
      (end: 'Brown wire', to: BoardEnd.ground),
      (end: 'Orange wire', to: BoardEnd.signal),
    ],
  ),
  light(
    label: 'Light sensor',
    detail: 'An LDR that reads how bright it is',
    icon: Symbols.light_mode_rounded,
    defaultName: 'Light level',
    mode: 'adc',
    kind: 'light',
    watchMs: 1000,
    watchDelta: 3,
    power: PartPower.logic,
    wireName: 'LDR',
    wires: [
      (end: 'one leg', to: BoardEnd.power),
      (end: 'Other leg', to: BoardEnd.signal),
      (end: '10k resistor from that leg', to: BoardEnd.ground),
    ],
  ),
  other(
    label: 'Other',
    detail: 'Pick the pin and its job yourself',
    icon: Symbols.more_horiz_rounded,
    defaultName: '',
    mode: 'out',
    wireName: '',
    wires: [],
  );

  const PinPart({
    required this.label,
    required this.detail,
    required this.icon,
    required this.defaultName,
    required this.mode,
    required this.wireName,
    required this.wires,
    this.kind,
    this.watchMs,
    this.watchDelta = 0,
    this.power = PartPower.none,
  });

  final String label;

  /// One line under the label in the picker.
  final String detail;
  final IconData icon;

  /// The name the pin gets unless the user types another.
  final String defaultName;

  /// The firmware pin mode.
  final String mode;

  /// The engine's pin kind, which words the part's events in automations.
  final String? kind;

  /// How often the board checks an input, in ms, and by how much an analog
  /// reading must move to count.
  final int? watchMs;
  final int watchDelta;
  final PartPower power;

  /// What the wiring text calls the part ("PIR").
  final String wireName;
  final List<PartWire> wires;

  bool get isInput => mode == 'in' || mode == 'in_pullup' || mode == 'adc';

  /// The `board.describe` capability the signal pin needs.
  String get capability => switch (mode) {
    'in_pullup' => 'pullup',
    final m => m,
  };

  /// The part a pin's kind names, for a pin saved by this flow.
  static PinPart? ofKind(String? kind) =>
      values.where((p) => p.kind != null && p.kind == kind).firstOrNull;

  /// What to do to see an input change on the test step.
  String get tryIt => switch (this) {
    motion => 'Wave a hand in front of it',
    button => 'Press the button',
    contact => 'Move the magnet away, then back',
    light => 'Cover it with your hand, then uncover it',
    servo => 'Move the slider and watch it turn',
    _ => 'Switch it on and off here',
  };

  /// What an input reads now, in plain words: "Motion seen", "Open".
  String reading(Object? value) => switch ((this, value)) {
    (motion, true) => 'Motion seen',
    (motion, false) => 'No motion',
    (button, true) => 'Pressed',
    (button, false) => 'Not pressed',
    (contact, true) => 'Closed',
    (contact, false) => 'Open',
    (light, final num v) => 'Light level ${v.round()}%',
    (_, true) => 'On',
    (_, false) => 'Off',
    _ => 'Waiting for the first reading',
  };

  /// Why the test step shows nothing after a minute.
  String get quietHint => switch (this) {
    motion =>
      'Nothing yet. A motion sensor needs about a minute to warm up after '
          'it gets power, so wait a little. If it still does not change, '
          'check the wires against the picture.',
    _ =>
      'Nothing has changed yet. Check the wires against the picture, and '
          'that the signal wire is on the pin it shows.',
  };
}
