import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../devices/serial_channel.dart';
import 'udp_transport.dart' show TransportTimeoutException;

/// The serial ports of a Mac or a Linux computer, opened through the C
/// library: raw mode, any speed the adapter takes, and the DTR and RTS
/// lines an ESP board needs to reset into its bootloader. The `stty` path
/// the board driver uses sets the speed but cannot move those lines.
class NativeSerialPorts implements SerialLinks {
  const NativeSerialPorts();

  /// Whether this computer can open ports this way.
  static bool get supported => Platform.isMacOS || Platform.isLinux;

  @override
  Future<List<String>> ports() => desktopSerialPorts();

  @override
  Future<SerialLink> open(String path, int baud) =>
      NativeSerialLink.open(path, baud);
}

/// Whether [path] is a port a Bluetooth pairing made rather than a USB
/// cable: `/dev/cu.HC-05` on a Mac, `/dev/rfcomm0` on Linux.
bool isBluetoothPortPath(String path) {
  final name = path.split('/').last;
  if (name.startsWith('rfcomm')) return true;
  if (!name.startsWith('cu.')) return false;
  return !_usbNames.any(name.substring(3).startsWith);
}

const _usbNames = [
  'usbmodem',
  'usbserial',
  'wchusbserial',
  'SLAB_USBtoUART',
  'UART',
];

/// Ports a Mac always has that no board is on.
const _macSystemPorts = {
  'cu.Bluetooth-Incoming-Port',
  'cu.debug-console',
  'cu.wlan-debug',
};

/// The USB serial ports, then the Bluetooth serial ports a paired board
/// made: every `/dev/cu.*` on a Mac but its own, and `/dev/rfcomm*` on
/// Linux (made by binding a paired board with `rfcomm bind`).
Future<List<String>> desktopSerialPorts() async {
  if (!NativeSerialPorts.supported) return const [];
  final usb = await usbSerialPorts();
  final dev = Directory('/dev');
  final bluetooth = <String>[];
  try {
    await for (final entry in dev.list()) {
      final name = entry.path.split('/').last;
      final paired = Platform.isMacOS
          ? name.startsWith('cu.') && !_macSystemPorts.contains(name)
          : name.startsWith('rfcomm');
      if (paired && !usb.contains(entry.path)) bluetooth.add(entry.path);
    }
  } on FileSystemException {
    // No /dev listing: the USB ports are all there is.
  }
  return [...usb, ...bluetooth..sort()];
}

/// One open port. Bytes are read on a background isolate that waits in
/// `poll`, so an idle port costs nothing and closing never hangs.
class NativeSerialLink implements SerialLink {
  NativeSerialLink._(this.path, this._fd, this._stop);

  final String path;
  final int _fd;
  final Pointer<Int32> _stop;
  final _input = StreamController<List<int>>();
  ReceivePort? _bytes;
  ReceivePort? _exit;
  Isolate? _reader;
  var _closed = false;

  static Future<NativeSerialLink> open(String path, int baud) async {
    if (!NativeSerialPorts.supported) {
      throw TransportTimeoutException(
        'this computer cannot open serial ports here',
      );
    }
    final c = _Libc.instance;
    final fd = using((arena) {
      final name = path.toNativeUtf8(allocator: arena);
      return c.open(name, c.oRdwr | c.oNoctty | c.oNonblock);
    });
    if (fd < 0) {
      final errno = c.errno;
      throw TransportTimeoutException(
        errno == 13
            ? '$path is not allowed: on Linux add yourself to the dialout '
                  'group, then log in again'
            : errno == 16
            ? '$path is in use by another program'
            : 'cannot open $path (error $errno)',
      );
    }
    final stop = calloc<Int32>();
    final link = NativeSerialLink._(path, fd, stop);
    try {
      link._configure(baud);
      await link._startReader();
    } catch (_) {
      await link.close();
      rethrow;
    }
    return link;
  }

  @override
  Stream<List<int>> get input => _input.stream;

