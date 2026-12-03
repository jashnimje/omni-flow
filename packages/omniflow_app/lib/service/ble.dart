import 'dart:async';
import 'dart:typed_data';

import 'package:universal_ble/universal_ble.dart';

import '../tools/ble/adverts.dart';

/// Whether the phone or computer can scan for BLE now, and if not, why.
enum BleReady { ready, off, denied, unsupported }

/// A serial line over BLE (the UART service): bytes from the board, and
/// bytes to it in pieces the link takes.
abstract interface class BleUartLink {
  Stream<List<int>> get input;

  Future<void> write(List<int> bytes);

  Future<void> close();
}

/// The phone's or computer's BLE radio, as the scanner and the BLE
/// terminal use it.
abstract interface class BleRadio {
  /// Asks for the permission it needs and says whether scanning can start.
  Future<BleReady> prepare();

  /// Every advertisement heard, until the listener cancels.
  Stream<BleAdvert> scan();

  /// Connects to [id] and opens its UART service.
  Future<BleUartLink> connectUart(String id);
}

/// For tests and platforms with no BLE.
class NoBleRadio implements BleRadio {
  const NoBleRadio();

  @override
  Future<BleReady> prepare() async => BleReady.unsupported;

  @override
  Stream<BleAdvert> scan() => const Stream.empty();

  @override
  Future<BleUartLink> connectUart(String id) =>
      throw StateError('no Bluetooth here');
}

/// BLE through the universal_ble plugin: Android, iOS, macOS, Windows and
/// Linux.
class PluginBleRadio implements BleRadio {
  const PluginBleRadio();

  @override
  Future<BleReady> prepare() async {
    try {
      var state = await UniversalBle.getBluetoothAvailabilityState();
      if (state == AvailabilityState.unsupported) return BleReady.unsupported;
      if (!await UniversalBle.hasPermissions(withAndroidFineLocation: true)) {
        try {
          await UniversalBle.requestPermissions(withAndroidFineLocation: true);
        } on Object {
          return BleReady.denied;
        }
        state = await UniversalBle.getBluetoothAvailabilityState();
      }
      return switch (state) {
        AvailabilityState.poweredOn => BleReady.ready,
        AvailabilityState.unauthorized => BleReady.denied,
        AvailabilityState.unsupported => BleReady.unsupported,
        _ => BleReady.off,
      };
    } on Object {
      return BleReady.unsupported;
    }
  }

  @override
  Stream<BleAdvert> scan() {
    late final StreamController<BleAdvert> out;
    StreamSubscription<BleDevice>? sub;
    out = StreamController<BleAdvert>(
      onListen: () async {
        sub = UniversalBle.scanStream.listen(
          (d) => out.add(advertOf(d)),
          onError: out.addError,
        );
        try {
          await UniversalBle.startScan();
        } on Object catch (e) {
          out.addError(e);
        }
      },
      onCancel: () async {
        await sub?.cancel();
        try {
          await UniversalBle.stopScan();
        } on Object {
          // Bluetooth turned off meanwhile: nothing is scanning.
        }
      },
    );
    return out.stream;
  }

  static BleAdvert advertOf(BleDevice d) => BleAdvert(
    id: d.deviceId,
    name: d.name,
    rssi: d.rssi,
    connectable: d.connectable,
    services: [for (final s in d.services) s.toLowerCase()],
    manufacturer: {
      for (final m in d.manufacturerDataList) m.companyId: m.payload,
    },
    serviceData: {
      for (final MapEntry(:key, :value) in d.serviceData.entries)
        key.toLowerCase(): value,
    },
  );

  @override
  Future<BleUartLink> connectUart(String id) async {
    await UniversalBle.connect(id, timeout: const Duration(seconds: 15));
    try {
      final services = await UniversalBle.discoverServices(id);
      final uart = services
          .where((s) => s.uuid.toLowerCase() == nordicUartService)
          .firstOrNull;
      if (uart == null) {
        throw StateError('this device has no serial over BLE service');
      }
      final mtu = await UniversalBle.requestMtu(id, 247).catchError((_) => 23);
      final input = UniversalBle.characteristicValueStream(id, nordicUartTx);
      await UniversalBle.subscribeNotifications(
        id,
        nordicUartService,
        nordicUartTx,
      );
      return _PluginUart(id, input, (mtu - 3).clamp(20, 244));
    } catch (_) {
      await UniversalBle.disconnect(id);
      rethrow;
    }
  }
}

class _PluginUart implements BleUartLink {
  _PluginUart(this.id, this._input, this.chunk);

  final String id;
  final Stream<Uint8List> _input;

  /// The most bytes one write carries.
  final int chunk;

  @override
  Stream<List<int>> get input => _input;

  @override
  Future<void> write(List<int> bytes) async {
    for (var i = 0; i < bytes.length; i += chunk) {
      final end = (i + chunk).clamp(0, bytes.length);
      await UniversalBle.write(
        id,
        nordicUartService,
        nordicUartRx,
        Uint8List.fromList(bytes.sublist(i, end)),
        withoutResponse: true,
      );
    }
  }

  @override
  Future<void> close() async {
    try {
      await UniversalBle.unsubscribe(id, nordicUartService, nordicUartTx);
    } on Object {
      // Gone already.
    }
    await UniversalBle.disconnect(id);
  }
}
