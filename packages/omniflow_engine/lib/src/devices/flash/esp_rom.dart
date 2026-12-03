import 'dart:async';
import 'dart:typed_data';

import '../serial_channel.dart';

/// SLIP framing, as the ESP ROM bootloader speaks it: each packet between
/// 0xC0 bytes, with 0xC0 and 0xDB escaped.
abstract final class Slip {
  static const end = 0xC0;
  static const esc = 0xDB;

  static Uint8List encode(List<int> packet) {
    final out = BytesBuilder(copy: false)..addByte(end);
    for (final b in packet) {
      if (b == end) {
        out.add(const [esc, 0xDC]);
      } else if (b == esc) {
        out.add(const [esc, 0xDD]);
      } else {
        out.addByte(b);
      }
    }
    out.addByte(end);
    return out.toBytes();
  }
}

/// Splits a byte stream into SLIP packets.
class SlipReader {
  final _packets = StreamController<Uint8List>.broadcast();
  final _current = BytesBuilder(copy: false);
  var _inPacket = false;
  var _escaped = false;

  Stream<Uint8List> get packets => _packets.stream;

  void add(List<int> bytes) {
    for (final b in bytes) {
      if (b == Slip.end) {
        if (_inPacket && _current.length > 0) {
          _packets.add(_current.takeBytes());
        }
        _inPacket = true;
        _escaped = false;
        continue;
      }
      if (!_inPacket) continue;
      if (_escaped) {
        _current.addByte(
          b == 0xDC
              ? Slip.end
              : b == 0xDD
              ? Slip.esc
              : b,
        );
        _escaped = false;
      } else if (b == Slip.esc) {
        _escaped = true;
      } else {
        _current.addByte(b);
      }
    }
  }

  Future<void> close() => _packets.close();
}

/// The ESP chips the flasher writes, as their ROM bootloader reports them.
enum EspChip {
  esp8266('ESP8266', magics: [0xfff0c101], statusBytes: 2),
  esp32('ESP32', magics: [0x00f01d83], imageId: 0, bootloader: 0x1000),
  esp32s2('ESP32-S2', magics: [0x000007c6], imageId: 2, bootloader: 0x1000),
  esp32s3('ESP32-S3', magics: [0x00000009], imageId: 9),
  esp32c3(
    'ESP32-C3',
    magics: [0x6921506f, 0x1b31506f, 0x4881606f, 0x4361606f],
    imageId: 5,
  ),
  esp32c6('ESP32-C6', magics: [0x2ce0806f], imageId: 13);

  const EspChip(
    this.label, {
    required this.magics,
    this.imageId,
    this.statusBytes = 4,
    this.bootloader = 0,
  });

  /// What the chip is called, as printed on it.
  final String label;

  /// What the ROM reads at 0x40001000. Chips from the S3 on report an
  /// image id instead, and older C3 and C6 ROMs only these.
  final List<int> magics;

  /// The chip id an app image header carries, and that newer ROMs report
  /// in their security info. Null for the ESP8266, whose images have none.
  final int? imageId;

  /// How many status bytes end each ROM reply.
  final int statusBytes;

  /// Where the second stage bootloader sits in flash.
  final int bootloader;

  /// The ESP32 and ESP8266 ROMs take four FLASH_BEGIN words. Every later
  /// one takes a fifth, whether the data is encrypted.
  bool get extendedBegin => this != esp32 && this != esp8266;

  /// The chips with a USB Serial/JTAG port, whose RTC watchdog keeps
  /// running in the bootloader and would reset a long write.
  bool get hasUsbJtag => this == esp32s3 || this == esp32c3 || this == esp32c6;
}

/// One file to write and the flash address it goes to, as the build made
/// it: the bootloader, the partition table, the app, or one merged image
/// at 0.
class FlashImage {
  const FlashImage(this.offset, this.bytes, {this.name});

  final int offset;
  final Uint8List bytes;

  /// The file it came from, for messages.
  final String? name;

  int get end => offset + bytes.length;
}

/// A step of a flash, for a progress bar.
typedef FlashProgress = void Function(String stage, double done);

