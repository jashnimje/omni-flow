import 'dart:io';
import 'dart:typed_data';

import 'api_error.dart';
import 'command_args.dart';
import 'engine_core.dart';
import '../devices/flash/esp_rom.dart';
import '../devices/flash/stk500.dart';
import '../devices/serial_channel.dart';
import '../transports/native_serial.dart';
import '../transports/udp_transport.dart' show TransportTimeoutException;

/// Writing firmware to a board on a USB cable: the ports, a flash of one
/// file or several at their addresses, and erasing a chip. A phone opens
/// its own USB ports, and a Mac or Linux computer its serial ports, each
/// with the DTR and RTS lines a flash needs.
class FlashCommands {
  FlashCommands(this._core, {SerialLinks? desktop})
    : _desktop =
          desktop ??
          (NativeSerialPorts.supported ? const NativeSerialPorts() : null);

  final EngineCore _core;
  final SerialLinks? _desktop;

  /// The chips `board.flash` writes, and the file each takes. `esp` writes
  /// whichever ESP chip is on the port.
  static const chips = {
    'esp':
        'any ESP chip, found on the port: a .bin made for address 0 '
        '(arduino-cli --export-binaries gives the merged one), or several '
        'files at their addresses',
    'esp32': 'an ESP32',
    'esp32s2': 'an ESP32-S2',
    'esp32s3': 'an ESP32-S3',
    'esp32c3': 'an ESP32-C3',
    'esp32c6': 'an ESP32-C6',
    'esp8266': 'an ESP8266',
    'uno': 'an Arduino Uno or Nano, from an Intel .hex',
  };

  /// The serial ports a board can be flashed or set up on: the phone's USB
  /// ports, and a computer's USB serial ports.
  Future<Map<String, Object?>> ports(Map<String, Object?> args) async {
    final phone = await _core.serial.links?.ports() ?? const <String>[];
    final desktop = _desktop == null
        ? await usbSerialPorts()
        : [
            for (final p in await _desktop.ports())
              if (!isBluetoothPortPath(p)) p,
          ];
    return {
      'ports': [...desktop, ...phone],
      'canFlash': _core.serial.links != null || _desktop != null,
    };
  }

  /// `{port, chip?, file? | images: [{file, offset}], erase?, flashSize?}`:
  /// writes firmware to the board on the USB [port], then starts it.
  /// `erase` first erases the whole chip, so nothing of the old program or
  /// its saved settings stays. Progress goes out as `board.flashProgress`
  /// events.
  Future<Map<String, Object?>> flash(Map<String, Object?> args) async {
    final port = stringArg(args, 'port');
    final chip = optStringArg(args, 'chip') ?? 'esp';
    if (!chips.containsKey(chip)) {
      throw ApiError(
        'invalid',
        'chip must be ${chips.keys.join(', ')}. A Pico W is flashed with its '
            'BOOTSEL drive',
      );
    }
    final images = await _images(args, chip);
    final erase = args['erase'] == true;
    if (chip == 'uno' && erase) {
      throw ApiError('invalid', 'an Uno is not erased first: just flash it');
    }
    return _onPort(
      port,
      args,
      (link, progress) async {
        if (chip == 'uno') {
          await Stk500Flasher(link)
              .flash(images.single.bytes, progress: progress);
          return {'chip': 'uno'};
        }
        final found = await _esp(link, args).write(
          images,
          eraseAll: erase,
          progress: progress,
          expect: chip == 'esp' ? null : EspChip.values.byName(chip),
        );
        return {'chip': found.name, 'chipName': found.label};
      },
      bytes: images.fold<int>(0, (n, i) => n + i.bytes.length),
      erased: erase,
    );
  }

  /// `{port, chip?, flashSize?}`: erases the whole flash of the ESP board
  /// on [port] and restarts it, with nothing on it.
  Future<Map<String, Object?>> erase(Map<String, Object?> args) async {
    final port = stringArg(args, 'port');
    final chip = optStringArg(args, 'chip') ?? 'esp';
    if (!chips.containsKey(chip) || chip == 'uno') {
      throw ApiError('invalid', 'only an ESP chip is erased this way');
    }
    return _onPort(
      port,
      args,
      (link, progress) async {
        final found = await _esp(link, args).write(
          const [],
          eraseAll: true,
          progress: progress,
          expect: chip == 'esp' ? null : EspChip.values.byName(chip),
        );
        return {'chip': found.name, 'chipName': found.label};
      },
      bytes: 0,
      erased: true,
    );
  }

  EspRomFlasher _esp(SerialLink link, Map<String, Object?> args) {
    final size = optIntArg(args, 'flashSize') ?? 4 << 20;
    if (size < 1 << 20 || size > 128 << 20 || size & (size - 1) != 0) {
      throw ApiError('invalid', 'flashSize is 1, 2, 4, 8 or 16 MB in bytes');
    }
    return EspRomFlasher(link, flashSize: size);
  }

