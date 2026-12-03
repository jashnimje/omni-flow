import 'dart:async';

import 'package:omniflow_engine/src/devices/device.dart';
import 'package:omniflow_engine/src/devices/device_service.dart';
import 'package:omniflow_engine/src/manifest/driver_registry.dart';
import 'package:omniflow_engine/src/lights/light_rig.dart';

/// One command a runtime sent to a light.
typedef Sent = ({
  String id,
  String capability,
  Map<String, Object?> params,
  String by,
});

/// Lights on the built-in drivers, kept in memory: a command updates the
/// light's state the way the engine's optimistic state does, and every
/// change is told with who made it, as the device service tells it.
class FakeLightBus implements LightBus {
  FakeLightBus() : registry = DriverRegistry.withBuiltIns();

  final DriverRegistry registry;
  final devices = <String, Device>{};
  final sent = <Sent>[];
  final _changes = StreamController<DeviceStateChanged>.broadcast(sync: true);

  /// Ids whose next sends fail, as a light that does not answer.
  final failing = <String, int>{};

  void add(
    String id,
    String driver, {
    Map<String, Object?> state = const {},
    String? name,
    Map<String, Object?> settings = const {},
  }) {
    devices[id] = Device(
      id: id,
      name: name ?? id,
      driverId: driver,
      host: '127.0.0.1',
      state: state,
      settings: settings,
    );
  }

  @override
  Future<LightRig?> light(String id) async {
    final d = devices[id];
    return d == null ? null : LightRig.of(d, registry[d.driverId]);
  }

  @override
  Future<void> send(
    String id,
    String capability,
    Map<String, Object?> params, {
    required String by,
  }) async {
    if ((failing[id] ?? 0) > 0) {
      failing[id] = failing[id]! - 1;
      throw StateError('$id did not answer');
    }
    sent.add((id: id, capability: capability, params: params, by: by));
    final d = devices[id]!;
    final cap = registry[d.driverId]!.capability(capability)!;
    final key = stateKeyOf(cap.stateJsonPath);
    final state = {...d.state};
    if (key != null && params.containsKey('value')) {
      state[key] = params['value'];
    }
    if (capability == 'rgb') {
      state
        ..['r'] = params['r']
        ..['g'] = params['g']
        ..['b'] = params['b'];
    }
    change(id, state, by: by);
  }

  /// The light [id] now has [state], changed by [by] (null: it reported
  /// it itself).
  void change(String id, Map<String, Object?> state, {String? by}) {
    final d = devices[id]!;
    final updated = Device(
      id: d.id,
      name: d.name,
      driverId: d.driverId,
      host: d.host,
      state: state,
      settings: d.settings,
    );
    devices[id] = updated;
    _changes.add(DeviceStateChanged(updated, by: by));
  }

  @override
  Stream<DeviceStateChanged> get changes => _changes.stream;

  List<Sent> to(String id) => [
    for (final s in sent)
      if (s.id == id) s,
  ];
}

/// A sleep that takes no time and records each wait, so a fade's pace
/// can be read back.
class RecordingSleep {
  final waits = <Duration>[];

  /// Runs before each wait returns, for a test to act mid-fade.
  void Function(int index)? onWait;

  Future<void> call(Duration d) async {
    waits.add(d);
    onWait?.call(waits.length - 1);
    await Future<void>.delayed(Duration.zero);
  }

  Duration get total => waits.fold(Duration.zero, (a, b) => a + b);
}