/// The flash failed, with a reason a person can act on.
class FlashException implements Exception {
  FlashException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The two ways a board's reset lines are wired to the USB port.
enum ResetStyle {
  /// A USB serial chip (CP2102, CH340) with the two-transistor circuit:
  /// RTS holds EN low, DTR holds GPIO0 low.
  classic,

  /// The chip's own USB Serial/JTAG port (S3, C3, C6 on their USB socket),
  /// which reads the same two lines as a bootloader request.
  usbJtag,
}

/// Writes images to an ESP chip through its ROM bootloader over a serial
/// link, the protocol esptool uses with no stub: reset into the bootloader
/// with DTR and RTS, sync, find the chip, erase, write 1 KiB blocks at each
/// image's address, then reset into the new firmware. Nothing but the
/// images reaches the chip.
class EspRomFlasher {
  EspRomFlasher(
    this._link, {
    this.fastBaud = 460800,
    this.flashSize = 4 << 20,
    this.delay = _sleep,
  });

  final SerialLink _link;

  /// The speed the ROM is moved to for the write, where it can (all but
  /// the ESP8266).
  final int fastBaud;

  /// The flash size the board has. Erasing the whole chip erases this much.
  final int flashSize;
  final Future<void> Function(Duration) delay;

  static Future<void> _sleep(Duration d) => Future<void>.delayed(d);

  static const _sync = 0x08;
  static const _writeReg = 0x09;
  static const _readReg = 0x0A;
  static const _flashBegin = 0x02;
  static const _flashData = 0x03;
  static const _flashEnd = 0x04;
  static const _spiSetParams = 0x0B;
  static const _spiAttach = 0x0D;
  static const _changeBaud = 0x0F;
  static const _securityInfo = 0x14;
  static const blockSize = 0x400;
  static const sectorSize = 0x1000;

  final _reader = SlipReader();
  EspChip? _chip;
  StreamSubscription<List<int>>? _input;

  /// Flashes [image] at [offset] and starts it. Returns the chip found.
  Future<EspChip> flash(
    Uint8List image, {
    int offset = 0,
    FlashProgress? progress,
    EspChip? expect,
  }) => write([FlashImage(offset, image)], progress: progress, expect: expect);

  /// Erases the whole flash, or only the regions [images] need, writes
  /// each image at its address and starts the board. With no images and
  /// [eraseAll] it only erases. Returns the chip found.
  Future<EspChip> write(
    List<FlashImage> images, {
    bool eraseAll = false,
    FlashProgress? progress,
    EspChip? expect,
  }) async {
    final sorted = checkImages(images, flashSize);
    if (sorted.isEmpty && !eraseAll) {
      throw FlashException('There is nothing to write');
    }
    _input = _link.input.listen(_reader.add);
    try {
      progress?.call('Connecting', 0);
      await _connect();
      final chip = _chip = await _detect();
      if (expect != null && chip != expect) {
        await _hardReset();
        throw FlashException(
          'The board is an ${chip.label}, not an ${expect.label}: pick the '
          '${chip.label} file. Nothing was written',
        );
      }
      final wrong = imageChipMismatch(sorted, chip);
      if (wrong != null) {
        await _hardReset();
        throw FlashException(wrong);
      }
      await _prepare(chip);
      if (eraseAll) {
        progress?.call('Erasing', 0);
        await _begin(chip, 0, flashSize, 0);
      }
      final total = sorted.fold<int>(0, (n, i) => n + i.bytes.length);
      var written = 0;
      for (final image in sorted) {
        if (!eraseAll) progress?.call('Erasing', written / total);
        final blocks = (image.bytes.length + blockSize - 1) ~/ blockSize;
        await _begin(chip, image.offset, image.bytes.length, blocks);
        for (var seq = 0; seq < blocks; seq++) {
          final block = Uint8List(blockSize)..fillRange(0, blockSize, 0xFF);
          final start = seq * blockSize;
          final take = (image.bytes.length - start).clamp(0, blockSize);
          block.setRange(0, take, image.bytes, start);
          await _command(
            _flashData,
            Uint8List.fromList([
              ..._words([blockSize, seq, 0, 0]),
              ...block,
            ]),
            checksum: espChecksum(block),
            timeout: const Duration(seconds: 5),
          );
          written += take;
          progress?.call('Writing', written / (total == 0 ? 1 : total));
        }
      }
      await _command(_flashEnd, _words([1]));
      await _hardReset();
      progress?.call('Done', 1);
      return chip;
    } finally {
      await _input?.cancel();
    }
  }