  void _configure(int baud) {
    final c = _Libc.instance;
    final ok = using((arena) {
      final t = arena<Uint8>(256);
      if (c.tcgetattr(_fd, t) != 0) return false;
      c.cfmakeraw(t);
      var flags = c.readCflag(t);
      flags |= c.clocal | c.cread;
      flags &= ~(c.hupcl | c.crtscts);
      c.writeCflag(t, flags);
      c.clearIxoff(t);
      if (Platform.isMacOS) {
        if (baud <= 230400) {
          c.setSpeed(t, baud);
          return c.tcsetattr(_fd, 0, t) == 0;
        }
        // The termios speed table stops at 230400 on a Mac. A placeholder
        // goes in and the real speed is set with IOSSIOSPEED after.
        c.setSpeed(t, 115200);
        if (c.tcsetattr(_fd, 0, t) != 0) return false;
        final speed = arena<UnsignedLong>()..value = baud;
        return c.ioctlLong(_fd, c.iossiospeed, speed) == 0;
      }
      final code = linuxSpeedCodes[baud];
      if (code == null) {
        throw TransportTimeoutException(
          '$baud baud is not a speed Linux sets here. Pick a standard one, '
          'like 115200',
        );
      }
      c.setSpeed(t, code);
      return c.tcsetattr(_fd, 0, t) == 0;
    });
    if (!ok) {
      throw TransportTimeoutException(
        'cannot set $path to $baud baud (error ${c.errno})',
      );
    }
  }

  Future<void> _startReader() async {
    final bytes = _bytes = ReceivePort();
    final exit = _exit = ReceivePort();
    bytes.listen((message) {
      if (message is TransferableTypedData) {
        if (!_input.isClosed) _input.add(message.materialize().asUint8List());
      } else {
        // The device went away (a cable pulled out) or the read failed.
        unawaited(close());
      }
    });
    _reader = await Isolate.spawn(
      _readLoop,
      (_fd, _stop.address, bytes.sendPort),
      onExit: exit.sendPort,
      debugName: 'serial $path',
    );
  }

