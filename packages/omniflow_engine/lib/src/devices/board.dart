import '../manifest/capability.dart';
import '../manifest/driver_manifest.dart';
import '../manifest/driver_registry.dart';
import '../manifest/param_spec.dart';
import '../manifest/validation.dart';
import '../transports/udp_transport.dart' show TransportTimeoutException;
import 'channels.dart';
import 'device.dart';
import '../ir/ir_remote.dart' show irManifestFor, isIrRemote;
import 'esphome/esphome_manifest.dart' show esphomeManifestFor, isEsphomeDriver;
import 'wiz_pilot.dart' show isWizPilot, wizManifestFor;

/// What a board pin is used for, as the firmware names it.
enum PinMode {
  input('in'),
  inputPullup('in_pullup'),
  output('out'),
  pwm('pwm'),
  servo('servo'),
  adc('adc');

  const PinMode(this.wireName);

  final String wireName;

  static PinMode? fromWire(Object? name) =>
      values.where((m) => m.wireName == name).firstOrNull;

  bool get isInput => this == input || this == inputPullup || this == adc;
  bool get isDigitalInput => this == input || this == inputPullup;
}

/// One named pin from a board device's `pins` setting:
///
///     "door": {"pin": 0, "mode": "in_pullup", "watch": {"ms": 50}}
///
/// Inputs are watched by default (every 50 ms, or every second with a delta
/// of 2 for `adc`); `"watch": false` turns that off. A digital input reads
/// true when the pin is high, except `in_pullup`, which is active low (a
/// button to ground reads true while pressed) unless `"invert": false`.
/// An `out` pin with `"invert": true` is active low, for a relay module that
/// switches on at LOW: its state stays true for on, and the pin is driven to
/// the opposite level.
///
/// `"kind"` names the part wired to the pin, one of [boardPinKinds], so its
/// events read as that part's: a `motion` sensor's `pressed` is "motion
/// seen" and a `contact` (a reed switch) reports "closed" and "opened". A
/// pin with no kind, as every board set up before it, reads as a button.
class BoardPin {
  const BoardPin({
    required this.name,
    required this.pin,
    required this.mode,
    this.watchMs,
    this.watchDelta = 0,
    this.invert = false,
    this.kind,
  });

  final String name;
  final int pin;
  final PinMode mode;

  /// How often the board checks the pin, or null when it is not watched.
  final int? watchMs;
  final int watchDelta;
  final bool invert;

  /// The part wired to the pin, one of [boardPinKinds], or null.
  final String? kind;

  /// The device state value for a raw reading: a bool for a digital input or
  /// an output, the number itself for everything else.
  Object stateValue(num raw) => switch (mode) {
    PinMode.input ||
    PinMode.inputPullup ||
    PinMode.output => (raw != 0) != invert,
    _ => raw,
  };

  /// The level an output is driven to for the logical [on].
  int levelFor(bool on) => on != invert ? 1 : 0;

  CapabilitySpec get capability => switch (mode) {
    PinMode.output => CapabilitySpec(
      id: name,
      type: CapabilityType.toggle,
      label: name,
      params: CapabilityType.toggle.defaultParams,
      command: {'cmd': 'pin.write', 'pin': pin, 'value': '{{value}}'},
      stateJsonPath: '\$.$name',
      onOff: invert ? (levelFor(true), levelFor(false)) : null,
    ),
    PinMode.pwm || PinMode.servo => CapabilitySpec(
      id: name,
      type: CapabilityType.level,
      label: name,
      params: {
        'value': ParamSpec(
          type: ParamType.number,
          min: 0,
          max: mode == PinMode.pwm ? 100 : 180,
          unit: mode == PinMode.pwm ? '%' : 'deg',
        ),
      },
      command: {
        'cmd': mode == PinMode.pwm ? 'pwm.write' : 'servo.write',
        'pin': pin,
        'value': '{{value}}',
      },
      stateJsonPath: '\$.$name',
    ),
    _ => CapabilitySpec(
      id: name,
      type: CapabilityType.sensor,
      label: name,
      params: const {},
      command: null,
      stateJsonPath: '\$.$name',
    ),
  };

  /// The events this pin raises as `<name>.<event>`: a watched input
  /// `changed`, and a digital one also `pressed` when it turns true and
  /// `released` when it turns false.
  List<String> get eventKeys => [
    if (mode.isInput) '$name.changed',
    if (mode.isDigitalInput) ...['$name.pressed', '$name.released'],
  ];

  List<CapabilitySpec> get events => [
    for (final key in eventKeys)
      CapabilitySpec(
        id: key,
        type: CapabilityType.event,
        label: _eventLabel(key),
        params: const {},
        command: null,
      ),
  ];

  /// "button pressed", "motion seen", "front door opened".
  String _eventLabel(String key) {
    final event = key.substring(name.length + 1);
    final words = name.replaceAll('_', ' ');
    final subject = words.contains('motion') ? words : '$words motion';
    return switch ((kind, event)) {
      ('motion', 'pressed') => '$subject seen',
      ('motion', 'released') => '$subject stopped',
      ('contact', 'pressed') => '$words closed',
      ('contact', 'released') => '$words opened',
      _ => key.replaceAll('.', ' '),
    };
  }

