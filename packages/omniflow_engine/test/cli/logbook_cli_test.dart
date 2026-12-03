import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart' show UsageException;
import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:test/test.dart';

/// `omni logbook`, `omni history` and `omni energy cost` send the same
/// commands the app's Logbook, history chart and Energy pages do.
void main() {
  late Directory home;
  final secrets = InMemorySecretStore();

  setUp(() async {
    home = await Directory.systemTemp.createTemp('omni_logbook_cli');
  });

  tearDown(() => home.delete(recursive: true));

  Future<(int, String)> omni(List<String> args) async {
    final out = StringBuffer();
    final code = await OmniCommandRunner(
      out: out,
      input: const Stream.empty(),
      engineFactory: (h, {tap}) =>
          OmniEngine.open(home: h, secrets: secrets, tap: tap),
    ).run(['--home', home.path, ...args]);
    return (code, out.toString());
  }

  test('the logbook, a series and energy cost have verbs', () async {
    var (code, out) = await omni([
      'logbook',
      '--kinds',
      'automation,person',
      '--limit',
      '5',
    ]);
    expect(code, 0, reason: out);
    expect((jsonDecode(out) as Map)['entries'], isEmpty);

    (code, out) = await omni(['history', 'nobody', 'temperature']);
    expect(code, 1);
    expect(out, contains('not_found'));

    (code, out) = await omni([
      'energy',
      'cost',
      '--period',
      'week',
      '--count',
      '3',
    ]);
    expect(code, 0, reason: out);
    expect((jsonDecode(out) as Map)['points'], hasLength(3));

    await expectLater(
      omni(['logbook', '--limit', 'many']),
      throwsA(isA<UsageException>()),
    );
  });
}
