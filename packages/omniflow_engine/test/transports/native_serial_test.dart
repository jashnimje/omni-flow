@TestOn('mac-os || linux')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:omniflow_engine/src/transports/native_serial.dart';
import 'package:test/test.dart';

typedef _OpenptC = Int32 Function(Int32);
typedef _OpenptD = int Function(int);
typedef _PtsnameC = Pointer<Utf8> Function(Int32);
typedef _PtsnameD = Pointer<Utf8> Function(int);
typedef _RwC = IntPtr Function(Int32, Pointer<Uint8>, Size);
typedef _RwD = int Function(int, Pointer<Uint8>, int);
typedef _CloseC = Int32 Function(Int32);
typedef _CloseD = int Function(int);

/// A pseudo terminal: the link opens its slave end as if it were a board's
/// port, and the test plays the board on the master end.
class _Pty {
  _Pty() {
    final lib = DynamicLibrary.process();
    final openpt = lib.lookupFunction<_OpenptC, _OpenptD>('posix_openpt');
    final grant = lib.lookupFunction<_OpenptC, _OpenptD>('grantpt');
    final unlock = lib.lookupFunction<_OpenptC, _OpenptD>('unlockpt');
    final ptsname = lib.lookupFunction<_PtsnameC, _PtsnameD>('ptsname');
    _read = lib.lookupFunction<_RwC, _RwD>('read');
    _write = lib.lookupFunction<_RwC, _RwD>('write');
    _close = lib.lookupFunction<_CloseC, _CloseD>('close');
    final noctty = Platform.isMacOS ? 0x20000 : 0x100;
    master = openpt(2 | noctty);
    expect(master, greaterThanOrEqualTo(0));
    expect(grant(master), 0);
    expect(unlock(master), 0);
    slave = ptsname(master).toDartString();
  }

  late final int master;
  late final String slave;
  late final _RwD _read;
  late final _RwD _write;
  late final _CloseD _close;

  void send(List<int> bytes) {
    final p = calloc<Uint8>(bytes.length);
    p.asTypedList(bytes.length).setAll(0, bytes);
    expect(_write(master, p, bytes.length), bytes.length);
    calloc.free(p);
  }

  List<int> take(int max) {
    final p = calloc<Uint8>(max);
    final n = _read(master, p, max);
    final out = n > 0 ? List<int>.of(p.asTypedList(n)) : <int>[];
    calloc.free(p);
    return out;
  }

  void close() => _close(master);
}

void main() {
  test('reads and writes a port in raw mode, and closes promptly', () async {
    final pty = _Pty();
    addTearDown(pty.close);
    final link = await NativeSerialLink.open(pty.slave, 115200);
    final got = StringBuffer();
    final heard = Completer<void>();
    link.input.listen((b) {
      got.write(latin1.decode(b));
      if (got.toString().contains('ready\n') && !heard.isCompleted) {
        heard.complete();
      }
    });
    pty.send(utf8.encode('temp: 21.5\nready\n'));
    await heard.future.timeout(const Duration(seconds: 3));
    expect(got.toString(), 'temp: 21.5\nready\n');

    await link.write(utf8.encode('led on\r\n'));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    // Raw mode: the CR LF arrives as sent, with no translation.
    expect(pty.take(64), utf8.encode('led on\r\n'));

    final watch = Stopwatch()..start();
    await link.close();
    expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
    await expectLater(link.write([1]), throwsA(isA<FileSystemException>()));
  });

  test('a port that is not there says so', () async {
    await expectLater(
      NativeSerialLink.open('/dev/omniflow-no-such-port', 9600),
      throwsA(anything),
    );
  });

  test('Bluetooth ports are told apart from USB ones', () {
    expect(isBluetoothPortPath('/dev/cu.usbmodem1101'), isFalse);
    expect(isBluetoothPortPath('/dev/cu.usbserial-0001'), isFalse);
    expect(isBluetoothPortPath('/dev/cu.wchusbserial1420'), isFalse);
    expect(isBluetoothPortPath('/dev/cu.HC-05'), isTrue);
    expect(isBluetoothPortPath('/dev/rfcomm0'), isTrue);
    expect(isBluetoothPortPath('/dev/ttyUSB0'), isFalse);
  });

  test('Linux speed codes cover the flashing speeds', () {
    expect(linuxSpeedCodes[115200], 0x1002);
    expect(linuxSpeedCodes[460800], 0x1004);
    expect(linuxSpeedCodes[921600], 0x1007);
  });
}