  Map<String, Object?> toJson() => {
    'pin': pin,
    'mode': mode.wireName,
    if (mode.isInput)
      'watch': watchMs == null ? false : {'ms': watchMs, 'delta': watchDelta},
    if ((mode.isDigitalInput || mode == PinMode.output) &&
        invert != (mode == PinMode.inputPullup))
      'invert': invert,
    'kind': ?kind,
  };
}

/// The parts a pin's `kind` names: a PIR motion sensor, a button, a door or
/// window contact (reed switch), a relay, a buzzer, an LED, a servo and a
/// light sensor (an LDR on an analog pin).
const boardPinKinds = [
  'motion',
  'button',
  'contact',
  'relay',
  'buzzer',
  'led',
  'servo',
  'light',
];

final _pinName = RegExp(r'^[a-z][a-z0-9_]*$');

/// The GPIO numbers a kind of board has, for checking a `pins` setting
/// before anything is sent. What each pin can do is checked against the
/// board's describe ([pinsUnsupportedBy]).
class BoardGpio {
  const BoardGpio(this.ranges, {this.board, this.taken = const {}});

  /// The GPIO numbers, as inclusive ranges.
  final List<(int, int)> ranges;

  /// The board type, for the words of a refusal.
  final String? board;

  /// Pins the board has that its module keeps for itself, with what for.
  final Map<int, String> taken;

  /// Every board before the ESP32-S3: GPIO 0 to 39.
  static const legacy = BoardGpio([(0, 39)]);

  bool has(int pin) => ranges.any((r) => pin >= r.$1 && pin <= r.$2);

  /// Why [pin] cannot be used on this board, or null when it can.
  String? refusal(int pin) {
    if (!has(pin)) {
      final words = ranges.map((r) => '${r.$1} to ${r.$2}').join(' or ');
      return board == null
          ? 'must be a GPIO number $words'
          : 'must be a GPIO number the $board has: $words';
    }
    if (taken[pin] case final use?) {
      return 'GPIO $pin on the $board is $use, so it cannot be used: pick '
          'another pin';
    }
    return null;
  }
}

/// The GPIO numbers of the board types that differ from
/// [BoardGpio.legacy], by the name the firmware reports.
///
/// An ESP32-S3 N16R8 has GPIO 0 to 21 and 26 to 48. Its native USB port,
/// the flash, the octal PSRAM and UART0 hold some of them.
const boardGpios = {
  'esp32s3': BoardGpio(
    [(0, 21), (26, 48)],
    board: 'esp32s3',
    taken: {
      19: 'the native USB port (D-)',
      20: 'the native USB port (D+)',
      26: 'wired to the flash memory',
      27: 'wired to the flash memory',
      28: 'wired to the flash memory',
      29: 'wired to the flash memory',
      30: 'wired to the flash memory',
      31: 'wired to the flash memory',
      32: 'wired to the flash memory',
      33: 'wired to the PSRAM memory',
      34: 'wired to the PSRAM memory',
      35: 'wired to the PSRAM memory',
      36: 'wired to the PSRAM memory',
      37: 'wired to the PSRAM memory',
      43: 'the USB serial port (UART0 TX)',
      44: 'the USB serial port (UART0 RX)',
    },
  ),
};

/// The setting a board keeps its type in (`esp32`, `esp32s3`), from its
/// describe, so its pins are checked against the GPIOs it has.
const boardTypeSetting = 'board';

/// The GPIOs of a board: its type's entry in [boardGpios], else
/// [BoardGpio.legacy]. A describe that lists a pin above the top of that
/// range raises the top to it, for a board newer than the table.
BoardGpio boardGpioOf({Object? board, Map<String, Object?>? describe}) {
  final type = board ?? describe?['board'];
  final known = boardGpios[type] ?? BoardGpio.legacy;
  final listed = describe?['pins'];
  final top = known.ranges.last.$2;
  final highest = [
    if (listed is List)
      for (final p in listed)
        if (p is Map && p['pin'] is int) p['pin'] as int,
  ].fold<int>(top, (a, b) => b > a ? b : a);
  if (highest == top) return known;
  return BoardGpio(
    [
      ...known.ranges.take(known.ranges.length - 1),
      (known.ranges.last.$1, highest),
    ],
    board: known.board ?? (type is String ? type : null),
    taken: known.taken,
  );
}