  @override
  Future<void> write(List<int> bytes) async {
    if (_closed) throw const FileSystemException('serial port closed');
    final c = _Libc.instance;
    final buffer = calloc<Uint8>(bytes.length);
    try {
      buffer.asTypedList(bytes.length).setAll(0, bytes);
      var sent = 0;
      while (sent < bytes.length) {
        if (_closed) throw const FileSystemException('serial port closed');
        final n = c.write(_fd, buffer + sent, bytes.length - sent);
        if (n > 0) {
          sent += n;
          continue;
        }
        final errno = c.errno;
        if (n < 0 && errno != c.eagain && errno != 4) {
          throw FileSystemException('cannot write to $path (error $errno)');
        }
        // The adapter's buffer is full: let it drain.
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
    } finally {
      calloc.free(buffer);
    }
  }

  @override
  Future<void> setLines({bool? dtr, bool? rts}) async {
    if (_closed) throw const FileSystemException('serial port closed');
    final c = _Libc.instance;
    final ok = using((arena) {
      final bits = arena<Int32>();
      if (dtr != null && rts != null) {
        // Both at once, so the board never sees both lines low between the
        // two changes, which would hold it in reset with GPIO0 low.
        if (c.ioctl(_fd, c.tiocmget, bits) != 0) return false;
        var v = bits.value;
        v = dtr ? v | tiocmDtr : v & ~tiocmDtr;
        v = rts ? v | tiocmRts : v & ~tiocmRts;
        bits.value = v;
        return c.ioctl(_fd, c.tiocmset, bits) == 0;
      }
      for (final (on, bit) in [(dtr, tiocmDtr), (rts, tiocmRts)]) {
        if (on == null) continue;
        bits.value = bit;
        if (c.ioctl(_fd, on ? c.tiocmbis : c.tiocmbic, bits) != 0) {
          return false;
        }
      }
      return true;
    });
    if (!ok) {
      throw TransportTimeoutException(
        '$path cannot set its reset lines (error ${c.errno}). Hold BOOT '
        'and press RESET on the board instead',
      );
    }
  }

  @override
  Future<void> setBaud(int baud) async {
    if (_closed) throw const FileSystemException('serial port closed');
    _configure(baud);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _stop.value = 1;
    if (_reader != null) {
      // The reader wakes from poll within 100 ms and sees the flag.
      await _exit!.first.timeout(
        const Duration(seconds: 1),
        onTimeout: () => _reader!.kill(priority: Isolate.immediate),
      );
    }
    _bytes?.close();
    _exit?.close();
    _Libc.instance.close(_fd);
    calloc.free(_stop);
    await _input.close();
  }
}

/// TIOCM_DTR and TIOCM_RTS, the same on macOS and Linux.
const tiocmDtr = 0x002;
const tiocmRts = 0x004;

/// The termios speed codes of Linux, which are not the speeds themselves.
const linuxSpeedCodes = {
  300: 7,
  1200: 9,
  2400: 11,
  4800: 12,
  9600: 13,
  19200: 14,
  38400: 15,
  57600: 0x1001,
  115200: 0x1002,
  230400: 0x1003,
  460800: 0x1004,
  500000: 0x1005,
  576000: 0x1006,
  921600: 0x1007,
  1000000: 0x1008,
  1500000: 0x100A,
  2000000: 0x100B,
};

/// Waits for bytes on [args].$1 and sends them to [args].$3 until the
/// stop flag at [args].$2 is set or the port goes away.
void _readLoop((int, int, SendPort) args) {
  final (fd, stopAddress, out) = args;
  final c = _Libc.instance;
  final stop = Pointer<Int32>.fromAddress(stopAddress);
  final poll = calloc<Int32>(2);
  final buffer = calloc<Uint8>(4096);
  try {
    while (stop.value == 0) {
      poll[0] = fd;
      // events = POLLIN in the low half of the second int, revents 0.
      poll[1] = 1;
      final ready = c.poll(poll, 1, 100);
      if (ready < 0) {
        if (c.errno == 4) continue;
        break;
      }
      if (ready == 0) continue;
      final revents = (poll[1] >> 16) & 0xFFFF;
      // POLLERR, POLLHUP or POLLNVAL with nothing left to read.
      if (revents & 0x38 != 0 && revents & 1 == 0) break;
      final n = c.read(fd, buffer, 4096);
      if (n > 0) {
        out.send(
          TransferableTypedData.fromList([
            Uint8List.fromList(buffer.asTypedList(n)),
          ]),
        );
      } else if (n == 0) {
        break;
      } else if (c.errno != c.eagain && c.errno != 4) {
        break;
      }
    }
    if (stop.value == 0) out.send(null);
  } finally {
    calloc.free(poll);
    calloc.free(buffer);
  }
}

typedef _OpenC = Int32 Function(Pointer<Utf8>, Int32);
typedef _OpenD = int Function(Pointer<Utf8>, int);
typedef _FdC = Int32 Function(Int32);
typedef _FdD = int Function(int);
typedef _RwC = IntPtr Function(Int32, Pointer<Uint8>, Size);
typedef _RwD = int Function(int, Pointer<Uint8>, int);
typedef _IoctlC = Int32 Function(
  Int32,
  UnsignedLong,
  VarArgs<(Pointer<Int32>,)>,
);
typedef _IoctlD = int Function(int, int, Pointer<Int32>);
typedef _IoctlLongC = Int32 Function(
  Int32,
  UnsignedLong,
  VarArgs<(Pointer<UnsignedLong>,)>,
);
typedef _IoctlLongD = int Function(int, int, Pointer<UnsignedLong>);
typedef _TcgetC = Int32 Function(Int32, Pointer<Uint8>);
typedef _TcgetD = int Function(int, Pointer<Uint8>);
typedef _TcsetC = Int32 Function(Int32, Int32, Pointer<Uint8>);
typedef _TcsetD = int Function(int, int, Pointer<Uint8>);
typedef _RawC = Void Function(Pointer<Uint8>);
typedef _RawD = void Function(Pointer<Uint8>);
typedef _SpeedMacC = Int32 Function(Pointer<Uint8>, UnsignedLong);
typedef _SpeedLinuxC = Int32 Function(Pointer<Uint8>, Uint32);
typedef _SpeedD = int Function(Pointer<Uint8>, int);
typedef _PollC = Int32 Function(Pointer<Int32>, UnsignedLong, Int32);
typedef _PollD = int Function(Pointer<Int32>, int, int);
typedef _ErrnoC = Pointer<Int32> Function();

/// The C library calls a serial port needs, with the constants that differ
/// between macOS and Linux.
class _Libc {
  _Libc._() : _lib = DynamicLibrary.process() {
    final mac = Platform.isMacOS;
    open = _lib.lookupFunction<_OpenC, _OpenD>('open');
    close = _lib.lookupFunction<_FdC, _FdD>('close');
    read = _lib.lookupFunction<_RwC, _RwD>('read');
    write = _lib.lookupFunction<_RwC, _RwD>('write');
    ioctl = _lib.lookupFunction<_IoctlC, _IoctlD>('ioctl');
    ioctlLong = _lib.lookupFunction<_IoctlLongC, _IoctlLongD>('ioctl');
    tcgetattr = _lib.lookupFunction<_TcgetC, _TcgetD>('tcgetattr');
    tcsetattr = _lib.lookupFunction<_TcsetC, _TcsetD>('tcsetattr');
    cfmakeraw = _lib.lookupFunction<_RawC, _RawD>('cfmakeraw');
    final ispeed = mac
        ? _lib.lookupFunction<_SpeedMacC, _SpeedD>('cfsetispeed')
        : _lib.lookupFunction<_SpeedLinuxC, _SpeedD>('cfsetispeed');
    final ospeed = mac
        ? _lib.lookupFunction<_SpeedMacC, _SpeedD>('cfsetospeed')
        : _lib.lookupFunction<_SpeedLinuxC, _SpeedD>('cfsetospeed');
    setSpeed = (t, speed) {
      ispeed(t, speed);
      ospeed(t, speed);
    };
    poll = _lib.lookupFunction<_PollC, _PollD>('poll');
    _errno = _lib.lookupFunction<_ErrnoC, _ErrnoC>(
      mac ? '__error' : '__errno_location',
    );
    oRdwr = 2;
    oNoctty = mac ? 0x20000 : 0x100;
    oNonblock = mac ? 0x4 : 0x800;
    eagain = mac ? 35 : 11;
    // tcflag_t is 8 bytes on a Mac and 4 on Linux, so c_cflag is the third
    // field at 16 or 8.
    _flagSize = mac ? 8 : 4;
    clocal = mac ? 0x8000 : 0x800;
    cread = mac ? 0x800 : 0x80;
    hupcl = mac ? 0x4000 : 0x400;
    crtscts = mac ? 0x30000 : 0x80000000;
    _ixoff = mac ? 0x400 : 0x1000;
    tiocmget = mac ? 0x4004746A : 0x5415;
    tiocmset = mac ? 0x8004746D : 0x5418;
    tiocmbis = mac ? 0x8004746C : 0x5416;
    tiocmbic = mac ? 0x8004746B : 0x5417;
    iossiospeed = 0x80085402;
  }