  Future<List<FlashImage>> _images(
    Map<String, Object?> args,
    String chip,
  ) async {
    final listed = args['images'];
    final List<({String file, int offset})> files;
    if (listed is List) {
      if (args['file'] != null) {
        throw ApiError('invalid', 'give file or images, not both');
      }
      files = [
        for (final entry in listed)
          if (entry is Map && entry['file'] is String)
            (file: entry['file'] as String, offset: _offset(entry['offset']))
          else
            throw ApiError('invalid', 'each image is {file, offset}'),
      ];
    } else if (args['file'] is String) {
      files = [
        (file: args['file'] as String, offset: _offset(args['offset'] ?? 0)),
      ];
    } else if (args['erase'] == true) {
      files = const [];
    } else {
      throw ApiError('invalid', 'needs file, or images');
    }
    if (chip == 'uno' && files.length != 1) {
      throw ApiError('invalid', 'an Uno takes one .hex file');
    }
    final images = <FlashImage>[];
    for (final f in files) {
      final file = File(f.file);
      if (!await file.exists()) {
        throw ApiError('not_found', 'no firmware file ${file.path}');
      }
      final Uint8List bytes;
      try {
        bytes = chip == 'uno'
            ? parseIntelHex(await file.readAsString())
            : await file.readAsBytes();
      } on FlashException catch (e) {
        throw ApiError('invalid', e.message);
      }
      if (bytes.isEmpty) {
        throw ApiError('invalid', 'the firmware file ${f.file} is empty');
      }
      images.add(FlashImage(f.offset, bytes, name: file.uri.pathSegments.last));
    }
    if (chip != 'uno') {
      try {
        checkImages(images, optIntArg(args, 'flashSize') ?? 4 << 20);
      } on FlashException catch (e) {
        throw ApiError('invalid', e.message);
      }
    }
    return images;
  }

  /// An address as a number, or as text in hex (`0x10000`) or decimal.
  int _offset(Object? value) {
    if (value is int && value >= 0) return value;
    if (value is String) {
      final text = value.trim().toLowerCase();
      final parsed = text.startsWith('0x')
          ? int.tryParse(text.substring(2), radix: 16)
          : int.tryParse(text);
      if (parsed != null && parsed >= 0) return parsed;
    }
    throw ApiError('invalid', 'an address is a number, like 0x10000');
  }

  /// Opens [port] for a flash alone, runs [work] with progress events, and
  /// lets it go.
  Future<Map<String, Object?>> _onPort(
    String port,
    Map<String, Object?> args,
    Future<Map<String, Object?>> Function(SerialLink, FlashProgress) work, {
    required int bytes,
    required bool erased,
  }) async {
    final opener = _openerFor(port);
    final watch = Stopwatch()..start();
    var last = -1;
    void progress(String stage, double done) {
      final percent = (done * 100).floor();
      if (percent == last && stage == 'Writing') return;
      last = percent;
      _core.emit({
        'event': 'board.flashProgress',
        'port': port,
        'stage': stage,
        'done': done,
      });
    }

    return _core.serial.exclusive(port, () async {
      final SerialLink link;
      try {
        link = await opener.open(port, 115200);
      } on TransportTimeoutException catch (e) {
        throw ApiError('unreachable', e.message);
      }
      try {
        final found = await work(link, progress);
        return {
          'port': port,
          ...found,
          'bytes': bytes,
          'erased': erased,
          'ms': watch.elapsedMilliseconds,
        };
      } on FlashException catch (e) {
        throw ApiError('device_error', e.message);
      } on TransportTimeoutException catch (e) {
        throw ApiError('device_error', e.message);
      } finally {
        await link.close();
      }
    });
  }

  SerialLinks _openerFor(String port) {
    if (port.startsWith('bt:') || isBluetoothPortPath(port)) {
      throw ApiError(
        'invalid',
        'a board is flashed over its USB cable, not over Bluetooth',
      );
    }
    final links = _core.serial.links;
    if (isLinkPort(port)) {
      if (links == null) {
        throw ApiError('invalid', '$port is a USB port of another device');
      }
      return links;
    }
    final desktop = _desktop;
    if (desktop == null || !port.startsWith('/dev/')) {
      throw ApiError(
        'invalid',
        'this engine cannot flash $port. A phone flashes its own USB ports, '
            'and a Mac or Linux computer its /dev serial ports',
      );
    }
    if (!File(port).existsSync()) {
      throw ApiError(
        'not_found',
        'no serial port $port: is the board plugged in?',
      );
    }
    return desktop;
  }
}