/// Parses and checks a `pins` setting. [reserved] are the driver's own
/// capability ids, which a pin name may not take. [gpio] are the GPIOs of
/// the board ([boardGpioOf]). Throws a [ValidationException] listing every
/// problem.
List<BoardPin> parseBoardPins(
  Object? json, {
  Set<String> reserved = const {},
  BoardGpio gpio = BoardGpio.legacy,
}) {
  if (json == null) return const [];
  final issues = <ValidationIssue>[];
  if (json is! Map) {
    throw ValidationException('pins', [
      const ValidationIssue(r'$', 'must be an object of name -> {pin, mode}'),
    ]);
  }
  final pins = <BoardPin>[];
  final used = <int, String>{};
  for (final entry in json.entries) {
    final name = '${entry.key}';
    final path = '\$.$name';
    if (!_pinName.hasMatch(name)) {
      issues.add(ValidationIssue(path, 'a pin name is lower snake case'));
      continue;
    }
    if (reserved.contains(name)) {
      issues.add(
        ValidationIssue(path, '"$name" is already a capability of this board'),
      );
      continue;
    }
    final spec = entry.value;
    if (spec is! Map) {
      issues.add(ValidationIssue(path, 'must be {"pin": N, "mode": ...}'));
      continue;
    }
    final pin = spec['pin'];
    final mode = PinMode.fromWire(spec['mode']);
    final refusal = gpio.refusal(pin is int ? pin : -1);
    if (refusal != null) {
      issues.add(ValidationIssue('$path.pin', refusal));
    }
    if (mode == null) {
      issues.add(
        ValidationIssue(
          '$path.mode',
          'must be one of ${PinMode.values.map((m) => m.wireName).join(', ')}',
        ),
      );
    }
    if (pin is! int || refusal != null || mode == null) continue;
    final clash = used[pin];
    if (clash != null) {
      issues.add(ValidationIssue('$path.pin', 'pin $pin is already "$clash"'));
      continue;
    }
    used[pin] = name;

    int? watchMs;
    var watchDelta = 0;
    final watch = spec['watch'];
    if (mode.isInput && watch != false) {
      watchMs = mode == PinMode.adc ? 1000 : 50;
      watchDelta = mode == PinMode.adc ? 2 : 0;
      if (watch is Map) {
        final ms = watch['ms'];
        final delta = watch['delta'];
        if (ms != null && (ms is! int || ms < 10 || ms > 60000)) {
          issues.add(ValidationIssue('$path.watch.ms', 'must be 10 to 60000'));
        } else if (ms is int) {
          watchMs = ms;
        }
        if (delta != null && (delta is! int || delta < 0 || delta > 100)) {
          issues.add(ValidationIssue('$path.watch.delta', 'must be 0 to 100'));
        } else if (delta is int) {
          watchDelta = delta;
        }
      } else if (watch != null && watch != true) {
        issues.add(
          ValidationIssue('$path.watch', 'must be false or {"ms", "delta"}'),
        );
      }
    } else if (!mode.isInput && watch != null) {
      issues.add(ValidationIssue('$path.watch', 'only inputs can be watched'));
    }
    final invert = spec['invert'];
    if (invert != null &&
        (invert is! bool || !(mode.isDigitalInput || mode == PinMode.output))) {
      issues.add(
        ValidationIssue(
          '$path.invert',
          'is true or false, for digital inputs and outputs',
        ),
      );
    }
    final kind = spec['kind'];
    if (kind != null && !boardPinKinds.contains(kind)) {
      issues.add(
        ValidationIssue(
          '$path.kind',
          'must be one of ${boardPinKinds.join(', ')}',
        ),
      );
    }
    pins.add(
      BoardPin(
        name: name,
        pin: pin,
        mode: mode,
        watchMs: watchMs,
        watchDelta: watchDelta,
        invert: invert is bool ? invert : mode == PinMode.inputPullup,
        kind: kind is String ? kind : null,
      ),
    );
  }
  if (issues.isNotEmpty) throw ValidationException('pins', issues);
  return pins;
}

bool isBoardDriver(DriverManifest? manifest) =>
    manifest?.transport.type == TransportType.omniflow;

/// The pins of a board device, or none for any other device.
List<BoardPin> boardPinsOf(Device device, DriverManifest manifest) =>
    isBoardDriver(manifest)
    ? parseBoardPins(
        device.settings['pins'],
        reserved: {for (final c in manifest.capabilities) c.id},
        gpio: boardGpioOf(board: device.settings[boardTypeSetting]),
      )
    : const [];

/// The secret a board's update key is kept under, by its node name. The
/// key is set on the board over USB by `board.setup`, and an update is
/// signed with it.
String boardKeySecret(String node) => 'board/${node.toLowerCase()}/key';

/// The setting a board that sleeps keeps its minutes between wakes in,
/// from its describe.
const boardSleepSetting = 'sleepMinutes';

/// The setting that says how often each sensor reads, in seconds by type:
/// `{"bme280": 300}`. Sent to the board each time it is set up.
const boardSensorEverySetting = 'sensorEvery';

/// The event a board raises when its NFC reader sees a tag, `{uid}`.
const boardNfcEvent = 'nfc.scanned';

