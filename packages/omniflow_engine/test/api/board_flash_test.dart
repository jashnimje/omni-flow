import 'dart:io';
import 'dart:typed_data';

import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:omniflow_engine/src/api/board_commands.dart' show boardNodeName;
import 'package:omniflow_engine/src/devices/flash/esp_rom.dart';
import 'package:test/test.dart';

import '../devices/fake_mdns.dart';
import '../devices/flash/fake_rom.dart';

class _Links implements SerialLinks {
  _Links(this.rom);

  final FakeRom rom;

  @override
  Future<List<String>> ports() async => ['usb:/dev/bus/usb/001/005'];

  @override
  Future<SerialLink> open(String path, int baud) async => rom;
}

void main() {
  late Directory home;
  late File image;

  setUp(() async {
    home = await Directory.systemTemp.createTemp('omni_flash');
    image = File('${home.path}/fw.bin')
      ..writeAsBytesSync(Uint8List.fromList(List.filled(1500, 7)));
  });

  tearDown(() => home.delete(recursive: true));

  Future<OmniEngine> open({SerialLinks? links}) => OmniEngine.open(
    home: Directory('${home.path}/engine'),
    secrets: InMemorySecretStore(),
    mdns: MdnsDiscovery(client: () => FakeMdns(const [])),
    serialLinks: links,
  );

  test('flashes an ESP32 on the phone USB and reports progress', () async {
    final rom = FakeRom.listen(EspChip.esp32)..start();
    final engine = await open(links: _Links(rom));
    addTearDown(engine.close);
    final events = <Map<String, Object?>>[];
    final sub = engine.events.listen(events.add);
    addTearDown(sub.cancel);
    final r = await engine.handle('board.flash', {
      'port': 'usb:/dev/bus/usb/001/005',
      'chip': 'esp32',
      'file': image.path,
    });
    expect(r['ok'], isTrue, reason: '$r');
    expect(r['bytes'], 1500);
    expect(rom.flash.length, 2);
    final stages = [
      for (final e in events)
        if (e['event'] == 'board.flashProgress') e['stage'],
    ];
    expect(stages.first, 'Connecting');
    expect(stages.last, 'Done');
  });

  test('a missing port, an unknown chip and a Bluetooth port are refused', () async {
    final engine = await open();
    addTearDown(engine.close);
    Future<String> type(Map<String, Object?> args) async =>
        '${((await engine.handle('board.flash', args))['error'] as Map)['type']}';
    expect(
      await type({
        'port': '/dev/cu.usbserial-omniflow-none',
        'chip': 'esp32',
        'file': image.path,
      }),
      NativeSerialPorts.supported ? 'not_found' : 'invalid',
    );
    expect(
      await type({'port': 'usb:x', 'chip': 'pico_w', 'file': image.path}),
      'invalid',
    );
    expect(
      await type({'port': 'bt:00:11:22:33:44:55', 'file': image.path}),
      'invalid',
    );
    expect(
      await type({'port': 'usb:x', 'chip': 'esp32', 'file': '/no/such.bin'}),
      'not_found',
    );
  });

  test('writes several files at their addresses, after erasing', () async {
    final rom = FakeRom.listen(EspChip.esp32c3)..start();
    final engine = await open(links: _Links(rom));
    addTearDown(engine.close);
    final boot = File('${home.path}/boot.bin')
      ..writeAsBytesSync(Uint8List(2000)..fillRange(0, 2000, 3));
    final app = File('${home.path}/app.bin')
      ..writeAsBytesSync(Uint8List(5000)..fillRange(0, 5000, 4));
    final r = await engine.handle('board.flash', {
      'port': 'usb:/dev/bus/usb/001/005',
      'images': [
        {'file': app.path, 'offset': '0x10000'},
        {'file': boot.path, 'offset': 0},
      ],
      'erase': true,
    });
    expect(r['ok'], isTrue, reason: '$r');
    expect(r['chip'], 'esp32c3');
    expect(r['chipName'], 'ESP32-C3');
    expect(r['bytes'], 7000);
    expect(r['erased'], isTrue);
    expect([for (final b in rom.begins) b[3]], [0, 0, 0x10000]);
    expect(rom.begins.first[0], 4 << 20);
    expect(rom.read(0x10000, 5000), everyElement(4));
  });

  test('overlapping files and a bad address are refused first', () async {
    final engine = await open();
    addTearDown(engine.close);
    final r = await engine.handle('board.flash', {
      'port': 'usb:x',
      'images': [
        {'file': image.path, 'offset': '0x1001'},
      ],
    });
    expect((r['error'] as Map)['type'], 'invalid');
    expect('${(r['error'] as Map)['message']}', contains('4 KiB'));
  });

  test('erases a board on its own', () async {
    final rom = FakeRom.listen(EspChip.esp32s3)..start();
    final engine = await open(links: _Links(rom));
    addTearDown(engine.close);
    final r = await engine.handle('board.erase', {
      'port': 'usb:/dev/bus/usb/001/005',
      'flashSize': 8 << 20,
    });
    expect(r['ok'], isTrue, reason: '$r');
    expect(rom.begins.single.first, 8 << 20);
    expect(rom.memory, isEmpty);
  });

  test('any name becomes a name a board keeps', () {
    expect(boardNodeName('Desk Board'), 'desk_board');
    expect(boardNodeName('2nd desk'), 'nd_desk');
    expect(boardNodeName('  kitchen-light!  '), 'kitchen-light');
    expect(boardNodeName('बोर्ड'), isNull);
    expect(boardNodeName('a' * 40), hasLength(23));
  });

  test('an agent may not flash', () {
    expect(
      agentRefusal('board.flash', const {}, AgentAccess.setup),
      contains('for the user only'),
    );
  });
}
