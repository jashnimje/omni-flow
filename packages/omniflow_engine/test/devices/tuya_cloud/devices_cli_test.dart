@TestOn('mac-os || linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart' show UsageException;
import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:omniflow_engine/src/cli/devices_cli.dart';
import 'package:test/test.dart';

/// The verbs parse and reach the engine. The commands themselves are
/// registered by the integrator, so until then the engine answers that it
/// does not know them, which still shows what was sent.
void main() {
  late Directory home;

  setUp(() async {
    home = await Directory.systemTemp.createTemp('omni_devices_cli');
  });

  tearDown(() => home.delete(recursive: true));

  Future<(int, String)> omni(List<String> args, {String input = ''}) async {
    final out = StringBuffer();
    final runner = OmniCommandRunner(
      out: out,
      input: Stream.value(utf8.encode(input)),
      engineFactory: (h, {tap}) =>
          OmniEngine.open(home: h, secrets: InMemorySecretStore(), tap: tap),
    );
    deviceDriverCommands().forEach(runner.addCommand);
    final code = await runner.run(['--home', home.path, ...args]);
    return (code, out.toString());
  }

  test('fetch needs thing ids', () async {
    await expectLater(
      omni(['tuya', 'cloud', 'fetch']),
      throwsA(isA<UsageException>()),
    );
  });

  test('signin reads the secret from the input and never prints it', () async {
    final (code, out) = await omni([
      'tuya',
      'cloud',
      'signin',
      '--region',
      'in',
      '--access-id',
      'abc123',
    ], input: 'the-secret-value\n');
    expect(out, startsWith('Access Secret: '));
    expect(out, isNot(contains('the-secret-value')));
    expect(code, isNot(0), reason: 'not registered yet: $out');
  });

  test('signin without a secret is a usage error', () async {
    await expectLater(
      omni([
        'tuya',
        'cloud',
        'signin',
        '--region',
        'in',
        '--access-id',
        'abc123',
      ]),
      throwsA(isA<UsageException>()),
    );
  });

  test('wled info and esphome info take one id', () async {
    await expectLater(omni(['wled', 'info']), throwsA(isA<UsageException>()));
    await expectLater(
      omni(['esphome', 'info', 'a', 'b']),
      throwsA(isA<UsageException>()),
    );
  });
}