/// The peripheral types the firmware knows: `periph.set` takes these. A
/// board's describe says which its build has (`periphTypes`): the Uno has
/// no PN532, I2C sensors, LED strip or receivers.
const boardPeriphTypes = [
  'ir',
  'rf',
  'nfc_rc522',
  'nfc_pn532',
  'dht22',
  'ds18b20',
  'bme280',
  'sht3x',
  'aht20',
  'bh1750',
  'ws2812',
  'ir_rx',
  'rf_rx',
];

/// What each sensor type reads, as its `sensor` line names the values.
const boardSensorReadings = {
  'dht22': ['temperature', 'humidity'],
  'ds18b20': ['temperature'],
  'bme280': ['temperature', 'humidity', 'pressure'],
  'sht3x': ['temperature', 'humidity'],
  'aht20': ['temperature', 'humidity'],
  'bh1750': ['lux'],
};

/// The unit of each reading: degrees C, percent, hectopascals and lux.
const boardReadingUnits = {
  'temperature': '°C',
  'humidity': '%',
  'pressure': 'hPa',
  'lux': 'lx',
};

/// The device state key a sensor's reading is kept under, such as
/// `bme280_pressure`, so two sensors that both read temperature keep
/// their own values.
String sensorStateKey(String type, String reading) => '${type}_$reading';

/// The state a board's `sensor` line sets: each reading under its
/// [sensorStateKey]. Empty for a line that reports an error or names no
/// sensor type.
Map<String, Object?> sensorStateOf(Map<String, Object?> line) {
  final type = line['type'];
  final readings = boardSensorReadings[type];
  if (readings == null || line['error'] != null) return const {};
  return {
    for (final r in readings)
      if (line[r] is num) sensorStateKey(type as String, r): line[r],
  };
}

/// The effects an LED strip runs.
const boardLedEffects = ['solid', 'rainbow', 'breathe', 'chase'];

/// The events a board's receivers raise: `{protocol, ...}` for IR, `{code,
/// bits, protocol, pulse}` for 433 MHz.
const boardIrEvent = 'ir.received';
const boardRfEvent = 'rf.received';

bool _isNfcReader(Object? type) => type == 'nfc_rc522' || type == 'nfc_pn532';

/// The board driver's actions that need a transmitter, by peripheral type.
const _periphActions = {'ir_nec': 'ir', 'ir_code': 'ir', 'rf_send': 'rf'};

/// What a board's peripherals let it do, from its describe reply: the types
/// listed under `periph`, in order, then `ir` and `rf` when the describe's
/// `ir` or `rf` flag says the board can send them without one (the native
/// virtual board, or a carrier built into the board). Null for firmware
/// that reports neither.
List<String>? periphTypesOf(Map<String, Object?> describe) {
  final periph = describe['periph'];
  final ir = describe['ir'];
  final rf = describe['rf'];
  if (periph is! List && ir is! bool && rf is! bool) return null;
  final types = [
    if (periph is List)
      for (final p in periph)
        if (p is Map && p['type'] is String) p['type'] as String,
  ];
  if (ir == true && !types.contains('ir')) types.add('ir');
  if (rf == true && !types.contains('rf')) types.add('rf');
  return types;
}

/// The manifest as it applies to [device]: a board device adds one
/// capability per named pin, and the `nfc.scanned` event when the board
/// reported an NFC reader in its `periph` setting. Once the board has
/// reported its peripherals, `ir_nec` and `ir_code` need `ir` among them
/// and `rf_send` needs `rf`, so a flow cannot use a transmitter the board
/// lacks. A WiZ bulb's are narrowed to what it said it is
/// ([wizManifestFor]). Null when the driver is unknown.
DriverManifest? manifestFor(DriverRegistry registry, Device device) {
  final base = registry[device.driverId];
  if (isWizPilot(base)) return wizManifestFor(base!, device);
  if (isEsphomeDriver(base)) return esphomeManifestFor(base!, device);
  if (isIrRemote(base)) return irManifestFor(base!, device);
  if (base == null || !isBoardDriver(base)) return base;
  final pins = boardPinsOf(device, base);
  final periph = device.settings['periph'];
  bool offered(CapabilitySpec c) => switch (_periphActions[c.id]) {
    null => true,
    final type => (periph as List).contains(type),
  };
  final types = periph is List ? periph : const [];
  final buttons = boardButtonsOf(device);
  return base.withCapabilities(keep: periph is List ? offered : null, [
    for (final p in pins) p.capability,
    for (final p in pins) ...p.events,
    if (types.any(_isNfcReader))
      const CapabilitySpec(
        id: boardNfcEvent,
        type: CapabilityType.event,
        label: 'NFC tag scanned',
        params: {},
        command: null,
      ),
    for (final type in types) ...periphCapabilities('$type'),
    for (final b in buttons) b.capability,
    for (final b in buttons)
      if (types.contains(b.kind == 'ir' ? 'ir_rx' : 'rf_rx')) b.event,
  ]);
}

