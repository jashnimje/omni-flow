import 'dart:math';

import 'api_error.dart';
import 'board_runtime.dart';
import 'command_args.dart';
import 'engine_core.dart';
import '../devices/board.dart';
import '../devices/channels.dart';
import '../devices/device.dart';
import '../devices/device_service.dart';
import '../storage/database.dart';
import '../template/template_renderer.dart';
import '../transports/udp_transport.dart';
import 'board_update.dart';

/// The board commands: describe a board, set its pins and bring it to them,
/// and set up a new board over USB.
class BoardCommands {
  BoardCommands(this._core, this._boards);

  final EngineCore _core;
  final BoardRuntime _boards;

  DeviceService get _devices => _core.devices;

  Future<Map<String, Object?>> provision(Map<String, Object?> args) async {
    final board = await _boards.provisionBoard(stringArg(args, 'id'));
    return {'board': board, 'warnings': board['warnings']};
  }

  Future<Device> _board(String id) async {
    final device = await _core.device(id);
    if (!isBoardDriver(_core.registry[device.driverId])) {
      throw ApiError('invalid', '$id is not an OmniFlow board');
    }
    return device;
  }

  /// What the board offers, for a GPIO picker: its profile, every pin with
  /// its caps, the pins set now, how many it can watch, and whether it has
  /// IR and RF outputs, and its boot strapping pins (`bootPins`), so a
  /// picker can warn before a save. An offline board gives the last describe this
  /// engine saw, with `live: false` and when it was seen.
  Future<Map<String, Object?>> describe(Map<String, Object?> args) async {
    final id = stringArg(args, 'id');
    final device = await _board(id);
    Map<String, Object?> describe;
    var live = true;
    DateTime? seenAt;
    try {
      describe = await _boards.describeBoard(id);
    } on TransportTimeoutException {
      final remembered = await DriftBoardDescribeStore(_core.db).get(id);
      if (remembered == null) rethrow;
      (describe, seenAt, live) = (
        remembered.describe,
        remembered.seenAt,
        false,
      );
    }
    final manifest = _core.registry[device.driverId]!;
    return {
      'id': id,
      'live': live,
      'seenAt': ?seenAt?.toIso8601String(),
      'describe': describe,
      'secure': describe['key'] != false,
      'warnings': [
        ...boardKeyWarnings(describe),
        ...strappingPinWarnings(boardPinsOf(device, manifest), describe),
      ],
      'bootPins': bootPinsOf(describe),
    };
  }

  Future<Map<String, Object?>> pins(Map<String, Object?> args) async {
    final id = stringArg(args, 'id');
    final device = await _board(id);
    final manifest = _core.registry[device.driverId];
    final pins = objectArg(args, 'pins');
    final stored = await DriftBoardDescribeStore(_core.db).get(id);
    final parsed = parseBoardPins(
      pins,
      reserved: {for (final c in manifest!.capabilities) c.id},
      gpio: boardGpioOf(
        board: device.settings[boardTypeSetting],
        describe: stored?.describe,
      ),
    );
    // Checked against the board first, so a pin it cannot do never
    // replaces the pins that work. An offline board is checked when it
    // is next set up.
    Map<String, Object?>? describe;
    try {
      describe = await _boards.describeBoard(id);
    } on TransportTimeoutException {
      describe = null;
    }
    if (describe != null) {
      final problems = pinsUnsupportedBy(parsed, describe);
      if (problems.isNotEmpty) throw ApiError('invalid', problems.join('; '));
    }
    final known = describe ?? stored?.describe ?? const {};
    final warnings = [
      ...boardKeyWarnings(known),
      ...strappingPinWarnings(parsed, known),
    ];
    final previous = device.settings;
    await _devices.updateDevice(
      id,
      (d) => d.copyWith(settings: {...d.settings, 'pins': pins}),
    );
    try {
      return {'board': await _boards.provisionBoard(id), 'warnings': warnings};
    } on ApiError {
      await _devices.updateDevice(id, (d) => d.copyWith(settings: previous));
      rethrow;
    } catch (e) {
      return {
        'device': _core.deviceJson(await _core.device(id)),
        'provisionError': '$e',
        'warnings': warnings,
      };
    }
  }

  static final _boardName = RegExp(r'^[a-z][a-z0-9_-]{0,22}$');

