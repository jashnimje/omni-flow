import 'dart:async';
import 'dart:io';

import 'api_error.dart';
import 'error_of.dart';
import 'engine_core.dart';
import 'nfc_tags.dart';
import '../dag/conditions.dart' show valuesEqual;
import '../devices/board.dart';
import '../devices/channels.dart';
import '../devices/device.dart';
import '../devices/device_service.dart';
import '../manifest/capability.dart' show eventKeyPattern;
import '../manifest/driver_registry.dart';
import '../storage/database.dart';
import '../template/template_renderer.dart';
import '../transports/udp_transport.dart';

/// What the engine does with OmniFlow boards as they talk to it: board
/// events, hellos, moves, and bringing a board to its configured pins.
class BoardRuntime {
  BoardRuntime(this._core, {this._capabilitiesChanged});

  final EngineCore _core;

  /// Called when a board's peripherals change what it offers, so flows that
  /// name its events load again.
  final Future<void> Function()? _capabilitiesChanged;

  OmniDatabase get _db => _core.db;
  DriverRegistry get _registry => _core.registry;
  DeviceService get _devices => _core.devices;
  void _emit(Map<String, Object?> event) => _core.emit(event);
  void _track(Future<void> work) => _core.track(work);

  final _provisioned = <String>{};
  final _boardUptime = <String, int>{};
  // Who waits for the next code from a board's receiver, by board and kind.
  final _learners = <(String, String), List<Completer<Map<String, Object?>>>>{};
  // How long to keep a sleeping board awake when it next says hello.
  final _wakeRequests = <String, int>{};
  final _provisioning = <String, Future<Map<String, Object?>>>{};
  final _provisionQueued = <String, Future<Map<String, Object?>>>{};

  /// The board [id] is to be set up again when the hub next sees it.
  void markNotSetUp(String id) => _provisioned.remove(id);

  /// Drops what this engine remembers about the board [id].
  void forget(String id) {
    _provisioned.remove(id);
    _boardUptime.remove(id);
    _track(DriftBoardDescribeStore(_db).remove(id).then((_) {}));
  }

  /// Asks the board [id] to describe itself and keeps the reply, so an
  /// offline board still shows what it last offered. Throws what the send
  /// throws, a [TransportTimeoutException] when the board does not answer.
  Future<Map<String, Object?>> describeBoard(String id) async {
    final reply = (await _devices.sendCommand(id, const {
      'cmd': 'describe',
    })).json;
    final describe = boardDescribeOf(reply ?? const {});
    if (describe.isNotEmpty) await _remember(id, describe);
    return describe;
  }

  /// A board's capabilities changed (a button saved or removed), so flows
  /// that name its events load again.
  Future<void> refreshCapabilities() async => _capabilitiesChanged?.call();

  /// Keeps the describe, the peripherals it lists as the board's `periph`
  /// setting, which [manifestFor] reads to give the board the events they
  /// raise, and the board's type as its [boardTypeSetting], which its pins
  /// are checked against.
  Future<void> rememberDescribe(String id, Map<String, Object?> describe) =>
      _remember(id, describe);

  Future<void> _remember(String id, Map<String, Object?> describe) async {
    await DriftBoardDescribeStore(_db)
        .put(id, describe, DateTime.now().toUtc());
    final periph = periphTypesOf(describe);
    final sleep = describe['sleep'];
    final minutes = sleep is Map && sleep['minutes'] is int
        ? sleep['minutes'] as int
        : null;
    final device = await DriftDeviceStore(_db).get(id);
    if (device == null) return;
    final type = describe['board'] is String ? describe['board'] : null;
    final typeChanged =
        type != null && device.settings[boardTypeSetting] != type;
    final periphChanged =
        periph != null && !valuesEqual(device.settings['periph'], periph);
    // A board that sleeps is kept as such, so it counts as online while it
    // sleeps on its schedule.
    final sleepChanged =
        describe.containsKey('key') &&
        device.settings[boardSleepSetting] != minutes;
    if (!periphChanged && !sleepChanged && !typeChanged) return;
    await _devices.updateDevice(id, (d) {
      final settings = {
        ...d.settings,
        'periph': ?periph,
        boardTypeSetting: ?type,
      };
      if (sleepChanged) {
        if (minutes == null) {
          settings.remove(boardSleepSetting);
        } else {
          settings[boardSleepSetting] = minutes;
        }
      }
      return d.copyWith(settings: settings);
    });
    if (periphChanged) await _capabilitiesChanged?.call();
  }

