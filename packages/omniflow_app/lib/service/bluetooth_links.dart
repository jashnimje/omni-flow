import 'dart:async';

import 'package:flutter/services.dart';
import 'package:omniflow_engine/omniflow_engine.dart';

import 'usb_links.dart';

/// The classic Bluetooth serial boards the phone is paired with (an HC-05,
/// an ESP32 running BluetoothSerial), through the service's omniflow/bt and
/// omniflow/bt_data channels. Their paths are `bt:<address>`.
class BluetoothLinks implements SerialLinks, DescribedSerialPorts {
  BluetoothLinks({MethodChannel? methods, EventChannel? events})
    : _methods = methods ?? const MethodChannel('omniflow/bt'),
      _events = events ?? const EventChannel('omniflow/bt_data');

  final MethodChannel _methods;
  final EventChannel _events;
  final _open = <String, _BtLink>{};
  StreamSubscription<Object?>? _sub;

  void _listen() {
    _sub ??= _events.receiveBroadcastStream().listen((raw) {
      if (raw is! Map) return;
      final path = '${raw['path']}';
      switch (raw['event']) {
        case 'data':
          if (raw['bytes'] case final Uint8List bytes) {
            _open[path]?._in.add(bytes);
          }
        case 'closed':
          _open.remove(path)?._ended();
      }
    }, onError: (Object _) {});
  }

  @override
  Future<List<Map<String, Object?>>> describePorts() async {
    try {
      final list = await _methods.invokeListMethod<Object?>('ports') ?? [];
      return [
        for (final p in list)
          if (p is Map) Map<String, Object?>.from(p),
      ];
    } on MissingPluginException {
      return const [];
    } on PlatformException {
      return const [];
    }
  }

  @override
  Future<List<String>> ports() async => [
    for (final p in await describePorts()) '${p['path']}',
  ];

  /// A Bluetooth serial port has no speed of its own: [baud] is the board's
  /// business, set in its sketch.
  @override
  Future<SerialLink> open(String path, int baud) async {
    _listen();
    try {
      await _methods
          .invokeMethod<void>('open', {'path': path})
          .timeout(const Duration(seconds: 20));
    } on PlatformException catch (e) {
      throw TransportTimeoutException(
        e.message ?? 'cannot connect to $path. Is it on and paired?',
      );
    } on TimeoutException {
      throw TransportTimeoutException('$path did not answer. Is it on?');
    }
    final link = _BtLink(path, _methods, () => _open.remove(path));
    _open[path] = link;
    return link;
  }
}

class _BtLink implements SerialLink {
  _BtLink(this.path, this._methods, this._forget);

  final String path;
  final MethodChannel _methods;
  final void Function() _forget;
  final _in = StreamController<List<int>>();
  var _closed = false;

  @override
  Stream<List<int>> get input => _in.stream;

  @override
  Future<void> write(List<int> bytes) async {
    if (_closed) throw const SerialPortClosed();
    try {
      await _methods.invokeMethod<void>('write', {
        'path': path,
        'bytes': Uint8List.fromList(bytes),
      });
    } on PlatformException catch (e) {
      throw TransportTimeoutException(e.message ?? '$path: write failed');
    }
  }

  /// A Bluetooth serial link has no reset lines.
  @override
  Future<void> setLines({bool? dtr, bool? rts}) async {}

  @override
  Future<void> setBaud(int baud) async {}

  void _ended() {
    if (_closed) return;
    _closed = true;
    _in.close();
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _forget();
    try {
      await _methods.invokeMethod<void>('close', {'path': path});
    } on Object {
      // Out of range already.
    }
    _ended();
  }
}

/// The phone's serial ports for the engine: its USB ports, which boards
/// are found and flashed on, and its paired Bluetooth serial boards, which
/// only the serial terminal opens.
class PhoneSerialLinks implements SerialLinks, DescribedSerialPorts {
  PhoneSerialLinks(this.usb, this.bluetooth);

  final UsbLinks usb;
  final BluetoothLinks bluetooth;

  /// USB only: discovery and the flasher never open a Bluetooth board.
  @override
  Future<List<String>> ports() => usb.ports();

  @override
  Future<SerialLink> open(String path, int baud) => path.startsWith('bt:')
      ? bluetooth.open(path, baud)
      : usb.open(path, baud);

  @override
  Future<List<Map<String, Object?>>> describePorts() async => [
    for (final p in await usb.describe())
      {
        'path': p['path'],
        'kind': 'usb',
        'name': p['name'],
        'maker': ?p['maker'],
      },
    ...await bluetooth.describePorts(),
  ];
}
