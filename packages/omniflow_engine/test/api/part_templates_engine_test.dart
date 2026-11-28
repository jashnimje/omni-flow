@Timeout(Duration(seconds: 60))
library;

import 'dart:io';

import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:test/test.dart';

import '../devices/fake_mdns.dart';

/// The part templates through the engine's commands: listed with `parts`,
/// filled by id, and saved as rules on a board's named pins.
void main() {
  late Directory home;
  late OmniEngine engine;

  setUp(() async {
    home = await Directory.systemTemp.createTemp('omni_part_templates');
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

  Future<Map<String, Object?>> ok(
    String command, [
    Map<String, Object?> args = const {},
  ]) async {
    final r = await engine.handle(command, args);
    expect(r['ok'], isTrue, reason: '$command: $r');
    return r;
  }

  Future<Map<String, Object?>> filled(
    String id,
    Map<String, Object?> values,
  ) async {
    final r = await ok('automation.templates', {'id': id, 'values': values});
    return Map<String, Object?>.from(
      ((r['templates'] as List).single as Map)['spec'] as Map,
    );
  }

  test('the gallery leaves them out and parts lists them', () async {
    final gallery = (await ok('automation.templates'))['templates'] as List;
    expect([
      for (final t in gallery.cast<Map>()) t['id'],
    ], isNot(contains('motion_light_while')));
    final parts =
        (await ok('automation.templates', {'parts': true}))['templates']
            as List;
    expect(
      [for (final t in parts.cast<Map>()) t['id']],
      [
        'motion_light_while',
        'motion_light_for',
        'button_toggle',
        'contact_opened',
      ],
    );
  });

  test('each part template fills into a rule that saves on a board', () async {
    // TEST-NET: the board is never reached, so only the rules are checked.
    await ok('device.add', {
      'id': 'hall',
      'name': 'Hall board',
      'driver': 'omniflow_board',
      'host': '192.0.2.10',
      'settings': {
        'pins': {
          'motion': {'pin': 15, 'mode': 'in', 'kind': 'motion'},
          'button': {'pin': 14, 'mode': 'in_pullup', 'kind': 'button'},
          'front_door': {'pin': 13, 'mode': 'in_pullup', 'kind': 'contact'},
        },
      },
    });
    await ok('device.add', {
      'id': 'lamp',
      'name': 'Lamp',
      'driver': 'philips_wiz_udp',
      'host': '192.0.2.11',
    });
    final list = await ok('device.list', {'withCapabilities': true});
    final device = (list['devices'] as List).cast<Map>().firstWhere(
      (d) => d['id'] == 'hall',
    );
    final labels = {
      for (final c in (device['capabilities'] as List).cast<Map>())
        c['id']: c['label'],
    };
    expect(labels['motion.pressed'], 'motion seen');
    expect(labels['front_door.released'], 'front door opened');

    for (final (id, values) in [
      (
        'motion_light_while',
        {
          'motion': 'hall.motion',
          'light': 'lamp.power',
          'from': '23:00',
          'to': '06:00',
          'level': 'lamp.brightness',
          'brightness': 40,
        },
      ),
      ('motion_light_for', {'motion': 'hall.motion', 'light': 'lamp.power'}),
      (
        'button_toggle',
        {'button': 'hall.button.pressed', 'light': 'lamp.power'},
      ),
      (
        'contact_opened',
        {'contact': 'hall.front_door', 'title': 'Front door opened'},
      ),
    ]) {
      final spec = await filled(id, values);
      final saved = await ok('automation.save', {
        'form': 'rule',
        'spec': {...spec, 'name': '$id test'},
        'trusted': true,
      });
      expect(saved['id'], isNotNull, reason: id);
    }
  });
}