  /// FLASH_BEGIN, which erases the region before any data arrives. Erasing
  /// takes up to 30 s a megabyte, so the reply is waited for that long.
  Future<void> _begin(EspChip chip, int offset, int size, int blocks) =>
      _command(
        _flashBegin,
        _words([
          chip == EspChip.esp8266 ? esp8266EraseSize(offset, size) : size,
          blocks,
          blockSize,
          offset,
          if (chip.extendedBegin) 0,
        ]),
        timeout: Duration(seconds: 10 + 30 * ((size + 0xFFFFF) >> 20)),
      );

  /// SPI flash set up, the watchdog off and the fast speed, for every chip
  /// but the ESP8266, whose ROM does its own.
  Future<void> _prepare(EspChip chip) async {
    if (chip == EspChip.esp8266) return;
    if (chip.hasUsbJtag) await _stopWatchdogs(chip);
    await _command(_spiAttach, Uint8List(8));
    await _command(
      _spiSetParams,
      _words([0, flashSize, 64 << 10, 4 << 10, 256, 0xffff]),
    );
    await _command(_changeBaud, _words([fastBaud, 0]));
    await _link.setBaud(fastBaud);
    await delay(const Duration(milliseconds: 50));
  }

  /// Turns the RTC watchdog off and the super watchdog to feed itself, as
  /// esptool does on these chips: over their USB port nothing resets them
  /// into the bootloader the way EN does, so the watchdog is still on and
  /// fires in the middle of a long write.
  Future<void> _stopWatchdogs(EspChip chip) async {
    final r = watchdogRegisters[chip]!;
    await _writeRegister(r.wdtProtect, 0x50D83AA1);
    await _writeRegister(r.wdtConfig0, 0);
    await _writeRegister(r.wdtProtect, 0);
    await _writeRegister(r.swdProtect, r.swdKey);
    final conf = (await _command(_readReg, _words([r.swdConfig]))).value;
    await _writeRegister(r.swdConfig, conf | r.swdAutoFeed);
    await _writeRegister(r.swdProtect, 0);
  }

  Future<void> _writeRegister(int address, int value) =>
      _command(_writeReg, _words([address, value, 0xFFFFFFFF, 0]));

  Future<void> _connect() async {
    for (var attempt = 0; attempt < 12; attempt++) {
      // Each reset style twice, then the other: a USB serial chip answers
      // the classic pulse, a chip's own USB port the other sequence.
      if (attempt % 3 == 0) {
        await _enterBootloader(
          (attempt ~/ 3).isEven ? ResetStyle.classic : ResetStyle.usbJtag,
        );
      }
      try {
        await _command(
          _sync,
          _syncData,
          timeout: const Duration(milliseconds: 300),
        );
        // The ROM answers each sync several times: let the extras pass.
        await delay(const Duration(milliseconds: 100));
        return;
      } on TimeoutException {
        continue;
      }
    }
    throw FlashException(
      'The board did not go into its bootloader. Hold its BOOT button while '
      'pressing RESET, then try again',
    );
  }

  static final _syncData = Uint8List.fromList([
    0x07,
    0x07,
    0x12,
    0x20,
    ...List.filled(32, 0x55),
  ]);

  Future<void> _enterBootloader(ResetStyle style) async {
    for (final step in resetSequence(style)) {
      if (step.wait case final w?) {
        await delay(w);
      } else {
        await _link.setLines(dtr: step.dtr, rts: step.rts);
      }
    }
  }

  Future<void> _hardReset() async {
    await _link.setLines(rts: true);
    await delay(const Duration(milliseconds: 100));
    await _link.setLines(rts: false);
  }