/// What a peripheral adds to its board: a sensor's readings, an LED
/// strip's controls, a receiver's event.
List<CapabilitySpec> periphCapabilities(String type) {
  final readings = boardSensorReadings[type];
  if (readings != null) {
    return [
      for (final r in readings)
        CapabilitySpec(
          id: sensorStateKey(type, r),
          type: CapabilityType.sensor,
          label:
              '${r[0].toUpperCase()}${r.substring(1)} '
              '(${boardReadingUnits[r]}, ${type.toUpperCase()})',
          params: const {},
          command: null,
          stateJsonPath: '\$.${sensorStateKey(type, r)}',
        ),
    ];
  }
  const rgb = {
    'r': ParamSpec(type: ParamType.number, integer: true, min: 0, max: 255),
    'g': ParamSpec(type: ParamType.number, integer: true, min: 0, max: 255),
    'b': ParamSpec(type: ParamType.number, integer: true, min: 0, max: 255),
  };
  return switch (type) {
    'ws2812' => const [
      CapabilitySpec(
        id: 'led',
        type: CapabilityType.toggle,
        label: 'LED strip',
        params: {'value': ParamSpec(type: ParamType.boolean)},
        command: {'cmd': 'led.power', 'value': '{{value}}'},
        stateJsonPath: r'$.led',
      ),
      CapabilitySpec(
        id: 'led_color',
        type: CapabilityType.colorRgb,
        label: 'LED strip colour',
        params: rgb,
        command: {'cmd': 'led.fill', 'r': '{{r}}', 'g': '{{g}}', 'b': '{{b}}'},
      ),
      CapabilitySpec(
        id: 'led_brightness',
        type: CapabilityType.level,
        label: 'LED strip brightness',
        params: {
          'value': ParamSpec(
            type: ParamType.number,
            integer: true,
            min: 0,
            max: 100,
            unit: '%',
          ),
        },
        command: {'cmd': 'led.brightness', 'value': '{{value}}'},
        stateJsonPath: r'$.led_brightness',
      ),
      CapabilitySpec(
        id: 'led_effect',
        type: CapabilityType.action,
        label: 'LED strip effect',
        params: {
          'name': ParamSpec(
            type: ParamType.enumeration,
            values: boardLedEffects,
          ),
          'speed': ParamSpec(
            type: ParamType.number,
            integer: true,
            min: 1,
            max: 100,
            optional: true,
          ),
        },
        command: {
          'cmd': 'led.effect',
          'name': '{{name}}',
          'speed': '{{speed|50}}',
        },
      ),
      CapabilitySpec(
        id: 'led_pixel',
        type: CapabilityType.action,
        label: 'Set one LED',
        params: {
          'index': ParamSpec(
            type: ParamType.number,
            integer: true,
            min: 0,
            max: 299,
          ),
          ...rgb,
        },
        command: {
          'cmd': 'led.pixel',
          'index': '{{index}}',
          'r': '{{r}}',
          'g': '{{g}}',
          'b': '{{b}}',
        },
      ),
    ],
    'ir_rx' => const [
      CapabilitySpec(
        id: boardIrEvent,
        type: CapabilityType.event,
        label: 'IR code received',
        params: {},
        command: null,
      ),
    ],
    'rf_rx' => const [
      CapabilitySpec(
        id: boardRfEvent,
        type: CapabilityType.event,
        label: '433 MHz code received',
        params: {},
        command: null,
      ),
    ],
    _ => const [],
  };
}

/// The capability ids [periphCapabilities] gives every type, which a pin
/// or a saved button may not take.
final boardPartCapabilityIds = {
  for (final type in boardPeriphTypes)
    for (final c in periphCapabilities(type)) c.id,
};

/// A code learned from a remote and saved on its board under a name, from
/// the board's `buttons` setting:
///
///     "tv_power": {"kind": "ir", "protocol": "NEC", "address": 4, "command": 8}
///     "fan_on": {"kind": "rf", "code": 5393, "bits": 24, "protocol": 1}
///
/// IR protocols are NEC (address, command), SONY (code, bits), RC5
/// (address, command) and raw (raw, the marks and spaces in us as
/// "9000,4500,...", with khz). Each button is an action that sends its code,
/// and, on a board with that receiver, a `<name>.received` event when the
/// remote sends it.
class BoardButton {
  const BoardButton(this.name, this.code);

  final String name;
  final Map<String, Object?> code;

  String get kind => code['kind'] as String;

  /// The command that sends the code.
  Map<String, Object?> get command => kind == 'rf'
      ? {
          'cmd': 'rf.send',
          'code': code['code'],
          'bits': code['bits'],
          'protocol': code['protocol'] ?? 1,
          'repeat': 10,
        }
      : switch (code['protocol']) {
          'NEC' => {
            'cmd': 'ir.send',
            'address': code['address'],
            'command': code['command'],
          },
          'SONY' => {
            'cmd': 'ir.send',
            'protocol': 'SONY',
            'code': code['code'],
            'bits': code['bits'],
          },
          'RC5' => {
            'cmd': 'ir.send',
            'protocol': 'RC5',
            'address': code['address'],
            'command': code['command'],
          },
          _ => {
            'cmd': 'ir.send',
            'protocol': 'raw',
            'raw': code['raw'],
            'khz': code['khz'] ?? 38,
          },
        };