  /// Waits for the next code the board [id]'s receiver of [kind] (`ir` or
  /// `rf`) reports, as its `ir.received` or `rf.received` line.
  Future<Map<String, Object?>> nextCode(
    String id,
    String kind,
    Duration timeout,
  ) {
    final waiter = Completer<Map<String, Object?>>();
    final key = (id, kind);
    (_learners[key] ??= []).add(waiter);
    return waiter.future.timeout(
      timeout,
      onTimeout: () {
        _learners[key]?.remove(waiter);
        throw TransportTimeoutException(
          'no $kind code came in ${timeout.inSeconds} s: point the remote at '
          'the receiver and press the button',
        );
      },
    );
  }

  /// Keeps the sleeping board [id] awake for [seconds] once it next wakes,
  /// or at once when it is awake. Returns whether it was told now.
  Future<bool> keepAwake(String id, int seconds) async {
    final device = await _core.device(id);
    if (boardAsleepUntil(device) == null) {
      try {
        await _devices.sendCommand(id, {'cmd': 'sleep.hold', 's': seconds});
        _wakeRequests.remove(id);
        return true;
      } on TransportTimeoutException {
        // Asleep without saying so: it gets the hold when it next wakes.
      }
    }
    _wakeRequests[id] = seconds;
    return false;
  }

  /// Unsolicited board lines (button presses, knob turns) become
  /// `board.event`. Replies (ack, error, describe) are not events. A pin
  /// change, a hello or a boot from an OmniFlow board also updates that
  /// board's device. [from] is the sender's address for a UDP message.
  void boardEvent(Map<String, Object?> json, String? deviceId, [String? from]) {
    final type = json['event'];
    if (type is! String || const {'ack', 'error', 'describe'}.contains(type)) {
      return;
    }
    _emit({
      'event': 'board.event',
      'type': type,
      'node': json['node'],
      'deviceId': ?deviceId,
      'payload': json,
    });
    _track(_onBoardMessage(json, deviceId, from));
  }

  /// A board message over UDP counts only when it comes from the local
  /// network and from the address of a device the user added, so a stray or
  /// spoofed sender elsewhere cannot fire flows or change state.
  Future<void> udpBoardMessage(
    Map<String, Object?> json,
    InternetAddress from,
  ) async {
    if (!isLocalNetworkAddress(from)) return;
    final devices = await DriftDeviceStore(_db).all();
    final node = '${json['node']}'.toLowerCase();
    final candidates = devices
        .where((d) => d.host == from.address)
        .where(
          (d) =>
              !isBoardDriver(_registry[d.driverId]) ||
              d.stableId == null ||
              d.stableId!.toLowerCase() == node,
        )
        .toList();
    // Several devices can share one address (a hub, loopback fakes), and
    // the board's events belong to the one that is that node.
    final sender =
        candidates
            .where(
              (d) =>
                  d.stableId?.toLowerCase() == node ||
                  d.id == node.replaceAll('-', '_'),
            )
            .firstOrNull ??
        candidates.firstOrNull;
    if (sender == null) return;
    boardEvent(json, sender.id, from.address);
  }

