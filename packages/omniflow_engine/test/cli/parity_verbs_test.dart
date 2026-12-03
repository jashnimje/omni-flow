import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:test/test.dart';

/// A board on a port: says [greeting] once it is opened, answers each line
/// with `got <line>`, and can be unplugged.
class _Board implements SerialLink {
  _Board(List<String> greeting) {
    Timer(const Duration(milliseconds: 30), () {
      for (final line in greeting) {
        _out.add(utf8.encode(line));
      }
    });
  }

  final _out = StreamController<List<int>>();
  final written = <int>[];

  @override
  Stream<List<int>> get input => _out.stream;

  @override
  Future<void> write(List<int> bytes) async {
    written.addAll(bytes);
    final text = utf8.decode(bytes, allowMalformed: true);
    if (text.endsWith('\n')) _out.add(utf8.encode('got ${text.trim()}\r\n'));
  }

  void unplug() => _out.close();

  @override
  Future<void> setLines({bool? dtr, bool? rts}) async {}

  @override
  Future<void> setBaud(int baud) async {}

  @override
  Future<void> close() async {
    if (!_out.isClosed) await _out.close();
  }
}

class _Links implements SerialLinks {
  _Links(this.greeting);

  final List<String> greeting;
  final opened = <String, _Board>{};
  final bauds = <int>[];

  @override
  Future<List<String>> ports() async => ['usb:1a86:7523'];

  @override
  Future<SerialLink> open(String path, int baud) async {
    bauds.add(baud);
    return opened[path] = _Board(greeting);
  }
}

const _light = {
  'schemaVersion': 1,
  'id': 'test_light',
  'name': 'Test light',
  'category': 'light',
  'transport': {'type': 'virtual'},
  'capabilities': [
    {
      'id': 'power',
      'type': 'toggle',
      'label': 'Power',
      'command': {'set': 'power', 'value': '{{value}}'},
      'stateJsonPath': r'$.power',
    },
  ],
};

/// A latest release as GitHub's API returns it, with made-up downloads.
Map<String, Object?> _release({String version = '1.2.0', int build = 60}) => {
  'tag_name': 'v$version-build.$build',
  'name': 'OmniFlow $version (build $build)',
  'html_url': 'https://github.com/jashnimje/omni-flow/releases/tag/v$version',
  'body':
      '| Which file do I need? |\n<!-- omniflow-release: '
      'version=$version build=$build -->',
  'assets': [
    for (final name in [
      'omniflow-$version-android.apk',
      'omniflow-$version-firmware.zip',
      'SHA256SUMS',
    ])
      {
        'name': name,
        'size': 1000,
        'browser_download_url':
            'https://github.com/jashnimje/omni-flow/releases/download/'
            'v$version/$name',
      },
  ],
};

