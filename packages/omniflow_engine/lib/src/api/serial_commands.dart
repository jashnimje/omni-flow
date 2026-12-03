import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'api_error.dart';
import 'command_args.dart';
import 'engine_core.dart';
import '../devices/serial_channel.dart';
import '../transports/native_serial.dart';
import '../transports/udp_transport.dart' show TransportTimeoutException;

/// Ports a platform describes beyond their path: the phone's USB adapters
/// with their maker, and the Bluetooth boards it is paired with.
abstract interface class DescribedSerialPorts {
  /// Each port as `{path, kind: usb | bluetooth, name?, maker?}`.
  Future<List<Map<String, Object?>>> describePorts();
}

/// A serial terminal on any port: a USB board, or a Bluetooth serial board
/// (HC-05, an ESP32 running BluetoothSerial). A port opened here is the
/// terminal's alone until it is closed, so no board poll reads its bytes.
/// What arrives goes out as `serial.data` events, base64 in `data`, a few
/// times a second.
class SerialCommands {
  SerialCommands(this._core, {SerialLinks? desktop})
    : _desktop =
          desktop ??
          (NativeSerialPorts.supported ? const NativeSerialPorts() : null);

  final EngineCore _core;
  final SerialLinks? _desktop;
  final _open = <String, _Session>{};

  /// How long a batch of bytes waits before it goes out as one event.
  static const batch = Duration(milliseconds: 40);

  /// The speeds the terminal offers. Any other is passed through as asked.
  static const bauds = [
    300,
    1200,
    2400,
    4800,
    9600,
    19200,
    38400,
    57600,
    74880,
    115200,
    230400,
    250000,
    460800,
    921600,
  ];

  Future<Map<String, Object?>> ports(Map<String, Object?> args) async {
    final links = _core.serial.links;
    final out = <Map<String, Object?>>[];
    if (links is DescribedSerialPorts) {
      out.addAll(await (links as DescribedSerialPorts).describePorts());
    } else if (links != null) {
      for (final p in await links.ports()) {
        out.add({'path': p, 'kind': 'usb'});
      }
    }
    final desktop = _desktop;
    final paths = desktop == null
        ? await usbSerialPorts()
        : await desktop.ports();
    for (final p in paths) {
      final bluetooth = isBluetoothPortPath(p);
      out.add({
        'path': p,
        'kind': bluetooth ? 'bluetooth' : 'usb',
        'name': _deviceName(p),
      });
    }
    return {
      'ports': [
        for (final p in out) {...p, 'open': _open.containsKey(p['path'])},
      ],
      'bauds': bauds,
    };
  }

  /// `/dev/cu.usbserial-0001` -> `usbserial-0001`, `/dev/cu.HC-05` ->
  /// `HC-05`.
  static String _deviceName(String path) {
    final name = path.split('/').last;
    return name.startsWith('cu.') ? name.substring(3) : name;
  }

  /// `{port, baud?, dtr?, rts?}`: opens [port] for the terminal. Opening a
  /// port the terminal has open already starts it again at the new speed.
  Future<Map<String, Object?>> open(Map<String, Object?> args) async {
    final port = stringArg(args, 'port');
    final baud = optIntArg(args, 'baud') ?? 115200;
    if (baud < 50 || baud > 4000000) {
      throw ApiError('invalid', 'baud is a speed like 9600 or 115200');
    }
    await _open.remove(port)?.close('opened again');
    final opener = _openerFor(port);
    final ready = Completer<void>();
    final session = _Session(port, _core);
    // The port is held for as long as the session lasts, so the board
    // driver and the flasher leave it alone.
    final held = _core.serial.exclusive(port, () async {
      final SerialLink link;
      try {
        link = await opener.open(port, baud);
      } catch (e) {
        ready.completeError(e);
        return;
      }
      session.start(link);
      ready.complete();
      await session.done;
    });
    unawaited(
      held.catchError((Object e) {
        if (!ready.isCompleted) ready.completeError(e);
      }),
    );
    try {
      await ready.future;
    } on TransportTimeoutException catch (e) {
      throw ApiError('unreachable', e.message);
    } on FileSystemException catch (e) {
      throw ApiError('unreachable', e.message);
    }
    _open[port] = session;
    unawaited(
      session.done.then((_) {
        if (identical(_open[port], session)) _open.remove(port);
      }),
    );
    final dtr = args['dtr'];
    final rts = args['rts'];
    if (dtr is bool || rts is bool) {
      await session.link!.setLines(
        dtr: dtr is bool ? dtr : null,
        rts: rts is bool ? rts : null,
      );
    }
    return {'port': port, 'baud': baud};
  }

  /// `{port, text? | data?}`: sends [text] as UTF-8, or base64 [data] as
  /// bytes, to the open port.
  Future<Map<String, Object?>> write(Map<String, Object?> args) async {
    final session = _session(args);
    final bytes = _bytesOf(args);
    try {
      await session.link!.write(bytes).timeout(const Duration(seconds: 5));
    } on TimeoutException {
      throw ApiError('unreachable', '${session.port} is not taking bytes');
    } on Object catch (e) {
      throw ApiError('unreachable', '${session.port}: $e');
    }
    return {'port': session.port, 'bytes': bytes.length};
  }