  CapabilitySpec get capability => CapabilitySpec(
    id: name,
    type: CapabilityType.action,
    label: name.replaceAll('_', ' '),
    params: const {},
    command: command,
  );

  String get eventKey => '$name.received';

  CapabilitySpec get event => CapabilitySpec(
    id: eventKey,
    type: CapabilityType.event,
    label: '${name.replaceAll('_', ' ')} received',
    params: const {},
    command: null,
  );

  /// Whether a receiver's line is this button's code. A raw code matches
  /// one of the same length whose every duration is within a quarter.
  bool matches(Map<String, Object?> line) {
    final received = boardCodeOf(line);
    if (received == null || received['kind'] != kind) return false;
    if (kind == 'rf') {
      return received['code'] == code['code'] &&
          received['bits'] == code['bits'];
    }
    if (received['protocol'] != code['protocol']) return false;
    if (code['protocol'] == 'raw') {
      final a = _durations(received['raw']);
      final b = _durations(code['raw']);
      if (a == null || b == null || a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if ((a[i] - b[i]).abs() > b[i] / 4 + 100) return false;
      }
      return true;
    }
    return const [
      'address',
      'command',
      'code',
      'bits',
    ].every((k) => received[k] == code[k]);
  }
}

List<int>? _durations(Object? raw) {
  if (raw is! String) return null;
  final parts = raw.split(',');
  final out = <int>[];
  for (final p in parts) {
    final v = int.tryParse(p.trim());
    if (v == null || v < 1 || v > 65535) return null;
    out.add(v);
  }
  return out;
}

/// The longest raw code a button keeps: the board takes a line of 1 KB,
/// which also holds the command around it and its signature.
const boardRawMaxLength = 800;

/// The code in a board's `ir.received` or `rf.received` line, as a button
/// keeps it, or null for a line that is neither or not whole.
Map<String, Object?>? boardCodeOf(Map<String, Object?> line) {
  final event = line['event'];
  int? whole(Object? v) => v is int ? v : null;
  if (event == boardRfEvent || line['kind'] == 'rf') {
    final code = whole(line['code']);
    final bits = whole(line['bits']);
    final protocol = whole(line['protocol']) ?? 1;
    if (code == null || bits == null || bits < 1 || bits > 32) return null;
    if (code < 0 || code >= (1 << bits) || protocol < 1 || protocol > 3) {
      return null;
    }
    return {'kind': 'rf', 'code': code, 'bits': bits, 'protocol': protocol};
  }
  if (event != boardIrEvent && line['kind'] != 'ir') return null;
  switch (line['protocol']) {
    case 'NEC':
      final address = whole(line['address']);
      final command = whole(line['command']);
      if (address == null || command == null) return null;
      if (address < 0 || address > 0xFFFF || command < 0 || command > 0xFF) {
        return null;
      }
      return {
        'kind': 'ir',
        'protocol': 'NEC',
        'address': address,
        'command': command,
      };
    case 'SONY':
      final code = whole(line['code']);
      final bits = whole(line['bits']);
      if (code == null || ![12, 15, 20].contains(bits)) return null;
      if (code < 0 || code >= (1 << bits!)) return null;
      return {'kind': 'ir', 'protocol': 'SONY', 'code': code, 'bits': bits};
    case 'RC5':
      final address = whole(line['address']);
      final command = whole(line['command']);
      if (address == null || command == null) return null;
      if (address < 0 || address > 31 || command < 0 || command > 127) {
        return null;
      }
      return {
        'kind': 'ir',
        'protocol': 'RC5',
        'address': address,
        'command': command,
      };
    case 'raw':
      final raw = line['raw'];
      final durations = _durations(raw);
      final khz = whole(line['khz']) ?? 38;
      if (durations == null || durations.isEmpty || durations.length > 200) {
        return null;
      }
      if ((raw as String).length > boardRawMaxLength || khz < 30 || khz > 60) {
        return null;
      }
      return {'kind': 'ir', 'protocol': 'raw', 'raw': raw, 'khz': khz};
  }
  return null;
}

final _buttonName = RegExp(r'^[a-z][a-z0-9_]*$');

/// Parses and checks a `buttons` setting. [reserved] are the names already
/// taken (the driver's capabilities, the pins, the parts' controls). Throws
/// a [ValidationException] listing every problem.
List<BoardButton> parseBoardButtons(
  Object? json, {
  Set<String> reserved = const {},
}) {
  if (json == null) return const [];
  if (json is! Map) {
    throw ValidationException('buttons', [
      const ValidationIssue(r'$', 'must be an object of name -> code'),
    ]);
  }
  final issues = <ValidationIssue>[];
  final buttons = <BoardButton>[];
  for (final MapEntry(:key, :value) in json.entries) {
    final name = '$key';
    final path = '\$.$name';
    if (!_buttonName.hasMatch(name)) {
      issues.add(ValidationIssue(path, 'a button name is lower snake case'));
    } else if (reserved.contains(name)) {
      issues.add(
        ValidationIssue(path, '"$name" is already taken on this board'),
      );
    } else if (value is! Map) {
      issues.add(ValidationIssue(path, 'must be a learned code'));
    } else {
      final code = boardCodeOf(Map<String, Object?>.from(value));
      if (code == null) {
        issues.add(ValidationIssue(path, 'is not a code the board can send'));
      } else {
        buttons.add(BoardButton(name, code));
      }
    }
  }
  if (issues.isNotEmpty) throw ValidationException('buttons', issues);
  return buttons;
}

