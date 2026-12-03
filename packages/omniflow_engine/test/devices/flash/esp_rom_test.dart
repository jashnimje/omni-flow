import 'dart:async';
import 'dart:typed_data';

import 'package:omniflow_engine/src/devices/flash/esp_rom.dart';
import 'package:test/test.dart';

import 'fake_rom.dart';

Uint8List _image(int length) =>
    Uint8List.fromList([for (var i = 0; i < length; i++) (i * 7 + 3) & 0xFF]);

Future<void> _noWait(Duration _) async {}

void main() {
  test('SLIP escapes the frame and escape bytes and reads them back', () async {
    final packet = [1, 0xC0, 2, 0xDB, 3];
    final encoded = Slip.encode(packet);
    expect(encoded, [0xC0, 1, 0xDB, 0xDC, 2, 0xDB, 0xDD, 3, 0xC0]);
    final reader = SlipReader();
    final got = reader.packets.first;
    reader.add(encoded.sublist(0, 4));
    reader.add(encoded.sublist(4));
    expect(await got, packet);
  });

  for (final chip in [EspChip.esp32, EspChip.esp8266]) {
    test('writes a whole image to an ${chip.name} and starts it', () async {
      final rom = FakeRom.listen(chip)..start();
      final image = _image(2500);
      final stages = <String>[];
      final found = await EspRomFlasher(
        rom,
        delay: _noWait,
      ).flash(image, progress: (stage, _) => stages.add(stage));
      expect(found, chip);
      final written = BytesBuilder();
      for (var seq = 0; seq < rom.flash.length; seq++) {
        written.add(rom.flash[seq]!);
      }
      final bytes = written.toBytes();
      expect(rom.flash.length, 3);
      expect(bytes.sublist(0, image.length), image);
      expect(bytes.sublist(image.length), everyElement(0xFF));
      expect(rom.ops.last, 0x04);
      expect(rom.lines.first, (dtr: false, rts: true));
      expect(rom.lines.last, (dtr: null, rts: false));
      expect(rom.baud, chip == EspChip.esp32 ? 460800 : 115200);
      expect(
        stages,
        containsAllInOrder(['Connecting', 'Erasing', 'Writing', 'Done']),
      );
      if (chip == EspChip.esp8266) {
        expect(rom.erased, esp8266EraseSize(0, image.length));
      }
    });
  }

  test('a board that never syncs says what to press', () async {
    final rom = FakeRom(EspChip.esp32, answersSync: false)..start();
    await expectLater(
      EspRomFlasher(rom, delay: _noWait).flash(_image(10)),
      throwsA(
        isA<FlashException>().having(
          (e) => e.message,
          'message',
          contains('BOOT'),
        ),
      ),
    );
  });

  test('the wrong chip is refused before anything is erased', () async {
    final rom = FakeRom.listen(EspChip.esp32)..start();
    await expectLater(
      EspRomFlasher(
        rom,
        delay: _noWait,
      ).flash(_image(10), expect: EspChip.esp8266),
      throwsA(
        isA<FlashException>().having(
          (e) => e.message,
          'message',
          contains('Nothing was written'),
        ),
      ),
    );
    expect(rom.ops, isNot(contains(0x02)));
  });

  test('the ESP8266 erase size follows esptool', () {
    expect(esp8266EraseSize(0, 0x1000), 0x1000);
    expect(esp8266EraseSize(0, 0x100000), 0xF0000);
  });
  for (final chip in [
    EspChip.esp32s2,
    EspChip.esp32s3,
    EspChip.esp32c3,
    EspChip.esp32c6,
  ]) {
    test(
      'finds an ${chip.label} and writes it with the longer begin',
      () async {
        final rom = FakeRom.listen(chip)..start();
        final image = _image(3000);
        final found = await EspRomFlasher(
          rom,
          delay: _noWait,
        ).write([FlashImage(0x10000, image)], expect: chip);
        expect(found, chip);
        expect(rom.begins.single, hasLength(5));
        expect(rom.begins.single[3], 0x10000);
        expect(rom.begins.single[4], 0, reason: 'not encrypted');
        expect(rom.read(0x10000, image.length), image);
        expect(rom.baud, 460800);
        // Only the chips with their own USB port get the watchdog stopped.
        final regs = watchdogRegisters[chip];
        if (regs == null) {
          expect(rom.ops, isNot(contains(0x09)));
        } else {
          expect(rom.registers[regs.wdtConfig0], 0);
          expect(rom.registers[regs.swdConfig]! & regs.swdAutoFeed, isNonZero);
          expect(rom.registers[regs.wdtProtect], 0, reason: 'locked again');
        }
      },
    );
  }

  test(
    'writes the bootloader, partitions and app at their addresses',
    () async {
      final rom = FakeRom.listen(EspChip.esp32)..start();
      final bootloader = Uint8List.fromList([
        0xE9, 3, 2, 0x20, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, // chip id 0 at 12
        ...List.filled(500, 1),
      ]);
      final partitions = Uint8List.fromList(List.filled(3072, 2));
      final app = _image(5000);
      final done = <double>[];
      await EspRomFlasher(rom, delay: _noWait).write(
        [
          FlashImage(0x10000, app),
          FlashImage(0x1000, bootloader),
          FlashImage(0x8000, partitions),
        ],
        progress: (stage, d) {
          if (stage == 'Writing') done.add(d);
        },
      );
      expect([for (final b in rom.begins) b[3]], [0x1000, 0x8000, 0x10000]);
      expect(rom.begins.every((b) => b.length == 4), isTrue);
      expect(rom.read(0x1000, bootloader.length), bootloader);
      expect(rom.read(0x8000, partitions.length), partitions);
      expect(rom.read(0x10000, app.length), app);
      expect(done.last, 1.0);
      expect(done, orderedEquals([...done]..sort()));
    },
  );

  test('erases the whole flash without writing anything', () async {
    final rom = FakeRom.listen(EspChip.esp32c3)..start();
    final stages = <String>[];
    await EspRomFlasher(
      rom,
      delay: _noWait,
      flashSize: 4 << 20,
    ).write(const [], eraseAll: true, progress: (s, _) => stages.add(s));
    expect(rom.begins.single, [4 << 20, 0, 0x400, 0, 0]);
    expect(rom.memory, isEmpty);
    expect(stages, containsAllInOrder(['Connecting', 'Erasing', 'Done']));
    expect(rom.ops.last, 0x04);
  });

  test('addresses off a sector, past the end or overlapping are refused', () {
    final one = Uint8List(100);
    expect(
      () => checkImages([FlashImage(0x1001, one)], 4 << 20),
      throwsA(isA<FlashException>()),
    );
    expect(
      () => checkImages([FlashImage((4 << 20) - 50, one)], 4 << 20),
      throwsA(isA<FlashException>()),
    );
    expect(
      () => checkImages([
        FlashImage(0, Uint8List(0x2000)),
        FlashImage(0x1000, one),
      ], 4 << 20),
      throwsA(isA<FlashException>()),
    );
    expect(
      checkImages([
        FlashImage(0x8000, one),
        FlashImage(0, one),
      ], 4 << 20).map((i) => i.offset),
      [0, 0x8000],
    );
  });

  test(
    'a file built for another chip is refused before anything is written',
    () async {
      final rom = FakeRom.listen(EspChip.esp32c3)..start();
      // An S3 bootloader (chip id 9) at 0, where the C3 boots from.
      final s3 = Uint8List(64)
        ..[0] = 0xE9
        ..[12] = 9;
      await expectLater(
        EspRomFlasher(rom, delay: _noWait).write([FlashImage(0, s3)]),
        throwsA(
          isA<FlashException>().having(
            (e) => e.message,
            'message',
            allOf(contains('ESP32-S3'), contains('Nothing was written')),
          ),
        ),
      );
      expect(rom.ops, isNot(contains(0x02)));
    },
  );

  test('a board on its own USB port gets the other reset', () async {
    final rom = FakeRom(EspChip.esp32s3, syncsAfter: 3)..start();
    await EspRomFlasher(rom, delay: _noWait).flash(_image(10));
    final usb = resetSequence(ResetStyle.usbJtag)
        .where((s) => s.wait == null)
        .map((s) => (dtr: s.dtr, rts: s.rts))
        .toList();
    final classic = resetSequence(ResetStyle.classic)
        .where((s) => s.wait == null)
        .map((s) => (dtr: s.dtr, rts: s.rts))
        .toList();
    expect(rom.lines.sublist(0, classic.length), classic);
    expect(rom.lines.sublist(classic.length, classic.length + usb.length), usb);
  });

  test('the classic reset never holds both lines low together', () {
    final steps = resetSequence(ResetStyle.classic);
    expect(steps.first, (dtr: false, rts: true, wait: null));
    expect(steps.last.dtr, isFalse);
  });
}
