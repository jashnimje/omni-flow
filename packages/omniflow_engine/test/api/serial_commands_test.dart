import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:test/test.dart';

import '../devices/fake_mdns.dart';

/// A board on a port that answers each line with `got <line>`.
class _EchoLink implements SerialLink {
  final _out = StreamController<List<int>>();
  final written = <int>[];
  final lines = <({bool? dtr, bool? rts})>[];
  final bauds = <int>[];
  var closed = false;

  @override
  Stream<List<int>> get input => _out.stream;

  @override
  Future<void> write(List<int> bytes) async {
    written.addAll(bytes);
    final text = utf8.decode(bytes, allowMalformed: true);
    if (text.endsWith('\n')) _out.add(utf8.encode('got ${text.trim()}\r\n'));
  }

  void say(String text) => _out.add(utf8.encode(text));

  void unplug() => _out.close();

  @override
  Future<void> setLines({bool? dtr, bool? rts}) async =>
      lines.add((dtr: dtr, rts: rts));

  @override
  Future<void> setBaud(int baud) async => bauds.add(baud);

  @override
  Future<void> close() async {
    closed = true;
    if (!_out.isClosed) await _out.close();
  }
}

class _Links implements SerialLinks, DescribedSerialPorts {
  final opened = <String, _EchoLink>{};
  final openBauds = <int>[];

  @override
  Future<List<String>> ports() async => ['usb:1a86:7523'];

  @override
  Future<List<Map<String, Object?>>> describePorts() async => [
    {'path': 'usb:1a86:7523', 'kind': 'usb', 'name': 'USB serial'},
    {'path': 'bt:98:D3:31:F5:2A:10', 'kind': 'bluetooth', 'name': 'HC-05'},
  ];

  @override
  Future<SerialLink> open(String path, int baud) async {
    openBauds.add(baud);
    return opened[path] = _EchoLink();
  }
}

void main() {
  late Directory home;
  late OmniEngine engine;
  late _Links links;
  late List<Map<String, Object?>> events;

  setUp(() async {
    home = await Directory.systemTemp.createTemp('omni_serial');
    links = _Links();
    engine = await OmniEngine.open(
      home: Directory('${home.path}/engine'),
      secrets: InMemorySecretStore(),
      mdns: MdnsDiscovery(client: () => FakeMdns(const [])),
      serialLinks: links,
    );
    events = [];
    engine.events.listen(events.add);
  });

  tearDown(() async {
    await engine.close();
    await home.delete(recursive: true);
  });

  String received(String port) => [
    for (final e in events)
      if (e['event'] == 'serial.data' && e['port'] == port)
        utf8.decode(base64.decode(e['data'] as String)),
  ].join();

  test('lists USB and Bluetooth ports with the speeds', () async {
    final r = await engine.handle('serial.ports', const {});
    expect(r['ok'], isTrue);
    final ports = (r['ports'] as List).cast<Map>();
    expect(ports.map((p) => p['kind']), containsAll(['usb', 'bluetooth']));
    expect(ports.first['open'], isFalse);
    expect(r['bauds'], contains(115200));
  });

  test('opens a port, sends a line, and streams what comes back', () async {
    const port = 'usb:1a86:7523';
    final open = await engine.handle('serial.open', {
      'port': port,
      'baud': 9600,
    });
    expect(open['ok'], isTrue, reason: '$open');
    expect(links.openBauds, [9600]);
    final w = await engine.handle('serial.write', {
      'port': port,
      'text': 'status\n',
    });
    expect(w['bytes'], 7);
    links.opened[port]!.say('temp: 21.5\n');
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(received(port), 'got status\r\ntemp: 21.5\n');

    final raw = await engine.handle('serial.write', {
      'port': port,
      'data': base64.encode([0x00, 0xFF]),
    });
    expect(raw['bytes'], 2, reason: '$raw');
    expect(links.opened[port]!.written.sublist(7), [0x00, 0xFF]);

    final set = await engine.handle('serial.set', {
      'port': port,
      'baud': 115200,
      'dtr': false,
      'rts': true,
    });
    expect(set['ok'], isTrue);
    expect(links.opened[port]!.bauds, [115200]);
    expect(links.opened[port]!.lines.single, (dtr: false, rts: true));

    final listed = await engine.handle('serial.ports', const {});
    expect(
      (listed['ports'] as List).cast<Map>().firstWhere(
        (p) => p['path'] == port,
      )['open'],
      isTrue,
    );

    final closed = await engine.handle('serial.close', {'port': port});
    expect(closed['closed'], isTrue);
    expect(links.opened[port]!.closed, isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(
      events.where((e) => e['event'] == 'serial.closed').single['reason'],
      'closed',
    );
  });

  test('a port the terminal holds is not flashed meanwhile', () async {
    const port = 'usb:1a86:7523';
    await engine.handle('serial.open', {'port': port});
    final file = File('${home.path}/fw.bin')..writeAsBytesSync([1, 2, 3]);
    final r = await engine.handle('board.flash', {
      'port': port,
      'file': file.path,
    });
    expect(r['ok'], isFalse);
    await engine.handle('serial.close', {'port': port});
  });

  test('an unplugged board ends the session and says so', () async {
    const port = 'bt:98:D3:31:F5:2A:10';
    expect((await engine.handle('serial.open', {'port': port}))['ok'], isTrue);
    links.opened[port]!.unplug();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(
      events.lastWhere((e) => e['event'] == 'serial.closed')['reason'],
      'the port went away',
    );
    final w = await engine.handle('serial.write', {'port': port, 'text': 'x'});
    expect((w['error'] as Map)['type'], 'not_found');
  });

  test('send opens, writes, listens and closes in one call', () async {
    const port = 'usb:1a86:7523';
    final r = await engine.handle('serial.send', {
      'port': port,
      'text': 'ping\n',
      'waitMs': 50,
    });
    expect(r['ok'], isTrue, reason: '$r');
    expect(r['text'], 'got ping\r\n');
    expect(links.opened[port]!.closed, isTrue);
  });

  test('writing to a port that is not open is refused', () async {
    final r = await engine.handle('serial.write', {
      'port': 'usb:1a86:7523',
      'text': 'x',
    });
    expect((r['error'] as Map)['type'], 'not_found');
    final bad = await engine.handle('serial.open', {
      'port': 'COM3',
      'baud': 9600,
    });
    expect((bad['error'] as Map)['type'], 'invalid');
  });

  test('an agent may list ports but not use the terminal', () {
    expect(agentRefusal('serial.ports', const {}, AgentAccess.read), isNull);
    for (final c in ['serial.open', 'serial.write', 'serial.send']) {
      expect(
        agentRefusal(c, const {}, AgentAccess.setup),
        contains('for the user only'),
      );
    }
    expect(
      agentRefusal('board.erase', const {}, AgentAccess.setup),
      contains('for the user only'),
    );
  });
}