  Future<EspChip> _detect() async {
    // Chips from the S3 on name themselves in their security info. The
    // ESP32 and ESP8266 ROMs refuse the command, and the S2 sends a shorter
    // reply with no chip id.
    int? chipId;
    try {
      final info = await _command(
        _securityInfo,
        Uint8List(0),
        timeout: const Duration(milliseconds: 500),
      );
      if (info.data.length >= 20) {
        chipId = ByteData.sublistView(info.data).getUint32(12, Endian.little);
      }
    } on FlashException {
      chipId = null;
    } on TimeoutException {
      chipId = null;
    }
    if (chipId != null) {
      for (final chip in EspChip.values) {
        if (chip.imageId == chipId && chip.extendedBegin) return chip;
      }
      throw FlashException(
        'This chip (chip id $chipId) is not one OmniFlow writes. It writes '
        '${EspChip.values.map((c) => c.label).join(', ')}',
      );
    }
    final reply = await _command(_readReg, _words([0x40001000]));
    final magic = reply.value;
    for (final chip in EspChip.values) {
      if (chip.magics.contains(magic)) return chip;
    }
    throw FlashException(
      'This chip (id 0x${magic.toRadixString(16)}) is not one OmniFlow '
      'writes. It writes ${EspChip.values.map((c) => c.label).join(', ')}',
    );
  }

  Future<({int value, Uint8List data})> _command(
    int op,
    Uint8List data, {
    int checksum = 0,
    Duration timeout = const Duration(seconds: 3),
  }) async {
    final packet = BytesBuilder(copy: false)
      ..add([0x00, op])
      ..add(_u16(data.length))
      ..add(_words([checksum]))
      ..add(data);
    final reply = _reader.packets
        .where((p) => p.length >= 8 && p[0] == 0x01 && p[1] == op)
        .first
        .timeout(timeout);
    await _link.write(Slip.encode(packet.toBytes()));
    final p = await reply;
    final view = ByteData.sublistView(p);
    final size = view.getUint16(2, Endian.little);
    final value = view.getUint32(4, Endian.little);
    final body = p.sublist(8, 8 + size.clamp(0, p.length - 8));
    // The last status bytes: status, then the error code.
    final tail = (_chip?.statusBytes ?? (body.length >= 4 ? 4 : 2)).clamp(
      0,
      body.length,
    );
    final status = body.sublist(body.length - tail);
    if (status.isNotEmpty && status[0] != 0) {
      throw FlashException(
        'the bootloader refused step 0x${op.toRadixString(16)} '
        '(error 0x${(status.length > 1 ? status[1] : 0).toRadixString(16)})',
      );
    }
    return (value: value, data: body.sublist(0, body.length - tail));
  }

  static Uint8List _u16(int v) =>
      Uint8List(2)..buffer.asByteData().setUint16(0, v, Endian.little);