  /// `{port, baud?, dtr?, rts?}`: changes the speed or the lines of an open
  /// port. DTR and RTS reset most boards.
  Future<Map<String, Object?>> set(Map<String, Object?> args) async {
    final session = _session(args);
    final baud = optIntArg(args, 'baud');
    final dtr = args['dtr'];
    final rts = args['rts'];
    try {
      if (baud != null) await session.link!.setBaud(baud);
      if (dtr is bool || rts is bool) {
        await session.link!.setLines(
          dtr: dtr is bool ? dtr : null,
          rts: rts is bool ? rts : null,
        );
      }
    } on Object catch (e) {
      throw ApiError('device_error', '${session.port}: $e');
    }
    return {'port': session.port, 'baud': ?baud};
  }

  Future<Map<String, Object?>> close(Map<String, Object?> args) async {
    final port = stringArg(args, 'port');
    final session = _open.remove(port);
    await session?.close('closed');
    return {'port': port, 'closed': session != null};
  }

  /// `{port, baud?, text? | data?, waitMs?}`: opens [port], sends the text,
  /// collects what comes back for [waitMs] and closes it again, for the
  /// command line and for one-off checks.
  Future<Map<String, Object?>> send(Map<String, Object?> args) async {
    final port = stringArg(args, 'port');
    if (_open.containsKey(port)) {
      throw ApiError('invalid', '$port is open in the terminal');
    }
    final wait = Duration(
      milliseconds: (optIntArg(args, 'waitMs') ?? 1500).clamp(0, 60000),
    );
    final bytes = args['text'] == null && args['data'] == null
        ? const <int>[]
        : _bytesOf(args);
    final opener = _openerFor(port);
    final received = <int>[];
    await _core.serial.exclusive(port, () async {
      final SerialLink link;
      try {
        link = await opener.open(port, optIntArg(args, 'baud') ?? 115200);
      } on TransportTimeoutException catch (e) {
        throw ApiError('unreachable', e.message);
      }
      final sub = link.input.listen(received.addAll);
      try {
        if (bytes.isNotEmpty) await link.write(bytes);
        await Future<void>.delayed(wait);
      } finally {
        await sub.cancel();
        await link.close();
      }
    });
    return {
      'port': port,
      'sent': bytes.length,
      'text': utf8.decode(received, allowMalformed: true),
      'data': base64.encode(received),
    };
  }

  List<int> _bytesOf(Map<String, Object?> args) {
    final text = args['text'];
    final data = args['data'];
    if (text is String && data == null) return utf8.encode(text);
    if (data is String && text == null) {
      try {
        return base64.decode(data);
      } on FormatException {
        throw ApiError('invalid', 'data is base64');
      }
    }
    throw ApiError('invalid', 'needs text or data (base64)');
  }

  _Session _session(Map<String, Object?> args) {
    final port = stringArg(args, 'port');
    final session = _open[port];
    if (session == null || session.link == null) {
      throw ApiError('not_found', '$port is not open: open it first');
    }
    return session;
  }

  SerialLinks _openerFor(String port) {
    final links = _core.serial.links;
    if (port.startsWith('usb:') || port.startsWith('bt:')) {
      if (links == null) {
        throw ApiError('invalid', '$port is a port of another device');
      }
      return links;
    }
    final desktop = _desktop;
    if (desktop == null || !port.startsWith('/dev/')) {
      throw ApiError('invalid', 'this engine cannot open $port');
    }
    if (!File(port).existsSync()) {
      throw ApiError('not_found', 'no serial port $port: is it plugged in?');
    }
    return desktop;
  }

  /// Closes every terminal port, when the engine stops.
  Future<void> closeAll() async {
    for (final s in _open.values.toList()) {
      await s.close('engine stopped');
    }
    _open.clear();
  }
}

class _Session {
  _Session(this.port, this._core);

  final String port;
  final EngineCore _core;
  SerialLink? link;
  final _done = Completer<void>();
  final _pending = <int>[];
  Timer? _flush;
  StreamSubscription<List<int>>? _input;

  Future<void> get done => _done.future;

  void start(SerialLink link) {
    this.link = link;
    _input = link.input.listen(
      (bytes) {
        _pending.addAll(bytes);
        if (_pending.length >= 4096) {
          _send();
        } else {
          _flush ??= Timer(SerialCommands.batch, _send);
        }
      },
      onDone: () => close('the port went away'),
      onError: (Object e) => close('the port went away'),
    );
  }

  void _send() {
    _flush?.cancel();
    _flush = null;
    if (_pending.isEmpty) return;
    _core.emit({
      'event': 'serial.data',
      'port': port,
      'data': base64.encode(_pending),
    });
    _pending.clear();
  }

  Future<void> close(String why) async {
    if (_done.isCompleted) return;
    _send();
    await _input?.cancel();
    try {
      await link?.close();
    } on Object {
      // Unplugged already.
    }
    _core.emit({'event': 'serial.closed', 'port': port, 'reason': why});
    _done.complete();
  }
}