  Future<void> _onBoardMessage(
    Map<String, Object?> json,
    String? deviceId,
    String? from,
  ) async {
    final type = json['event'];
    var device = deviceId != null
        ? await DriftDeviceStore(_db).get(deviceId)
        : await _boardByNode(json['node']);
    // Any line but its sleep line says a sleeping board is awake again.
    if (device != null && type != 'sleep' && device.state['asleep'] == true) {
      device = await _devices.mergeState(device.id, const {
        'asleep': false,
        'wakesAt': null,
      });
    }
    if (type == 'hello') return _onHello(json, device, from);
    if (device == null) return;
    final manifest = _registry[device.driverId];
    if (isBoardDriver(manifest)) await _onPartLine(device, json);
    final value = json['value'];
    final pin = type == 'pin.changed' && isBoardDriver(manifest)
        ? boardPinsOf(
            device,
            manifest!,
          ).where((p) => p.pin == json['pin']).firstOrNull
        : null;
    if (pin != null && value is num) {
      final logical = pin.stateValue(value);
      await _devices.mergeState(device.id, {pin.name: logical});
      final payload = {'pin': pin.pin, 'value': logical};
      for (final key in pin.eventKeys) {
        if (key.endsWith('.changed') ||
            key.endsWith(logical == true ? '.pressed' : '.released')) {
          _core.raiseEvent(device.id, key, payload);
        }
      }
      return;
    }
    // Only a board has a reader. Another device at the same address must not
    // fire a tag, as the nfc.scanned command refuses a non-board source.
    if (type == boardNfcEvent) {
      if (isBoardDriver(manifest)) await _onNfc(device, json);
      return;
    }
    // Lines the firmware or a v1 board sends on its own (boot, wifi,
    // button_press) are events on the board under their own name.
    if (type is String && eventKeyPattern.hasMatch(type)) {
      _core.raiseEvent(device.id, type, json);
    }
    if (isBoardDriver(manifest) && type == 'boot') {
      await provisionBoard(device.id);
    }
  }

  /// A sensor's reading becomes state, a receiver's code completes a learn
  /// and fires the saved button it matches, and a sleep line marks the
  /// board asleep until it wakes. Each line is also an event on the board
  /// under its own name, as every board line is.
  Future<void> _onPartLine(Device board, Map<String, Object?> json) async {
    final type = json['event'];
    if (type == 'sensor') {
      final state = sensorStateOf(json);
      if (state.isNotEmpty) await _devices.mergeState(board.id, state);
      return;
    }
    if (type == 'sleep') {
      final seconds = json['s'] is int ? json['s'] as int : 0;
      final wakes = DateTime.now().toUtc().add(Duration(seconds: seconds));
      await _devices.mergeState(board.id, {
        'asleep': true,
        'wakesAt': wakes.toIso8601String(),
      });
      _emit({
        'event': 'board.asleep',
        'device': board.id,
        'wakesAt': wakes.toIso8601String(),
      });
      return;
    }
    if (type != boardIrEvent && type != boardRfEvent) return;
    final code = boardCodeOf(json);
    if (code == null) return;
    final kind = code['kind'] as String;
    for (final waiter in _learners.remove((board.id, kind)) ?? const []) {
      if (!waiter.isCompleted) waiter.complete(code);
    }
    for (final b in boardButtonsOf(board)) {
      if (b.matches(json)) _core.raiseEvent(board.id, b.eventKey, code);
    }
  }

  /// The board's reader saw a tag. It goes the way `nfc.scanned` with the
  /// board as its source does: `scanned` on the tag thing with that UID,
  /// then `nfc.scanned` on the board. A line with no valid UID is dropped.
  Future<void> _onNfc(Device board, Map<String, Object?> json) async {
    final uid = normalizeUid(json['uid']);
    if (uid == null) return;
    await NfcTags(_core).scan(
      uid: uid,
      reader: (source: board.id, thing: board.id, event: boardNfcEvent),
      at: DateTime.now(),
    );
  }

  Future<Device?> _boardByNode(Object? node) async {
    if (node is! String) return null;
    for (final d in await DriftDeviceStore(_db).all()) {
      if (isBoardDriver(_registry[d.driverId]) &&
          d.stableId?.toLowerCase() == node.toLowerCase()) {
        return d;
      }
    }
    return null;
  }

