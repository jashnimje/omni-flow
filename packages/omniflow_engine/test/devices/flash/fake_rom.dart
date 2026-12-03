import 'dart:async';
import 'dart:typed_data';

import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:omniflow_engine/src/devices/flash/esp_rom.dart';

/// An ESP ROM bootloader on the other end of a serial link.
class FakeRom implements SerialLink {
  FakeRom(this.chip, {this.answersSync = true, this.syncsAfter = 0});

  FakeRom.listen(this.chip) : answersSync = true, syncsAfter = 0;

  final EspChip chip;
  final bool answersSync;

  /// Resets to ignore before the ROM answers: a board that needs the other
  /// reset style.
  final int syncsAfter;
  final _out = StreamController<List<int>>();
  final _reader = SlipReader();
  final lines = <({bool? dtr, bool? rts})>[];
  final ops = <int>[];

  /// The blocks of the last FLASH_BEGIN, by sequence number.
  final flash = <int, Uint8List>{};

  /// Every block written, by its flash address.
  final memory = <int, Uint8List>{};

  /// Each FLASH_BEGIN's words: erase size, blocks, block size, offset and,
  /// on chips after the ESP32, the encryption flag.
  final begins = <List<int>>[];

  /// Register writes, address to value.
  final registers = <int, int>{};
  int? erased;
  var baud = 115200;
  var _syncs = 0;
  var _beginOffset = 0;

  void start() => _reader.packets.listen(_onPacket);

  @override
  Stream<List<int>> get input => _out.stream;

  @override
  Future<void> write(List<int> bytes) async => _reader.add(bytes);

  void _onPacket(Uint8List p) {
    final view = ByteData.sublistView(p);
    final op = p[1];
    final size = view.getUint16(2, Endian.little);
    final checksum = view.getUint32(4, Endian.little);
    final data = p.sublist(8, 8 + size);
    final words = [
      for (var i = 0; i + 4 <= data.length && i < 20; i += 4)
        ByteData.sublistView(data).getUint32(i, Endian.little),
    ];
    ops.add(op);
    var value = 0;
    var ok = true;
    var body = <int>[];
    switch (op) {
      case 0x08:
        if (!answersSync) return;
        if (_syncs++ < syncsAfter) return;
      case 0x0A:
        value = words[0] == 0x40001000
            ? chip.magics.first
            : registers[words[0]] ?? 0x1234;
      case 0x09:
        registers[words[0]] = words[1];
      case 0x14:
        // The ESP32 and ESP8266 ROMs do not know the command.
        if (chip == EspChip.esp32 || chip == EspChip.esp8266) {
          ok = false;
        } else if (chip == EspChip.esp32s2) {
          body = List.filled(12, 0);
        } else {
          final info = ByteData(20)
            ..setUint32(12, chip.imageId!, Endian.little);
          body = info.buffer.asUint8List();
        }
      case 0x02:
        begins.add(words);
        erased = words[0];
        _beginOffset = words[3];
        flash.clear();
      case 0x03:
        final seq = words[1];
        final block = data.sublist(16);
        ok = espChecksum(block) == checksum;
        flash[seq] = block;
        memory[_beginOffset + seq * EspRomFlasher.blockSize] = block;
    }
    final status = Uint8List(chip.statusBytes)..[0] = ok ? 0 : 1;
    if (!ok) status[1] = 5;
    final reply = ByteData(8)
      ..setUint8(0, 1)
      ..setUint8(1, op)
      ..setUint16(2, body.length + status.length, Endian.little)
      ..setUint32(4, value, Endian.little);
    _out.add(Slip.encode([...reply.buffer.asUint8List(), ...body, ...status]));
  }

  /// The bytes written from [address], [length] long.
  Uint8List read(int address, int length) {
    final out = Uint8List(length)..fillRange(0, length, 0xFF);
    for (final MapEntry(key: at, value: block) in memory.entries) {
      for (var i = 0; i < block.length; i++) {
        final o = at + i - address;
        if (o >= 0 && o < length) out[o] = block[i];
      }
    }
    return out;
  }

  @override
  Future<void> setLines({bool? dtr, bool? rts}) async =>
      lines.add((dtr: dtr, rts: rts));

  @override
  Future<void> setBaud(int baud) async => this.baud = baud;

  @override
  Future<void> close() async => _out.close();
}