  /// Sets up a board on a USB serial port: Wi-Fi, node name and IR pin, all
  /// kept in the board's flash. With Wi-Fi it waits until the board joins
  /// and returns its address. The password goes to the board only.
  Future<Map<String, Object?>> setup(Map<String, Object?> args) async {
    final port = stringArg(args, 'port');
    final given = optStringArg(args, 'name');
    final name = given == null ? null : boardNodeName(given);
    if (given != null && (name == null || !_boardName.hasMatch(name))) {
      throw ApiError('invalid', 'a board name needs a letter, like desk_board');
    }
    return _onPort(port, (send, describe) async {
      if (name != null) {
        await send({'cmd': 'node.set', 'name': name});
        await _renameBoard(port, describe['node'], name);
      }
      // Firmware that updates over Wi-Fi takes the key an update is signed
      // with, over USB only, as it takes its Wi-Fi password.
      final node = name ?? describe['node'];
      final updates = describe.containsKey('key') && node is String;
      if (updates) {
        await send({'cmd': 'key.set', 'key': await _boardKey(node)});
      }
      if (args['irPin'] is int) {
        await send({'cmd': 'ir.pin', 'pin': args['irPin']});
      }
      var wifi = await send(const {'cmd': 'wifi.status'});
      if (args['ssid'] is String) {
        // A Pico W stops answering serial for up to 15 s while it joins, so a
        // late ack or a silent status poll is waited out until the deadline.
        final timeoutMs = optIntArg(args, 'timeoutMs') ?? 30000;
        final deadline = DateTime.now().add(Duration(milliseconds: timeoutMs));
        try {
          await send({
            'cmd': 'wifi.set',
            'ssid': args['ssid'],
            'password': args['password'] is String ? args['password'] : '',
          });
        } on TransportTimeoutException {
          // Joining: the status poll below tells whether it worked.
        }
        do {
          await Future<void>.delayed(const Duration(milliseconds: 500));
          try {
            wifi = await send(const {'cmd': 'wifi.status'});
          } on TransportTimeoutException {
            continue;
          }
        } while (wifi['connected'] != true &&
            DateTime.now().isBefore(deadline));
      }
      return {
        'node': wifi['node'] ?? describe['node'],
        'board': describe['board'],
        'fw': describe['fw'],
        'updates': updates,
        'wifi': {
          'configured': wifi['configured'] == true,
          'connected': wifi['connected'] == true,
          'ip': ?wifi['ip'],
        },
      };
    });
  }

  /// Runs [work] with the board on the USB serial [port], after its first
  /// describe, and lets the port go after.
  Future<Map<String, Object?>> _onPort(
    String port,
    Future<Map<String, Object?>> Function(
      Future<Map<String, Object?>> Function(Map<String, Object?>) send,
      Map<String, Object?> describe,
    )
    work,
  ) async {
    final manifest = _core.registry['omniflow_board']!;
    final probe = Device(
      id: '_setup_${port.hashCode.abs()}',
      name: port,
      driverId: manifest.id,
      host: port,
    );
    Future<Map<String, Object?>> send(Map<String, Object?> command) async =>
        (await _core.serial.send(
          ChannelRequest(
            device: probe,
            manifest: manifest,
            command: command,
            context: const TemplateContext(),
          ),
        )).json ??
        const {};
    try {
      // Opening the port resets an Uno or an ESP32, so the first describe
      // can go unanswered while the board boots.
      Map<String, Object?>? describe;
      for (var attempt = 0; describe == null; attempt++) {
        try {
          describe = await send(const {'cmd': 'describe'});
        } on TransportTimeoutException {
          if (attempt == 1) rethrow;
        }
      }
      return await work(send, describe);
    } finally {
      await _core.serial.release(probe.id);
    }
  }