  static Uint8List _words(List<int> words) {
    final out = ByteData(words.length * 4);
    for (var i = 0; i < words.length; i++) {
      out.setUint32(i * 4, words[i], Endian.little);
    }
    return out.buffer.asUint8List();
  }
}

/// One step of a reset: set lines, or wait.
typedef ResetStep = ({bool? dtr, bool? rts, Duration? wait});

/// The DTR and RTS steps that put a board in its ROM bootloader, as
/// esptool's classic and USB Serial/JTAG resets do them.
List<ResetStep> resetSequence(ResetStyle style) {
  ResetStep set({bool? dtr, bool? rts}) => (dtr: dtr, rts: rts, wait: null);
  ResetStep wait(int ms) =>
      (dtr: null, rts: null, wait: Duration(milliseconds: ms));
  return switch (style) {
    // EN low with GPIO0 high, then GPIO0 low as EN is let go, then GPIO0
    // back up once the ROM has read it.
    ResetStyle.classic => [
      set(dtr: false, rts: true),
      wait(100),
      set(dtr: true, rts: false),
      wait(50),
      set(dtr: false),
    ],
    // The USB port reads the lines as a request, passing through (1, 1)
    // rather than (0, 0), and Windows only sends DTR with an RTS change.
    ResetStyle.usbJtag => [
      set(dtr: false, rts: false),
      wait(100),
      set(dtr: true, rts: false),
      wait(100),
      set(dtr: false, rts: true),
      set(rts: true),
      wait(100),
      set(dtr: false, rts: false),
    ],
  };
}

/// The watchdog registers esptool writes on the chips with a USB
/// Serial/JTAG port.
typedef WatchdogRegisters = ({
  int wdtConfig0,
  int wdtProtect,
  int swdConfig,
  int swdProtect,
  int swdKey,
  int swdAutoFeed,
});

const watchdogRegisters = <EspChip, WatchdogRegisters>{
  EspChip.esp32c3: (
    wdtConfig0: 0x60008000 + 0x90,
    wdtProtect: 0x60008000 + 0xA8,
    swdConfig: 0x60008000 + 0xAC,
    swdProtect: 0x60008000 + 0xB0,
    swdKey: 0x8F1D312A,
    swdAutoFeed: 1 << 31,
  ),
  EspChip.esp32s3: (
    wdtConfig0: 0x60008000 + 0x98,
    wdtProtect: 0x60008000 + 0xB0,
    swdConfig: 0x60008000 + 0xB4,
    swdProtect: 0x60008000 + 0xB8,
    swdKey: 0x8F1D312A,
    swdAutoFeed: 1 << 31,
  ),
  EspChip.esp32c6: (
    wdtConfig0: 0x600B1C00,
    wdtProtect: 0x600B1C00 + 0x18,
    swdConfig: 0x600B1C00 + 0x1C,
    swdProtect: 0x600B1C00 + 0x20,
    swdKey: 0x50D83AA1,
    swdAutoFeed: 1 << 18,
  ),
};

/// [images] in address order, after checking each starts on a 4 KiB
/// sector, fits in [flashSize] and does not overlap the next.
List<FlashImage> checkImages(List<FlashImage> images, int flashSize) {
  final sorted = [...images]..sort((a, b) => a.offset.compareTo(b.offset));
  String name(FlashImage i) =>
      i.name ?? 'the file at 0x${i.offset.toRadixString(16)}';
  for (final (i, image) in sorted.indexed) {
    if (image.bytes.isEmpty) throw FlashException('${name(image)} is empty');
    if (image.offset % EspRomFlasher.sectorSize != 0) {
      throw FlashException(
        '${name(image)} starts at 0x${image.offset.toRadixString(16)}, which '
        'is not on a 4 KiB boundary (like 0x1000 or 0x10000)',
      );
    }
    if (image.end > flashSize) {
      throw FlashException(
        '${name(image)} runs past the end of the ${flashSize >> 20} MB flash',
      );
    }
    if (i + 1 < sorted.length && image.end > sorted[i + 1].offset) {
      throw FlashException(
        '${name(image)} overlaps ${name(sorted[i + 1])}. Check the addresses',
      );
    }
  }
  return sorted;
}

/// Why [images] are not for [chip], or null when they are. An image with
/// a bootloader at the chip's bootloader address carries the chip it was
/// built for in its header.
String? imageChipMismatch(List<FlashImage> images, EspChip chip) {
  final id = chip.imageId;
  if (id == null) return null;
  for (final image in images) {
    final at = chip.bootloader - image.offset;
    if (at < 0 || at + 14 > image.bytes.length) continue;
    final b = image.bytes;
    if (b[at] != 0xE9) continue;
    final built = b[at + 12] | (b[at + 13] << 8);
    if (built == id) continue;
    final other = EspChip.values.where((c) => c.imageId == built).firstOrNull;
    return 'This file is built for ${other?.label ?? 'another chip'}, and '
        'the board is an ${chip.label}. Build it for the ${chip.label}. '
        'Nothing was written';
  }
  return null;
}

/// The checksum of a FLASH_DATA block: every byte XORed onto 0xEF.
int espChecksum(List<int> data) {
  var c = 0xEF;
  for (final b in data) {
    c ^= b;
  }
  return c;
}

/// The erase size the ESP8266 ROM needs: its FLASH_BEGIN erases the first
/// sectors of each 64 KiB block twice, so esptool asks for less.
int esp8266EraseSize(int offset, int size) {
  const sectorsPerBlock = 16;
  const sectorSize = 0x1000;
  final numSectors = (size + sectorSize - 1) ~/ sectorSize;
  final startSector = offset ~/ sectorSize;
  var headSectors = sectorsPerBlock - (startSector % sectorsPerBlock);
  if (numSectors < headSectors) headSectors = numSectors;
  if (numSectors < 2 * headSectors) {
    return (numSectors + 1) ~/ 2 * sectorSize;
  }
  return (numSectors - headSectors) * sectorSize;
}