  /// A board says hello at boot and every 30 seconds. A new board is
  /// reported as `board.found`. A known one gets its address updated if it
  /// moved, and its pins set up again when this engine has not set it up yet
  /// or the board has lost its setup (it reports how many pins are `set`, 0
  /// after a reboot). Otherwise a describe keeps this engine its event target.
  Future<void> _onHello(
    Map<String, Object?> json,
    Device? device,
    String? from,
  ) async {
    if (from == null) return;
    final port = json['port'] is int ? json['port'] as int : null;
    final node = '${json['node']}';
    if (device == null) {
      final board = _registry['omniflow_board'];
      final addPort = port == board?.transport.port ? null : port;
      _emit({
        'event': 'board.found',
        'node': json['node'],
        'board': json['board'],
        'host': from,
        'port': ?port,
        'add': {
          'id': node.toLowerCase().replaceAll('-', '_'),
          'name': node,
          'driver': 'omniflow_board',
          'host': from,
          'port': ?addPort,
          'stableId': node,
        },
      });
      return;
    }
    var d = device;
    final defaultPort = _registry[d.driverId]?.transport.port;
    final wantPort = port == defaultPort ? null : port;
    if (!isSerialHost(d.host) && (d.host != from || d.port != wantPort)) {
      // A hello is unauthenticated, so it only moves a board that no longer
      // answers where it was and does answer, as itself, at the new address.
      if (await _answersAs(d, d.host, d.port, node)) {
        if (d.host != from) {
          _emit({
            'event': 'board.conflict',
            'device': d.id,
            'node': node,
            'host': from,
          });
          return;
        }
      } else if (await _answersAs(d, from, wantPort, node)) {
        d = await _devices.updateDevice(
          d.id,
          (old) => Device(
            id: old.id,
            name: old.name,
            driverId: old.driverId,
            host: from,
            port: wantPort,
            room: old.room,
            stableId: old.stableId,
            settings: old.settings,
            state: old.state,
            lastSeen: old.lastSeen,
            favourite: old.favourite,
            order: old.order,
          ),
        );
        _emit({
          'event': 'board.moved',
          'device': d.id,
          'host': from,
          'port': ?wantPort,
        });
      } else {
        return;
      }
    }
    final hold = _wakeRequests.remove(d.id);
    if (hold != null) {
      try {
        await _devices.sendCommand(d.id, {'cmd': 'sleep.hold', 's': hold});
      } on TransportTimeoutException {
        _wakeRequests[d.id] = hold;
      }
    }
    final up = json['up'];
    final before = _boardUptime[d.id];
    if (up is int) _boardUptime[d.id] = up;
    final lostSetup =
        json['set'] == 0 && boardPinsOf(d, _registry[d.driverId]!).isNotEmpty;
    final rebooted = up is int && before != null && up < before;
    if (!_provisioned.contains(d.id) || lostSetup || rebooted) {
      await provisionBoard(d.id);
    } else {
      await describeBoard(d.id);
      await _devices.mergeState(d.id, const {});
    }
  }

  /// Whether a describe sent to [host] and [port] comes back from [node].
  Future<bool> _answersAs(Device d, String host, int? port, String node) async {
    final manifest = _registry[d.driverId];
    if (manifest == null) return false;
    try {
      final reply = await _core.boardChannel.send(
        ChannelRequest(
          // Its stable id, so a board with a key is asked signed.
          device: Device(
            id: d.id,
            name: d.name,
            driverId: d.driverId,
            host: host,
            port: port,
            stableId: d.stableId,
          ),
          manifest: manifest,
          command: const {'cmd': 'describe'},
          context: const TemplateContext(),
        ),
      );
      return '${reply.json?['node']}'.toLowerCase() == node.toLowerCase();
    } catch (_) {
      return false;
    }
  }