  /// `{id | port, type, pins?, clear?}`: binds a peripheral (an IR or RF
  /// transmitter, an RC522 or PN532 NFC reader) to pins on a board, kept in
  /// its flash, or clears it. The firmware takes this over USB only, so
  /// [id] must be a board on USB, or [port] the USB port of a board on
  /// Wi-Fi. The board's describe is read back, so the board device offers
  /// what the peripheral raises (`nfc.scanned` for a reader).
  Future<Map<String, Object?>> periph(Map<String, Object?> args) async {
    final type = stringArg(args, 'type');
    if (!boardPeriphTypes.contains(type)) {
      throw ApiError('invalid', 'type is ${boardPeriphTypes.join(', ')}');
    }
    final clear = args['clear'] == true;
    final pins = args['pins'] == null
        ? const <String, Object?>{}
        : objectArg(args, 'pins');
    if (clear && pins.isNotEmpty) {
      throw ApiError('invalid', 'clear takes no pins');
    }
    if (pins.values.any((v) => v is! int)) {
      throw ApiError('invalid', 'pins maps a name to a GPIO number');
    }
    // An LED strip's length, and an I2C sensor's address when its address
    // pin picks the other one.
    final count = optIntArg(args, 'count');
    final address = optIntArg(args, 'address');
    if (clear && (count != null || address != null)) {
      throw ApiError('invalid', 'clear takes no count or address');
    }
    final command = clear
        ? {'cmd': 'periph.clear', 'type': type}
        : {
            'cmd': 'periph.set',
            'type': type,
            'pins': pins,
            'count': ?count,
            'address': ?address,
          };
    final (describe, devices) = await _overUsb(args, command, 'peripherals');
    return {
      'type': type,
      'cleared': clear,
      'node': describe['node'],
      'periph': describe['periph'] ?? const [],
      'periphTypes': describe['periphTypes'] ?? const [],
      'devices': devices,
    };
  }

  /// Sends a setup command the firmware takes over USB only, to the board
  /// device [args] `id` on USB or the board on the USB `port`, and reads
  /// its describe back. Returns it with the board devices it belongs to.
  Future<(Map<String, Object?>, List<String>)> _overUsb(
    Map<String, Object?> args,
    Map<String, Object?> command,
    String what,
  ) async {
    final id = optStringArg(args, 'id');
    final port = optStringArg(args, 'port');
    if ((id == null) == (port == null)) {
      throw ApiError('invalid', 'needs id (a board on USB) or port');
    }
    if (id != null) {
      final board = await _board(id);
      if (!isSerialHost(board.host)) {
        throw ApiError(
          'invalid',
          'a board takes $what over USB only. Plug $id in and pass its port',
        );
      }
      await _devices.sendCommand(id, command);
      return (await _boards.describeBoard(id), [id]);
    }
    final describe = await _onPort(port!, (send, _) async {
      await send(command);
      return boardDescribeOf(await send(const {'cmd': 'describe'}));
    });
    final devices = await _boardsNamed(describe['node']);
    for (final d in devices) {
      await _boards.rememberDescribe(d, describe);
    }
    return (describe, devices);
  }

