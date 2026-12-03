import 'dart:io';

import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:test/test.dart';

import '../devices/fake_mdns.dart';

/// The sun condition through the engine: it needs home's location, and a
/// run checks it against the sun at home on the day it runs.
void main() {
  late Directory home;
  late OmniEngine engine;

  setUp(() async {
    home = await Directory.systemTemp.createTemp('omni_sun_condition');
    engine = await OmniEngine.open(
      home: home,
      secrets: InMemorySecretStore(),
      mdns: MdnsDiscovery(client: () => FakeMdns(const [])),
    );
  });

  tearDown(() async {
    await engine.close();
    await home.delete(recursive: true);
  });

  const spec = {
    'name': 'Only when dark',
    'when': ['manual'],
    'onlyIf': [
      {
        'sun': {'after': 'sunset'},
      },
    ],
    'then': [
      {
        'set': {'var': r'$Dark', 'value': true},
      },
    ],
  };

  test('waits for home to have a location, then runs only when dark', () async {
    final refused = await engine.handle('automation.save', {
      'form': 'rule',
      'spec': spec,
    });
    expect(refused['ok'], isFalse);
    expect(
      '${(refused['error'] as Map)['issues']}',
      contains('Set where home is'),
    );
    final located = await engine.handle('home.location.set', {
      'latitude': 51.5,
      'longitude': 0.0,
    });
    expect(located['ok'], isTrue, reason: '$located');
    final saved = await engine.handle('automation.save', {
      'form': 'rule',
      'trusted': true,
      'spec': spec,
    });
    expect(saved['ok'], isTrue, reason: '$saved');
    final got = await engine.handle('automation.get', {'id': 'only_when_dark'});
    expect((got['spec'] as Map)['onlyIf'], [
      {
        'sun': {'after': 'sunset', 'before': 'sunrise'},
      },
    ]);
    Future<bool> ranAt(DateTime at) async {
      final r = await engine.handle('automation.dry_run', {
        'id': 'only_when_dark',
        'at': at.toIso8601String(),
      });
      expect(r['ok'], isTrue, reason: '$r');
      final nodes = ((r['trace'] ?? r['run']) as Map)['nodes'] as List;
      return nodes.any((n) => (n as Map)['type'] == 'set_variable');
    }

    // Local midnight and noon in December, wherever the test runs: the
    // engine reads the sun at home in the clock of the machine it is on,
    // so pick times far from either event in London.
    final night = DateTime.utc(2026, 12, 21, 23).toLocal();
    final noon = DateTime.utc(2026, 12, 21, 12).toLocal();
    expect(await ranAt(night), isTrue);
    expect(await ranAt(noon), isFalse);
  });
}