  /// Brings a board to its configured pins: checks them against what the
  /// board offers, sets each mode, restores outputs from the remembered
  /// state, starts watching inputs, and seeds their state. Safe to repeat.
  /// A call while a setup is running waits for it and then runs once more,
  /// so pins saved meanwhile reach the board.
  Future<Map<String, Object?>> provisionBoard(String id) {
    final running = _provisioning[id];
    if (running == null) return _startProvision(id);
    return _provisionQueued[id] ??= running
        .then((_) {}, onError: (Object _) {})
        .then((_) {
          _provisionQueued.remove(id);
          return _startProvision(id);
        });
  }

  Future<Map<String, Object?>> _startProvision(String id) {
    late final Future<Map<String, Object?>> started;
    started = _provision(id).whenComplete(() {
      if (identical(_provisioning[id], started)) _provisioning.remove(id);
    });
    _provisioning[id] = started;
    return started;
  }

  Future<Map<String, Object?>> _provision(String id) async {
    final device = await _core.device(id);
    final manifest = _registry[device.driverId];
    if (!isBoardDriver(manifest)) {
      throw ApiError('invalid', '$id is not an OmniFlow board');
    }
    final pins = boardPinsOf(device, manifest!);
    final describe = await describeBoard(id);
    final problems = pinsUnsupportedBy(pins, describe);
    if (problems.isNotEmpty) throw ApiError('invalid', problems.join('; '));
    // The board answered at the stored address, so its name is the truth,
    // also after a rename over USB.
    final node = describe['node'];
    if (node is String &&
        device.stableId?.toLowerCase() != node.toLowerCase()) {
      await _devices.updateDevice(id, (d) => d.copyWith(stableId: node));
    }
    final current = await _core.device(id);
    final seeded = <String, Object?>{};
    // One refused command does not stop the rest of the setup; every
    // refusal is reported at the end.
    final refused = <String>[];
    for (final command in pinSetupCommands(
      pins,
      current.state,
      current: pinsSetOnBoard(describe),
    )) {
      final Map<String, Object?>? reply;
      try {
        reply = (await _devices.sendCommand(id, command)).json;
      } on CommandFailedException catch (e) {
        refused.add('${command['cmd']} pin ${command['pin']}: ${e.message}');
        continue;
      }
      final value = reply?['value'];
      if ((command['cmd'] == 'pin.watch' || command['cmd'] == 'pin.write') &&
          value is num) {
        final pin = pins.firstWhere((p) => p.pin == command['pin']);
        seeded[pin.name] = pin.stateValue(value);
      }
    }
    // Each sensor reads as often as the device's sensorEvery setting says.
    final every = current.settings[boardSensorEverySetting];
    final periph = current.settings['periph'];
    if (every is Map && periph is List) {
      for (final MapEntry(:key, :value) in every.entries) {
        if (!periph.contains(key) || value is! int) continue;
        try {
          await _devices.sendCommand(id, {
            'cmd': 'sensor.every',
            'type': key,
            's': value,
          });
        } on CommandFailedException catch (e) {
          refused.add('sensor.every $key: ${e.message}');
        }
      }
    }
    final updated = await _devices.mergeState(id, seeded);
    if (refused.isNotEmpty) {
      throw ApiError('device_error', 'the board refused ${refused.join('; ')}');
    }
    _provisioned.add(id);
    return {
      'id': id,
      'board': describe['board'],
      'fw': describe['fw'],
      'pins': [for (final p in pins) p.name],
      'state': updated.state,
      'warnings': [
        ...boardKeyWarnings(describe),
        ...strappingPinWarnings(pins, describe),
      ],
    };
  }

  /// A board asleep is set up when it wakes and says hello, so it is not
  /// reported offline.
  Future<void> provisionQuietly(String id) async {
    try {
      await provisionBoard(id);
    } on BoardAsleepException {
      return;
    } catch (e) {
      _emit({'event': 'board.offline', 'device': id, ...errorFields(e)});
    }
  }
}