  /// The key this engine signs [node]'s updates with, made the first time.
  Future<String> _boardKey(String node) async {
    final stored = await _core.secrets.read(boardKeySecret(node));
    if (stored != null && RegExp(r'^[0-9a-f]{64}$').hasMatch(stored)) {
      return stored;
    }
    final random = Random.secure();
    final key = [
      for (var i = 0; i < 32; i++)
        random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
    await _core.secrets.write(boardKeySecret(node), key);
    return key;
  }

  /// `{id}`: the addresses that answer on the board's I2C bus, each with
  /// the part that usually sits there.
  Future<Map<String, Object?>> scan(Map<String, Object?> args) async {
    final id = stringArg(args, 'id');
    await _board(id);
    final reply =
        (await _devices.sendCommand(id, const {'cmd': 'i2c.scan'})).json ??
        const {};
    return {
      'id': id,
      'sda': reply['sda'],
      'scl': reply['scl'],
      'found': reply['found'] ?? const [],
    };
  }

  /// `{id, type, every}`: how often a sensor on the board reads, in
  /// seconds (1 to 43200, 2 or more for a DHT22). Kept in the device's
  /// settings and sent each time the board is set up.
  Future<Map<String, Object?>> sensor(Map<String, Object?> args) async {
    final id = stringArg(args, 'id');
    final type = stringArg(args, 'type');
    final every = optIntArg(args, 'every');
    if (!boardSensorReadings.containsKey(type)) {
      throw ApiError(
        'invalid',
        'type is a sensor: ${boardSensorReadings.keys.join(', ')}',
      );
    }
    if (every == null || every < (type == 'dht22' ? 2 : 1) || every > 43200) {
      throw ApiError(
        'invalid',
        'every is 1 to 43200 seconds, 2 or more for the DHT22',
      );
    }
    final device = await _board(id);
    final periph = device.settings['periph'];
    if (periph is List && !periph.contains(type)) {
      throw ApiError(
        'invalid',
        'the board has no $type: set it up with omni board periph',
      );
    }
    await _devices.updateDevice(id, (d) {
      final old = d.settings[boardSensorEverySetting];
      return d.copyWith(
        settings: {
          ...d.settings,
          boardSensorEverySetting: {...?(old is Map ? old : null), type: every},
        },
      );
    });
    var sent = true;
    try {
      await _devices.sendCommand(id, {
        'cmd': 'sensor.every',
        'type': type,
        's': every,
      });
    } on TransportTimeoutException {
      sent = false; // it is sent when the board is next set up
    }
    return {'id': id, 'type': type, 'every': every, 'sent': sent};
  }

  /// The names a button on [device] may not take.
  Set<String> _taken(Device device) {
    final manifest = _core.registry[device.driverId]!;
    return {
      for (final c in manifest.capabilities) c.id,
      for (final p in boardPinsOf(device, manifest)) p.name,
      ...boardPartCapabilityIds,
    };
  }

  Future<Map<String, Object?>> _saveButton(
    String id,
    String name,
    Map<String, Object?>? code,
  ) async {
    final updated = await _devices.updateDevice(id, (d) {
      final old = d.settings['buttons'];
      final buttons = {...?(old is Map ? old : null)};
      if (code == null) {
        buttons.remove(name);
      } else {
        buttons[name] = code;
      }
      final settings = {...d.settings, 'buttons': buttons};
      if (buttons.isEmpty) settings.remove('buttons');
      return d.copyWith(settings: settings);
    });
    await _boards.refreshCapabilities();
    final buttons = updated.settings['buttons'];
    return buttons is Map ? Map<String, Object?>.from(buttons) : const {};
  }

  static final _buttonName = RegExp(r'^[a-z][a-z0-9_]*$');

  Future<Device> _buttonBoard(String id, String name) async {
    final device = await _board(id);
    if (!_buttonName.hasMatch(name)) {
      throw ApiError(
        'invalid',
        'a button name is lower snake case, like tv_power',
      );
    }
    if (_taken(device).contains(name)) {
      throw ApiError('invalid', '"$name" is already taken on this board');
    }
    return device;
  }

  /// `{id, kind, name, timeoutMs?}`: waits for the next code the board's IR
  /// (`kind` ir) or 433 MHz (rf) receiver hears, and saves it as a button
  /// called [name], which then sends that code. A button of that name is
  /// replaced.
  Future<Map<String, Object?>> learn(Map<String, Object?> args) async {
    final id = stringArg(args, 'id');
    final kind = stringArg(args, 'kind');
    final name = stringArg(args, 'name');
    if (kind != 'ir' && kind != 'rf') {
      throw ApiError('invalid', 'kind is ir or rf');
    }
    final timeoutMs = optIntArg(args, 'timeoutMs') ?? 20000;
    if (timeoutMs < 1000 || timeoutMs > 120000) {
      throw ApiError('invalid', 'timeoutMs is 1000 to 120000');
    }
    final device = await _buttonBoard(id, name);
    final receiver = kind == 'ir' ? 'ir_rx' : 'rf_rx';
    final periph = device.settings['periph'];
    if (periph is! List || !periph.contains(receiver)) {
      throw ApiError(
        'invalid',
        'the board has no $receiver: set one up with omni board periph PORT '
            '$receiver --pin rx=N',
      );
    }
    final wakes = boardAsleepUntil(device);
    if (wakes != null && DateTime.now().isBefore(wakes)) {
      throw ApiError('asleep', '$id is asleep, so it cannot hear a remote now');
    }
    final code = await _boards.nextCode(
      id,
      kind,
      Duration(milliseconds: timeoutMs),
    );
    await _saveButton(id, name, code);
    return {
      'id': id,
      'name': name,
      'code': code,
      'command': BoardButton(name, code).command,
    };
  }

  /// `{id, name?, code?, remove?}`: lists a board's saved buttons, saves
  /// [code] (a code as learn returns it) as the button [name], or removes it.
  Future<Map<String, Object?>> button(Map<String, Object?> args) async {
    final id = stringArg(args, 'id');
    final name = optStringArg(args, 'name');
    final remove = args['remove'] == true;
    final code = args['code'];
    if (name == null) {
      final device = await _board(id);
      return {'id': id, 'buttons': device.settings['buttons'] ?? const {}};
    }
    if (remove && code != null) {
      throw ApiError('invalid', 'remove takes no code');
    }
    if (remove) {
      await _board(id);
      return {
        'id': id,
        'removed': name,
        'buttons': await _saveButton(id, name, null),
      };
    }
    if (code is! Map) throw ApiError('invalid', 'needs code, or remove');
    final parsed = boardCodeOf(Map<String, Object?>.from(code));
    if (parsed == null) {
      throw ApiError(
        'invalid',
        'code is {kind: ir, protocol: NEC|SONY|RC5|raw, ...} or '
            '{kind: rf, code, bits, protocol}',
      );
    }
    await _buttonBoard(id, name);
    return {
      'id': id,
      'name': name,
      'buttons': await _saveButton(id, name, parsed),
    };
  }

  /// `{id | port, minutes, pin?, level?, awake?}`: deep sleep for a battery
  /// board on Wi-Fi, kept in its flash and taken over USB only. It wakes
  /// every [minutes] (or when [pin] reaches [level]), stays up [awake]
  /// seconds once on Wi-Fi, reports its readings and sleeps again. 0
  /// minutes turns it off.
  Future<Map<String, Object?>> sleep(Map<String, Object?> args) async {
    final minutes = optIntArg(args, 'minutes');
    if (minutes == null || minutes < 0 || minutes > 1440) {
      throw ApiError('invalid', 'minutes is 1 to 1440, or 0 to stop sleeping');
    }
    final command = {
      'cmd': 'sleep.set',
      'minutes': minutes,
      'pin': ?optIntArg(args, 'pin'),
      'level': ?optIntArg(args, 'level'),
      'awake': ?optIntArg(args, 'awake'),
    };
    final (describe, devices) = await _overUsb(args, command, 'sleep settings');
    return {
      'node': describe['node'],
      'sleep': describe['sleep'],
      'devices': devices,
    };
  }

  /// `{id, minutes?}`: keeps a sleeping board awake for [minutes] (1 to
  /// 60, 10 by default), at once when it is awake, or when it next wakes.
  Future<Map<String, Object?>> wake(Map<String, Object?> args) async {
    final id = stringArg(args, 'id');
    final minutes = optIntArg(args, 'minutes') ?? 10;
    if (minutes < 1 || minutes > 60) {
      throw ApiError('invalid', 'minutes is 1 to 60');
    }
    await _board(id);
    final now = await _boards.keepAwake(id, minutes * 60);
    return {
      'id': id,
      'minutes': minutes,
      'told': now ? 'now' : 'when it wakes',
    };
  }

  /// `{id, file, sha256?}`: a wireless firmware update ([BoardUpdate]).
  Future<Map<String, Object?>> update(Map<String, Object?> args) =>
      BoardUpdate(_core, _boards, _board).run(args);

  Future<List<String>> _boardsNamed(Object? node) async => [
    if (node is String)
      for (final d in await DriftDeviceStore(_core.db).all())
        if (isBoardDriver(_core.registry[d.driverId]) &&
            d.stableId?.toLowerCase() == node.toLowerCase())
          d.id,
  ];

  /// A board device follows its board's new name: the one on this port, or
  /// the one known by the old name, so its events are not dropped.
  Future<void> _renameBoard(String port, Object? oldNode, String name) async {
    for (final d in await DriftDeviceStore(_core.db).all()) {
      if (!isBoardDriver(_core.registry[d.driverId])) continue;
      final onPort = d.host == port;
      final byName =
          oldNode is String &&
          d.stableId?.toLowerCase() == oldNode.toLowerCase();
      if (onPort || byName) {
        await _devices.updateDevice(
          d.id,
          (old) => old.copyWith(stableId: name),
        );
      }
    }
  }
}

/// The name a board keeps in its flash for [text]: lower case, words joined
/// by `_`, starting with a letter, at most 23 characters. Null when [text]
/// has no letter to start with.
String? boardNodeName(String text) {
  final words = text
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9_-]+'), '_')
      .replaceAll(RegExp(r'^[^a-z]+'), '')
      .replaceAll(RegExp(r'_+$'), '');
  if (words.isEmpty) return null;
  return words.length > 23 ? words.substring(0, 23) : words;
}