void main() {
  late Directory home;
  late InMemorySecretStore secrets;
  late _Links links;
  Map<String, Object?>? release;

  setUp(() async {
    home = await Directory.systemTemp.createTemp('omni_parity_verbs');
    secrets = InMemorySecretStore();
    links = _Links(['hello\r\n', 'temp: 21.5 humidity: 40\r\n', '12,7\r\n']);
    release = _release();
  });

  tearDown(() => home.delete(recursive: true));

  OmniCommandRunner runner(StringBuffer out, String input) => OmniCommandRunner(
    out: out,
    input: Stream.value(utf8.encode(input)),
    engineFactory: (h, {tap}) => OmniEngine.open(
      home: h,
      secrets: secrets,
      tap: tap,
      serialLinks: links,
      latestRelease: () async => release,
    ),
    socketPath: '${home.path}/none.sock',
  );

  Future<(int, String, String)> omni(
    List<String> args, {
    String input = '',
  }) async {
    final out = StringBuffer();
    final err = StringBuffer();
    final code = await runOmni(
      ['--home', home.path, ...args],
      runner: runner(out, input),
      err: err,
    );
    return (code, out.toString(), err.toString());
  }

  Future<Map> ok(List<String> args, {String input = ''}) async {
    final (code, out, err) = await omni(args, input: input);
    expect(code, 0, reason: '$out $err');
    return jsonDecode(out) as Map;
  }

  Future<void> addLamp() async {
    final file = File('${home.path}/light.json')
      ..writeAsStringSync(jsonEncode(_light));
    await ok(['driver', 'register', file.path]);
    await ok(['device', 'add', 'lamp', '--driver', 'test_light']);
  }

  group('omni call', () {
    test('sends any command as the user, with JSON inline, from a file or '
        'from stdin', () async {
      expect((await ok(['call', 'device.list']))['devices'], isEmpty);
      await ok(['call', 'var.set', '{"name": "Guests", "value": 2}']);
      final file = File('${home.path}/args.json')
        ..writeAsStringSync('{"name": "Mode", "value": "away"}');
      await ok(['call', 'var.set', file.path]);
      await ok(['call', 'var.set', '-'], input: '{"name": "Up", "value": 1}');
      final vars = await ok(['var', 'list']);
      expect('$vars', allOf(contains('Guests'), contains('Mode')));
      expect('$vars', contains('Up'));
    });

    test('is the user, not an agent: a user-only command runs', () async {
      const secret = '{"name": "ha_token", "value": "made-up-token"}';
      final asAgent = await omni(['agent', 'call', 'web.secret.set', secret]);
      expect(asAgent.$1, 1);
      expect(asAgent.$2, contains('never pass through an agent'));
      final (code, out, err) = await omni([
        'call',
        'web.secret.set',
        '-',
      ], input: secret);
      expect(code, 0, reason: '$out $err');
      expect(await secrets.read('web/ha_token'), 'made-up-token');
    });

    test('refuses a secret typed on the command line', () async {
      for (final (command, args) in [
        ('web.secret.set', '{"name": "ha", "value": "x"}'),
        ('mqtt.broker.password', '{"id": "home", "password": "x"}'),
        ('tuya.cloud.signin', '{"accessId": "a", "accessSecret": "x"}'),
      ]) {
        final (code, out, err) = await omni(['call', command, args]);
        expect(code, 64, reason: command);
        expect(out, isEmpty);
        expect(err, contains('from a file or stdin'), reason: command);
      }
    });

    test('gets the refusals the engine gives the app', () async {
      final (unknown, out, _) = await omni(['call', 'no.such.command']);
      expect(unknown, 1);
      expect((jsonDecode(out) as Map)['ok'], isFalse);
      final (missing, out2, _) = await omni(['call', 'device.get', '{}']);
      expect(missing, 1);
      expect(((jsonDecode(out2) as Map)['error'] as Map)['type'], 'invalid');
      final (bad, _, err) = await omni(['call', 'var.set', '[1]']);
      expect(bad, 64);
      expect(err, contains('must be an object'));
    });
  });

  group('omni serial', () {
    const port = 'usb:1a86:7523';

    test('monitor prints each line and sends what is typed', () async {
      final (code, out, err) = await omni([
        'serial',
        'monitor',
        port,
        '--baud',
        '9600',
        '--seconds',
        '0.4',
      ], input: 'status\n');
      expect(code, 0, reason: err);
      expect(
        out.split('\n'),
        containsAll(['hello', 'temp: 21.5 humidity: 40', 'got status']),
      );
      expect(links.bauds, [9600]);
      expect(utf8.decode(links.opened[port]!.written), 'status\n');
    });

    test('monitor --plot prints the numbers of each line', () async {
      final (code, out, err) = await omni([
        'serial',
        'monitor',
        port,
        '--plot',
        '--seconds',
        '0.3',
      ]);
      expect(code, 0, reason: err);
      expect(const LineSplitter().convert(out).map(jsonDecode), [
        {'temp': 21.5, 'humidity': 40.0},
        {'1': 12.0, '2': 7.0},
      ]);
    });

    test('monitor stops when the board goes away', () async {
      Timer(const Duration(milliseconds: 150), () {
        links.opened[port]?.unplug();
      });
      final (code, out, _) = await omni(['serial', 'monitor', port]);
      expect(code, 1);
      expect(out, contains('$port closed: the port went away'));
    });

    test('write, set and close need a port the hub holds open', () async {
      for (final args in [
        ['write', port, 'status'],
        ['set', port, '--baud', '9600', '--dtr', 'off'],
      ]) {
        final (code, out, _) = await omni(['serial', ...args]);
        expect(code, 1, reason: '$args');
        expect(out, contains('is not open: open it first'));
      }
      expect((await ok(['serial', 'close', port]))['closed'], isFalse);
    });
  });

  group('omni rule', () {
    final rule = {
      'name': 'Evening',
      'when': ['manual'],
      'then': ['lamp.power=true'],
    };

    test('try runs a rule in a file without saving or sending it', () async {
      await addLamp();
      final file = File('${home.path}/rule.json')
        ..writeAsStringSync(jsonEncode(rule));
      final dry = await ok(['rule', 'try', file.path]);
      expect((dry['run'] as Map)['dryRun'], isTrue);
      expect((await ok(['rule', 'list']))['automations'], isEmpty);
      final lamp = await ok(['device', 'get', 'lamp']);
      expect(((lamp['device'] as Map)['state'] as Map)['power'], isNot(true));
    });

    test('try runs a saved rule by its id', () async {
      await addLamp();
      await ok([
        'rule',
        'add',
        'Evening',
        '--when',
        'manual',
        '--then',
        'lamp.power=true',
      ]);
      final dry = await ok(['rule', 'try', 'evening']);
      expect((dry['run'] as Map)['flow'], 'evening');
    });

    test('words reads a rule the way the editor shows it', () async {
      await addLamp();
      final file = File('${home.path}/rule.json')
        ..writeAsStringSync(
          jsonEncode({
            'name': 'Morning',
            'when': [
              {'time': '07:00'},
            ],
          }),
        );
      final words = await ok(['rule', 'words', file.path]);
      expect(((words['parts'] as List).single as Map)['text'], 'At 07:00');
      expect(words['missing'], 'Choose a THEN step to save.');
    });
  });

  test('link options says what a thing\'s value can drive', () async {
    await addLamp();
    await ok(['device', 'add', 'fan', '--driver', 'test_light']);
    final options = await ok(['link', 'options', 'lamp.power']);
    expect(options['modes'], contains('toggle'));
    expect(
      (options['targets'] as List).map((t) => (t as Map)['to']),
      contains('fan.power'),
    );
  });

  test('interpret reads typed words without doing them', () async {
    await addLamp();
    final read = await ok(['interpret', 'turn', 'on', 'lamp']);
    expect('$read', contains('lamp'));
    final lamp = await ok(['device', 'get', 'lamp']);
    expect(((lamp['device'] as Map)['state'] as Map)['power'], isNot(true));
  });

  group('omni update check', () {
    test('reads the newest release for the app and the firmware', () async {
      final app = await ok(['update', 'check']);
      expect(app['target'], 'app');
      expect((app['latest'] as Map)['label'], '1.2.0 (build 60)');
      expect(
        ((app['latest'] as Map)['asset'] as Map)['name'],
        'omniflow-1.2.0-android.apk',
      );
      expect(app['newer'], isTrue);
      final firmware = await ok(['update', 'check', 'firmware']);
      expect(
        ((firmware['latest'] as Map)['asset'] as Map)['name'],
        'omniflow-1.2.0-firmware.zip',
      );
    });

    test('says so when no release is out, and refuses other targets', () async {
      release = null;
      final none = await ok(['update', 'check']);
      expect(none['latest'], isNull);
      expect(none['newer'], isFalse);
      final (code, _, err) = await omni(['update', 'check', 'tv']);
      expect(code, 64);
      expect(err, contains('needs app or firmware'));
    });
  });

  test('hub pause and resume need the running hub', () async {
    for (final verb in ['pause', 'resume']) {
      final (code, out, err) = await omni(['hub', verb]);
      expect(code, 69, reason: verb);
      expect(out, isEmpty);
      expect(err.trim(), 'omni: no omni hub is running');
    }
  });

  test(
    'hub pause stops the running hub\'s listeners, not its socket',
    () async {
      final engine = await OmniEngine.open(home: home, secrets: secrets);
      final server = await LocalServer.start(engine, home: home);
      try {
        final out = StringBuffer();
        final code = await OmniCommandRunner(
          out: out,
          engineFactory: (_, {tap}) => throw StateError('the hub answers'),
          socketPath: server.path,
        ).run(['--home', home.path, 'hub', 'pause']);
        expect(code, 0, reason: '$out');
        expect((jsonDecode('$out') as Map)['running'], isFalse);
      } finally {
        await server.close();
        await engine.close();
      }
    },
  );
}
