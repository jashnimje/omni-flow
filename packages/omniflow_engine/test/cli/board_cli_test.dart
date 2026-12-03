@TestOn('mac-os || linux')
@Timeout(Duration(seconds: 60))
library;

import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart' show UsageException;
import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:test/test.dart';

import '../support/virtual_board.dart';

/// A new board from USB to a named pin, the way a user does it: set it up
/// over USB, add it at the Wi-Fi address it reports, then name pins one by one.
void main() {
  late Directory home;
  final secrets = InMemorySecretStore();
  final boards = <VirtualBoard>[];

  setUp(() async {
    home = await Directory.systemTemp.createTemp('omni_board_cli');
  });

  tearDown(() async {
    for (final b in boards) {
      await b.stop();
    }
    boards.clear();
    await home.delete(recursive: true);
  });

  Future<(int, Map<String, Object?>)> omni(
    List<String> args, {
    String input = '',
  }) async {
    final out = StringBuffer();
    final code = await OmniCommandRunner(
      out: out,
      input: Stream.value(utf8.encode(input)),
      engineFactory: (h, {tap}) =>
          OmniEngine.open(home: h, secrets: secrets, tap: tap),
    ).run(['--home', home.path, ...args]);
    return (code, jsonDecode(out.toString()) as Map<String, Object?>);
  }

  test('board pin keeps an active-low relay active low', () async {
    final engine = await OmniEngine.open(home: home, secrets: secrets);
    final unused = await RawDatagramSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    addTearDown(unused.close);
    final added = await engine.handle('device.add', {
      'id': 'desk',
      'driver': 'omniflow_board',
      'host': '127.0.0.1',
      'port': unused.port,
      'provision': false,
      'settings': {
        'pins': {
          'relay': {'pin': 4, 'mode': 'out', 'invert': true},
        },
      },
    });
    expect(added['ok'], isTrue, reason: '$added');
    await engine.close();

    Future<Map> pins() async {
      final engine = await OmniEngine.open(home: home, secrets: secrets);
      try {
        final got = await engine.handle('device.get', {'id': 'desk'});
        return ((got['device'] as Map)['settings'] as Map)['pins'] as Map;
      } finally {
        await engine.close();
      }
    }

    await omni(['board', 'pin', 'desk', 'relay', '4', 'out']);
    expect((await pins())['relay'], {'pin': 4, 'mode': 'out', 'invert': true});

    await omni([
      'board',
      'pin',
      'desk',
      'relay',
      '4',
      'out',
      '--no-active-low',
    ]);
    expect((await pins())['relay'], {'pin': 4, 'mode': 'out', 'invert': false});

    await omni(['board', 'pin', 'desk', 'relay', '4', 'out', '--active-low']);
    expect((await pins())['relay'], {'pin': 4, 'mode': 'out', 'invert': true});

    await omni(['board', 'pin', 'desk', 'relay', '4', 'in_pullup']);
    expect((await pins())['relay'], {'pin': 4, 'mode': 'in_pullup'});
  });

  test('setup over USB, add over Wi-Fi, then name pins', () async {
    if (await VirtualBoard.build() == null) {
      markTestSkipped('no C++ compiler for the virtual board');
      return;
    }
    final usb = await VirtualBoard.start(node: 'fresh', pty: true);
    final wifi = await VirtualBoard.start(node: 'desk_board', udp: true);
    boards.addAll([usb, wifi]);

    final (setupCode, setup) = await omni([
      'board',
      'setup',
      usb.tty!,
      '--ssid',
      'HomeNet',
      '--name',
      'desk_board',
    ], input: 'secret-password\n');
    expect(setupCode, 0, reason: '$setup');
    expect(setup['node'], 'desk_board');
    expect(setup['wifi'], {
      'configured': true,
      'connected': true,
      'ip': '127.0.0.1',
    });

    final (addCode, added) = await omni([
      'device',
      'add',
      'desk',
      '--driver',
      'omniflow_board',
      '--host',
      '127.0.0.1',
      '--port',
      '${wifi.udpPort}',
    ]);
    expect(addCode, 0, reason: '$added');
    expect((added['device'] as Map)['stableId'], 'desk_board');

    final (pinCode, pinned) = await omni([
      'board',
      'pin',
      'desk',
      'relay',
      '2',
      'out',
    ]);
    expect(pinCode, 0, reason: '$pinned');
    expect((pinned['board'] as Map)['pins'], ['relay']);
    await omni([
      'board',
      'pin',
      'desk',
      'button',
      '3',
      'in_pullup',
      '--watch-ms',
      '20',
    ]);

    final (invokeCode, _) = await omni([
      'device',
      'invoke',
      'desk',
      'relay',
      'value=true',
    ]);
    expect(invokeCode, 0);

    final (describeCode, described) = await omni(['board', 'describe', 'desk']);
    expect(describeCode, 0, reason: '$described');
    expect(described['live'], isTrue);
    final describe = described['describe'] as Map;
    expect(describe['node'], 'desk_board');
    expect(describe['set'], anyElement(equals({'pin': 2, 'mode': 'out'})));
    expect(described['warnings'], isA<List>());

    final (badCode, bad) = await omni([
      'board',
      'pin',
      'desk',
      'level',
      '3',
      'adc',
    ]);
    expect(badCode, 1);
    expect('${bad['error']}', contains('pin 3 is already "button"'));

    final (linkCode, linked) = await omni([
      'link',
      'add',
      'desk.button',
      'desk.relay',
      '--toggle',
    ]);
    expect(linkCode, 0, reason: '$linked');
    expect(linked['name'], 'desk.button toggles desk.relay');
    final (_, links) = await omni(['link', 'list']);
    final toggleId = linked['id'] as String;
    expect((links['links'] as List).single['id'], toggleId);
    final (againCode, again) = await omni([
      'link',
      'add',
      'desk.button',
      'desk.relay',
      '--toggle',
    ]);
    expect(againCode, 1);
    expect((again['error'] as Map)['type'], 'exists');

    // An on/off button never crosses a number, so a threshold on it is refused.
    final (onOffCode, onOff) = await omni([
      'link',
      'add',
      'desk.button',
      'desk.relay',
      '--below',
      '1',
      '--set',
      'false',
    ]);
    expect(onOffCode, 1);
    expect((onOff['error'] as Map)['type'], 'invalid');
    expect('${onOff['error']}', contains('Use a toggle or follow link'));

    await omni(['board', 'pin', 'desk', 'knob', '16', 'adc']);
    Future<(int, Map<String, Object?>)> threshold(String flag, String limit) =>
        omni([
          'link',
          'add',
          'desk.knob',
          'desk.relay',
          '--$flag',
          limit,
          '--set',
          flag == 'below' ? 'true' : 'false',
        ]);
    final (belowCode, below) = await threshold('below', '30');
    expect(belowCode, 0, reason: '$below');
    final (aboveCode, above) = await threshold('above', '60');
    expect(aboveCode, 0, reason: '$above');
    expect(below['id'], isNot(above['id']));

    final (_, after) = await omni(['link', 'remove', toggleId]);
    expect(after['removed'], isTrue);
    final (_, left) = await omni(['link', 'list']);
    expect(
      [for (final l in left['links'] as List) (l as Map)['id']]..sort(),
      [below['id'], above['id']]..sort(),
    );

    final (_, removed) = await omni([
      'board',
      'pin',
      'desk',
      'relay',
      '--remove',
    ]);
    expect((removed['board'] as Map)['pins'], ['button', 'knob']);
  });

  test(
    'board periph binds a reader over USB to a board added on Wi-Fi',
    () async {
      if (await VirtualBoard.build() == null) {
        markTestSkipped('no C++ compiler for the virtual board');
        return;
      }
      final usb = await VirtualBoard.start(node: 'desk_board', pty: true);
      boards.add(usb);
      final engine = await OmniEngine.open(home: home, secrets: secrets);
      final added = await engine.handle('device.add', {
        'id': 'desk',
        'driver': 'omniflow_board',
        'host': '192.0.2.30',
        'stableId': 'desk_board',
        'provision': false,
      });
      expect(added['ok'], isTrue, reason: '$added');
      await engine.close();

      final (code, set) = await omni([
        'board',
        'periph',
        usb.tty!,
        'nfc_rc522',
        '--pin',
        'ss=8',
        '--pin',
        'rst=9',
      ]);
      expect(code, 0, reason: '$set');
      expect(set['devices'], ['desk']);
      expect((set['periph'] as List).single, containsPair('type', 'nfc_rc522'));
      final (_, got) = await omni(['device', 'get', 'desk']);
      expect(
        ((got['device'] as Map)['settings'] as Map)['periph'],
        contains('nfc_rc522'),
      );

      final (clearCode, cleared) = await omni([
        'board',
        'periph',
        usb.tty!,
        'nfc_rc522',
        '--clear',
      ]);
      expect(clearCode, 0, reason: '$cleared');
      expect(cleared['periph'], isEmpty);

      await expectLater(
        OmniCommandRunner(out: StringBuffer()).run([
          '--home',
          home.path,
          'board',
          'periph',
          usb.tty!,
          'ir',
          '--pin',
          'tx',
        ]),
        throwsA(isA<UsageException>()),
      );
    },
  );

  test('scan, sensor, button and sleep reach a board\'s parts', () async {
    final b = await VirtualBoard.start(
      node: 'lab_board',
      pty: true,
      udp: true,
      helloEveryMs: 60000,
    );
    boards.add(b);
    final engine = await OmniEngine.open(home: home, secrets: secrets);
    try {
      final added = await engine.handle('device.add', {
        'id': 'lab',
        'driver': 'omniflow_board',
        'host': '127.0.0.1',
        'port': b.udpPort,
      });
      expect(added['ok'], isTrue, reason: '$added');
    } finally {
      await engine.close();
    }
    var (code, out) = await omni([
      'board',
      'periph',
      b.tty!,
      'ws2812',
      '--pin',
      'data=5',
      '--count',
      '12',
    ]);
    expect(code, 0, reason: '$out');
    expect(out['periph'], [
      {
        'type': 'ws2812',
        'pins': {'data': 5},
        'count': 12,
      },
    ]);
    (code, out) = await omni([
      'board',
      'periph',
      b.tty!,
      'sht3x',
      '--address',
      '0x45',
    ]);
    expect((out['periph'] as List).last, containsPair('address', 69));
    (code, out) = await omni(['board', 'scan', 'lab']);
    expect(code, 0, reason: '$out');
    expect((out['found'] as List).first, {'address': 35, 'part': 'bh1750'});
    (code, out) = await omni([
      'board',
      'sensor',
      'lab',
      'sht3x',
      '--every',
      '5',
    ]);
    expect(out['every'], 5);
    (code, out) = await omni([
      'board',
      'button',
      'lab',
      'fan_on',
      '--code',
      '{"kind":"rf","code":5393,"bits":24}',
    ]);
    expect(code, 0, reason: '$out');
    expect(out['buttons'], {
      'fan_on': {'kind': 'rf', 'code': 5393, 'bits': 24, 'protocol': 1},
    });
    (code, out) = await omni(['board', 'button', 'lab', 'fan_on', '--remove']);
    expect(out['buttons'], isEmpty);
    (code, out) = await omni([
      'board',
      'sleep',
      b.tty!,
      '--minutes',
      '30',
      '--awake',
      '20',
    ]);
    expect(out['sleep'], {'minutes': 30, 'pin': -1, 'level': 0, 'awake': 20});
    (code, out) = await omni(['board', 'sleep', b.tty!, '--minutes', '0']);
    expect(out['sleep'], isNull);
    await expectLater(
      omni(['board', 'update', 'lab']),
      throwsA(isA<UsageException>()),
    );
  });
}
