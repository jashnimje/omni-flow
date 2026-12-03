@Timeout(Duration(seconds: 60))
library;

import 'dart:io';

import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:omniflow_engine/src/lights/light_fade.dart';
import 'package:omniflow_engine/src/lights/light_rig.dart';
import 'package:test/test.dart';

import '../devices/fake_mdns.dart';

/// A dimmable white light on the virtual transport: commands are taken as
/// sent, so the stored state shows each step of a fade.
const _lamp = {
  'schemaVersion': 1,
  'id': 'test_fade_lamp',
  'name': 'Test lamp',
  'category': 'lighting',
  'transport': {'type': 'virtual'},
  'capabilities': [
    {
      'id': 'power',
      'type': 'toggle',
      'label': 'Power',
      'command': {'set': 'power', 'value': '{{value}}'},
      'stateJsonPath': r'$.power',
    },
    {
      'id': 'brightness',
      'type': 'level',
      'label': 'Brightness',
      'params': {
        'value': {'type': 'number', 'integer': true, 'min': 1, 'max': 100},
      },
      'command': {'set': 'brightness', 'value': '{{value}}'},
      'stateJsonPath': r'$.brightness',
    },
  ],
};

void main() {
  late Directory home;
  late OmniEngine engine;

  Future<Map<String, Object?>> ok(
    String command, [
    Map<String, Object?> args = const {},
  ]) async {
    final r = await engine.handle(command, args);
    expect(r['ok'], isTrue, reason: '$command: $r');
    return r;
  }

  final rule = {
    'name': 'Wind down',
    'when': [
      {'manual': true},
    ],
    'then': [
      {
        'fade': {'light': 'lamp', 'brightness': 20, 'minutes': 30},
      },
    ],
  };

  setUp(() async {
    home = await Directory.systemTemp.createTemp('omni_fade_rule');
    engine = await OmniEngine.open(
      home: home,
      secrets: InMemorySecretStore(),
      mdns: MdnsDiscovery(client: () => FakeMdns(const [])),
    );
    await ok('driver.register', {'manifest': _lamp});
    await ok('device.add', {
      'id': 'lamp',
      'name': 'Lamp',
      'driver': 'test_fade_lamp',
    });
    await ok('device.invoke', {
      'id': 'lamp',
      'capability': 'brightness',
      'params': {'value': 80},
    });
  });

  tearDown(() async {
    await engine.close();
    await home.delete(recursive: true);
  });

  test('the editor and the cards read the fade in the user\'s names', () async {
    final words = await ok('rule.words', {'rule': rule});
    final step = (words['parts'] as List).cast<Map>().last;
    expect(step['text'], 'Fade Lamp to 20% over 30 min');
    expect((step['words'] as List).single, {
      'text': 'Fade Lamp to 20% over 30 min',
      'blank': 'form',
    });
    expect(words['missing'], isNull);

    final dry = await ok('automation.dry_run', {'form': 'rule', 'spec': rule});
    final nodes = ((dry['run'] as Map)['nodes'] as List).cast<Map>();
    expect(nodes.last['label'], 'fade Lamp to 20% over 30 min');
    expect((nodes.last['output'] as Map)['result'], {
      'dryRun': true,
      'deviceId': 'lamp',
      'brightness': 20,
      'minutes': 30,
    });
  });

  test(
    'a light that cannot take the fade is refused at its rule path',
    () async {
      final r = await engine.handle('automation.save', {
        'form': 'rule',
        'trusted': true,
        'spec': {
          ...rule,
          'then': [
            {
              'fade': {'light': 'lamp', 'kelvin': 2700, 'minutes': 30},
            },
          ],
        },
      });
      expect(r['ok'], isFalse);
      final issues = ((r['error'] as Map)['issues'] as List).cast<Map>();
      expect(issues.single['path'], 'then[0].fade.lights[0]');
      expect(issues.single['message'], 'lamp has no white temperature to fade');
    },
  );

  test('a saved rule steps the light through the engine, marked as the '
      'rule', () async {
    final saved = await ok('automation.save', {
      'form': 'rule',
      'trusted': true,
      'spec': rule,
    });
    final waits = <Duration>[];
    final fader = LightFader(DeviceLightBus(engine.registry, engine.devices));
    // The run's own sleep would take the whole 30 minutes: this one is
    // instant and keeps each wait.
    engine.flows.lightFader = (fade, {flowId, required sleep}) =>
        fader.fade(fade, flowId: flowId, sleep: (d) async => waits.add(d));
    final history = <String?>[];
    final sub = engine.devices.events.listen((e) => history.add(e.by));
    await ok('automation.run', {'id': saved['id']});
    await engine.flows.settle();
    await sub.cancel();
    final lamp = (await ok('device.get', {'id': 'lamp'}))['device'] as Map;
    expect((lamp['state'] as Map)['brightness'], 20);
    // 60 of 99 steps of the scale, each a whole percent.
    expect(waits, hasLength(61));
    expect(history.toSet(), {'wind_down'});
    final log = await ok('automation.log', {'id': saved['id']});
    final run = (log['runs'] as List).cast<Map>().first;
    final fade = (run['nodes'] as List).cast<Map>().last;
    expect((fade['output'] as Map)['result'], containsPair('ended', 'reached'));
  });
}