/// The saved buttons of a board device. A setting that no longer parses
/// gives none, so one bad entry never hides the board's pins.
List<BoardButton> boardButtonsOf(Device device) {
  try {
    return parseBoardButtons(device.settings['buttons']);
  } on ValidationException {
    return const [];
  }
}

/// When a board in deep sleep wakes, from its last `sleep` line, or null
/// for a board that is awake.
DateTime? boardAsleepUntil(Device device) {
  if (device.state['asleep'] != true) return null;
  final at = device.state['wakesAt'];
  return at is String ? DateTime.tryParse(at) : null;
}

/// A command to a board that is in deep sleep. It is a timeout, so code
/// that falls back to the last describe for an offline board does so.
class BoardAsleepException extends TransportTimeoutException {
  BoardAsleepException(super.message) : super(mayHaveMoved: false);
}

Map<int, Set<String>> _offeredCaps(Map<String, Object?> describe) {
  final offered = <int, Set<String>>{};
  final list = describe['pins'];
  if (list is List) {
    for (final p in list) {
      if (p is Map && p['pin'] is int && p['caps'] is List) {
        offered[p['pin'] as int] = {for (final c in p['caps'] as List) '$c'};
      }
    }
  }
  return offered;
}

/// Checks [pins] against a board's describe reply and returns one message per
/// pin the board cannot do, empty when every pin fits.
///
/// A board that lists `pullup` in some pin's caps has internal pull-ups only
/// there (ESP32 GPIO34-39 and ESP8266 GPIO16 have none). Older firmware
/// lists no `pullup` at all, and then any input pin is taken to have one.
/// When describe gives `watches`, the most pins the board can watch, more
/// watched pins than that are refused before anything is sent.
List<String> pinsUnsupportedBy(
  List<BoardPin> pins,
  Map<String, Object?> describe,
) {
  final offered = _offeredCaps(describe);
  final reportsPullup = offered.values.any((c) => c.contains('pullup'));
  final board = describe['board'] ?? 'this board';
  final needed = {
    PinMode.input: 'in',
    PinMode.inputPullup: reportsPullup ? 'pullup' : 'in',
    PinMode.output: 'out',
    PinMode.pwm: 'pwm',
    PinMode.servo: 'servo',
    PinMode.adc: 'adc',
  };
  final watched = pins.where((p) => p.watchMs != null).length;
  final limit = describe['watches'];
  return [
    for (final p in pins)
      if (offered[p.pin] == null)
        '${p.name}: pin ${p.pin} is not available on $board'
      else if (p.mode == PinMode.inputPullup &&
          !offered[p.pin]!.contains(needed[p.mode]) &&
          offered[p.pin]!.contains('in'))
        '${p.name}: pin ${p.pin} on $board has no internal pull-up: add an '
            'external resistor and use mode in'
      else if (!offered[p.pin]!.contains(needed[p.mode]))
        '${p.name}: pin ${p.pin} on $board cannot do ${p.mode.wireName} '
            '(it can do ${(offered[p.pin]!.toList()..sort()).join(', ')})',
    if (limit is int && watched > limit)
      '$watched pins are watched but $board can watch $limit: '
          'set "watch": false on the inputs that do not need it',
  ];
}

/// The warning for a board on Wi-Fi with no key: it takes commands from
/// anyone on its network until it is set up over USB again, which gives it
/// one. Empty for a board with a key, and for one that takes no key (an
/// Uno, older firmware).
List<String> boardKeyWarnings(Map<String, Object?> describe) => [
  if (describe['key'] == false)
    'This board takes commands from anyone on its Wi-Fi. Plug it in and set '
        'it up over USB again (omni board setup) to secure it.',
];

/// The GPIOs that set how each board boots. A button or load on one can
/// keep the board from starting or send it into its flash loader.
const strappingPins = {
  'esp8266': {0, 2, 15},
  'esp32': {0, 2, 5, 12, 15},
  'esp32s3': {0, 3, 45, 46},
};

/// The boot strapping GPIOs of the board [describe] names, in order.
List<int> bootPinsOf(Map<String, Object?> describe) =>
    [...?strappingPins[describe['board']]]..sort();