  static final instance = _Libc._();

  final DynamicLibrary _lib;
  late final _OpenD open;
  late final _FdD close;
  late final _RwD read;
  late final _RwD write;
  late final _IoctlD ioctl;
  late final _IoctlLongD ioctlLong;
  late final _TcgetD tcgetattr;
  late final _TcsetD tcsetattr;
  late final _RawD cfmakeraw;
  late final void Function(Pointer<Uint8>, int) setSpeed;
  late final _PollD poll;
  late final _ErrnoC _errno;
  late final int oRdwr;
  late final int oNoctty;
  late final int oNonblock;
  late final int eagain;
  late final int _flagSize;
  late final int clocal;
  late final int cread;
  late final int hupcl;
  late final int crtscts;
  late final int _ixoff;
  late final int tiocmget;
  late final int tiocmset;
  late final int tiocmbis;
  late final int tiocmbic;
  late final int iossiospeed;

  int get errno => _errno().value;

  int readCflag(Pointer<Uint8> t) =>
      _flagSize == 8 ? t.cast<Uint64>()[2] : t.cast<Uint32>()[2];

  void writeCflag(Pointer<Uint8> t, int value) {
    if (_flagSize == 8) {
      t.cast<Uint64>()[2] = value;
    } else {
      t.cast<Uint32>()[2] = value & 0xFFFFFFFF;
    }
  }

  void clearIxoff(Pointer<Uint8> t) {
    if (_flagSize == 8) {
      t.cast<Uint64>()[0] &= ~_ixoff;
    } else {
      t.cast<Uint32>()[0] &= ~_ixoff;
    }
  }
}