/// One warning per pin in [pins] that is a boot strapping pin on the board
/// [describe] names. These pins still work, so nothing is refused.
List<String> strappingPinWarnings(
  List<BoardPin> pins,
  Map<String, Object?> describe,
) {
  final board = describe['board'];
  final strapping = strappingPins[board] ?? const <int>{};
  return [
    for (final p in pins)
      if (strapping.contains(p.pin))
        '${p.name}: GPIO ${p.pin} is a boot strapping pin on $board. '
            'Wiring that pulls it the wrong way at power on stops the board '
            'from booting, so use another pin if one is free',
  ];
}

/// A describe reply as the engine keeps it: what the board is and can do,
/// without the request id and message type of that one reply.
Map<String, Object?> boardDescribeOf(Map<String, Object?> reply) =>
    {...reply}..removeWhere((k, _) => k == 'id' || k == 'event');

/// The pins a describe reply says have a mode set, for [pinSetupCommands]
/// to release the ones no longer configured. Each pin entry carries `mode`
/// once the firmware reports it.
List<int> pinsSetOnBoard(Map<String, Object?> describe) {
  // The firmware lists them as "set": [{"pin", "mode"}]; a mode on a pins
  // entry is read too.
  final set = describe['set'];
  final list = describe['pins'];
  return [
    if (set is List)
      for (final p in set)
        if (p is Map &&
            p['pin'] is int &&
            p['mode'] is String &&
            p['mode'] != 'none')
          p['pin'] as int,
    if (set is! List && list is List)
      for (final p in list)
        if (p is Map &&
            p['pin'] is int &&
            p['mode'] is String &&
            p['mode'] != 'none')
          p['pin'] as int,
  ];
}

/// The commands that bring a board's pins to their configured modes, put
/// outputs back to the value the device state remembers, and start watching
/// inputs. Safe to send again at any time: the firmware leaves a pin that
/// already has its mode alone.
///
/// An output's `pin.mode` names the level it starts at, so it comes up off
/// (or as remembered) instead of glitching on. Firmware that ignores that
/// level gets it from the `pin.write` after, which an inverted output always
/// gets, since its pin left at LOW would be on.
///
/// Every mode and write goes out before the first watch, so a board that
/// refuses a watch (too many watched pins) still has every output set up.
/// [current] are the pins the board has set ([pinsSetOnBoard]): any of them
/// no longer configured is released, and a configured input that is not to
/// be watched has its watch stopped.
List<Map<String, Object?>> pinSetupCommands(
  List<BoardPin> pins,
  Map<String, Object?> state, {
  Iterable<int> current = const [],
}) {
  final configured = {for (final p in pins) p.pin};
  return [
    for (final pin in current)
      if (!configured.contains(pin))
        {'cmd': 'pin.mode', 'pin': pin, 'mode': 'none'},
    for (final p in pins) ...[
      {
        'cmd': 'pin.mode',
        'pin': p.pin,
        'mode': p.mode.wireName,
        if (p.mode == PinMode.output)
          'value': p.levelFor(state[p.name] == true),
      },
      if (p.mode == PinMode.output && p.invert)
        {
          'cmd': 'pin.write',
          'pin': p.pin,
          'value': p.levelFor(state[p.name] == true),
        }
      else if (p.mode == PinMode.output && state[p.name] is bool)
        {'cmd': 'pin.write', 'pin': p.pin, 'value': state[p.name]},
      if (p.mode == PinMode.pwm && state[p.name] is num)
        {'cmd': 'pwm.write', 'pin': p.pin, 'value': state[p.name]},
      if (p.mode == PinMode.servo && state[p.name] is num)
        {'cmd': 'servo.write', 'pin': p.pin, 'value': state[p.name]},
    ],
    for (final p in pins)
      if (p.watchMs != null)
        {
          'cmd': 'pin.watch',
          'pin': p.pin,
          'ms': p.watchMs,
          'delta': p.watchDelta,
        }
      else if (p.mode.isInput)
        {'cmd': 'pin.watch', 'pin': p.pin, 'off': true},
  ];
}

/// True when [host] names a serial port rather than a network address.
bool isSerialHost(String host) =>
    host.startsWith('/dev/') ||
    host.startsWith('usb:') ||
    RegExp(r'^COM\d+$').hasMatch(host);

/// The OmniFlow board protocol over whichever link the device has: its
/// serial port when the host is a port path, Wi-Fi UDP otherwise.
class BoardChannel implements DriverChannel {
  BoardChannel({required this.udp, required this.serial});

  final DriverChannel udp;
  final DriverChannel serial;

  /// A board asleep until a time still to come is not sent anything: it
  /// would not answer, and it takes commands once it wakes and says hello.
  @override
  Future<ChannelReply> send(ChannelRequest request) async {
    final wakes = boardAsleepUntil(request.device);
    if (wakes != null && DateTime.now().isBefore(wakes)) {
      final local = wakes.toLocal();
      final at =
          '${local.hour.toString().padLeft(2, '0')}:'
          '${local.minute.toString().padLeft(2, '0')}';
      throw BoardAsleepException(
        '${request.device.name} is asleep until about $at and takes commands '
        'when it wakes',
      );
    }
    return (isSerialHost(request.device.host) ? serial : udp).send(request);
  }
}
