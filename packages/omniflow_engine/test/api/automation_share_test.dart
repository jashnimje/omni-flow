@Timeout(Duration(seconds: 60))
library;

import 'dart:convert';
import 'dart:io';

import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:omniflow_engine/src/api/automation_share.dart';
import 'package:test/test.dart';

import '../devices/fake_mdns.dart';

/// A light with no wire under it.
const _lamp = {
  'schemaVersion': 1,
  'id': 'test_lamp',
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
  ],
};

const _evening = {
  'name': 'Evening lights',
  'when': [
    {'time': '18:00'},
  ],
  'onlyIf': [
    {
      'between': ['17:00', '23:00'],
    },
  ],
  'then': [
    {
      'do': 'lamp.power',
      'params': {'value': true},
    },
    {'wait': 5000},
    {
      'do': 'lamp.power',
      'params': {'value': false},
    },
  ],
};

void main() {
  late Directory home;
  late OmniEngine engine;

  Future<OmniEngine> open() => OmniEngine.open(
    home: home,
    secrets: InMemorySecretStore(),
    mdns: MdnsDiscovery(client: () => FakeMdns(const [])),
  );

  setUp(() async {
    home = await Directory.systemTemp.createTemp('omni_share');
    engine = await open();
  });

  tearDown(() async {
    await engine.close();
    await home.delete(recursive: true);
  });

  Future<Map<String, Object?>> ok(
    String command, [
    Map<String, Object?> args = const {},
  ]) async {
    final result = await engine.handle(command, args);
    expect(result['ok'], isTrue, reason: '$command -> $result');
    return result;
  }

  Future<Map<String, Object?>> fails(
    String command, [
    Map<String, Object?> args = const {},
  ]) async {
    final result = await engine.handle(command, args);
    expect(result['ok'], isFalse, reason: '$command -> $result');
    return Map<String, Object?>.from(result['error'] as Map);
  }

  List<String> paths(Map<String, Object?> error) => [
    for (final i in (error['issues'] as List? ?? const []))
      '${(i as Map)['path']}',
  ];

  Future<void> addLamp() async {
    await ok('driver.register', {'manifest': _lamp});
    await ok('device.add', {
      'id': 'lamp',
      'name': 'Lamp',
      'driver': 'test_lamp',
    });
  }

  Future<String> exported(String id) async =>
      '${(await ok('automation.export', {'id': id}))['text']}';

  group('export and import', () {
    test('a rule goes out with its things named and comes back as a new '
        'automation that runs', () async {
      await addLamp();
      await ok('automation.save', {
        'form': 'rule',
        'spec': _evening,
        'trusted': true,
      });
      final out = await ok('automation.export', {'id': 'evening_lights'});
      final file = out['file'] as Map;
      expect(file['kind'], automationFileKind);
      expect(file['version'], shareFileVersion);
      expect(file['form'], 'rule');
      expect(file['name'], 'Evening lights');
      expect(file['things'], {
        'lamp': {'name': 'Lamp', 'kind': 'lighting'},
      });
      expect(out['fileName'], 'evening_lights.omniflow.json');
      expect(jsonDecode('${out['text']}'), file);
      expect((file['spec'] as Map).containsKey('enabled'), isFalse);

      final imported = await ok('automation.import', {'text': out['text']});
      expect(imported['id'], 'evening_lights_2');
      expect(imported['form'], 'rule');
      expect(imported['waitsForApproval'], isFalse);
      final got = await ok('automation.get', {'id': 'evening_lights_2'});
      final spec = Map<String, Object?>.from(got['spec'] as Map)..remove('id');
      final original = Map<String, Object?>.from(
        (await ok('automation.get', {'id': 'evening_lights'}))['spec'] as Map,
      )..remove('id');
      expect(spec, original);
      expect(got['approved'], isTrue);
      expect(engine.flows.loadedFlows, contains('evening_lights_2'));
    });

    test('an imported step that runs a command waits for approval', () async {
      await ok('device.add', {
        'id': 'mac_mini',
        'driver': 'macos_host',
        // TEST-NET: a broken guard fails to connect instead of running here.
        'host': '192.0.2.1',
      });
      await ok('automation.save', {
        'form': 'rule',
        'spec': {
          'name': 'Wake the mac',
          'when': ['manual'],
          'then': ['mac_mini.display_wake'],
        },
        'trusted': true,
      });
      expect(
        (await ok('automation.get', {'id': 'wake_the_mac'}))['approved'],
        isTrue,
      );
      final imported = await ok('automation.import', {
        'text': await exported('wake_the_mac'),
      });
      expect(imported['highRisk'], isTrue);
      expect(imported['approved'], isFalse);
      expect(imported['waitsForApproval'], isTrue);
      expect(engine.flows.loadedFlows, isNot(contains(imported['id'])));
      // Replacing the user's own copy still does not trust the file.
      final over = await ok('automation.import', {
        'text': await exported('wake_the_mac'),
        'replace': true,
      });
      expect((over['id'], over['approved']), ('wake_the_mac', false));
    });

    test('a scene comes back as a scene', () async {
      await addLamp();
      await ok('scene.save', {
        'name': 'Bright',
        'actions': ['lamp.power=true'],
        'trusted': true,
      });
      final scenes = (await ok('scene.list'))['scenes'] as List;
      final id = '${(scenes.single as Map)['id']}';
      final imported = await ok('automation.import', {
        'text': await exported(id),
      });
      expect(imported['form'], 'scene');
      expect(((await ok('scene.list'))['scenes'] as List), hasLength(2));
    });

    test('a file that is not an automation is refused with where', () async {
      expect(
        (await fails('automation.import', {'text': 'not json'}))['type'],
        'invalid',
      );
      expect(
        paths(
          await fails('automation.import', {
            'text': jsonEncode({'kind': 'photo', 'version': 1}),
          }),
        ),
        ['kind'],
      );
      final newer = await fails('automation.import', {
        'text': jsonEncode({
          'kind': automationFileKind,
          'version': shareFileVersion + 1,
          'form': 'rule',
          'spec': _evening,
        }),
      });
      expect(paths(newer), ['version']);
      expect('${newer['message']}', contains('newer'));
      final template = await fails('automation.import', {
        'text': jsonEncode({'kind': templateFileKind, 'version': 1}),
      });
      expect('${template['message']}', contains('template'));
      expect(
        paths(
          await fails('automation.import', {
            'text': jsonEncode({
              'kind': automationFileKind,
              'version': 1,
              'form': 'poem',
              'spec': 'x',
            }),
          }),
        ),
        unorderedEquals(['form', 'spec']),
      );
    });

    test('a spec that is not a rule is refused at its own paths', () async {
      await addLamp();
      final error = await fails('automation.import', {
        'text': jsonEncode({
          'kind': automationFileKind,
          'version': 1,
          'form': 'rule',
          'spec': {
            'name': 'Broken',
            'when': [
              {'time': '25:00'},
            ],
            'then': [
              {
                'do': 'lamp.power',
                'params': {'value': true},
              },
            ],
          },
        }),
      });
      expect(paths(error), contains('spec.when[0].time'));
    });

    test('things this home lacks are named, checked first, and can be '
        'pointed at your own', () async {
      await addLamp();
      final text = jsonEncode({
        'kind': automationFileKind,
        'version': 1,
        'form': 'rule',
        'name': 'Hall at night',
        'spec': {
          'name': 'Hall at night',
          'when': [
            {'time': '22:00'},
          ],
          'then': [
            {
              'do': 'hall_light.power',
              'params': {'value': true},
            },
          ],
        },
        'things': {
          'hall_light': {'name': 'Hall light', 'kind': 'lighting'},
        },
      });
      final missing = await fails('automation.import', {'text': text});
      expect(paths(missing), ['things.hall_light']);
      expect('${missing['message']}', contains('Hall light'));
      final check = await ok('automation.import', {
        'text': text,
        'check': true,
      });
      expect(check['missing'], [
        {'id': 'hall_light', 'name': 'Hall light', 'kind': 'lighting'},
      ]);
      expect(
        ((await ok('automation.list'))['automations'] as List),
        isEmpty,
        reason: 'a check saves nothing',
      );
      final saved = await ok('automation.import', {
        'text': text,
        'things': {'hall_light': 'lamp'},
      });
      final spec =
          (await ok('automation.get', {'id': saved['id']}))['spec'] as Map;
      expect(((spec['then'] as List).single as Map)['do'], 'lamp.power');
    });
  });

  group('saved templates', () {
    test('a rule becomes a template with a blank for each thing and time, '
        'filled the same way as the built-in ones', () async {
      await addLamp();
      await ok('automation.save', {
        'form': 'rule',
        'spec': _evening,
        'trusted': true,
      });
      final saved = await ok('automation.template.save', {
        'id': 'evening_lights',
        'name': 'Lights for the evening',
      });
      final template = saved['template'] as Map;
      expect(template['id'], 'my_lights_for_the_evening');
      expect(template['user'], isTrue);
      expect(template['category'], userTemplateCategory);
      final placeholders = {
        for (final p in template['placeholders'] as List)
          (p as Map)['key']: (p['kind'], p['default']),
      };
      expect(placeholders, {
        'time': ('time', '18:00'),
        'from': ('time', '17:00'),
        'until': ('time', '23:00'),
        'switch': ('toggle', 'lamp.power'),
        'wait': ('duration', 5000),
      });

      final listed = (await ok('automation.templates'))['templates'] as List;
      expect(
        listed.map((t) => (t as Map)['id']),
        containsAll(['arrive_home', 'my_lights_for_the_evening']),
      );
      final filled = await ok('automation.templates', {
        'id': 'my_lights_for_the_evening',
        'values': {'time': '19:30', 'wait': 60000},
      });
      final spec = ((filled['templates'] as List).single as Map)['spec'] as Map;
      expect(spec['when'], [
        {'time': '19:30'},
      ]);
      expect((spec['then'] as List)[0], {
        'do': 'lamp.power',
        'params': {'value': true},
      });
      expect((spec['then'] as List)[1], {'wait': 60000});
      await ok('automation.save', {
        'form': 'rule',
        'spec': {...spec, 'name': 'From my template'},
        'trusted': true,
      });

      // It is kept in the engine's home across a restart.
      await engine.close();
      engine = await open();
      final again = (await ok('automation.templates'))['templates'] as List;
      expect(
        again.map((t) => (t as Map)['id']),
        contains('my_lights_for_the_evening'),
      );
      await ok('automation.template.remove', {
        'id': 'my_lights_for_the_evening',
      });
      expect(
        ((await ok('automation.templates'))['templates'] as List).map(
          (t) => (t as Map)['id'],
        ),
        isNot(contains('my_lights_for_the_evening')),
      );
      expect(
        (await fails('automation.template.remove', {
          'id': 'arrive_home',
        }))['type'],
        'not_found',
      );
    });

    test(
      'a template goes out as a file and comes back marked imported',
      () async {
        await addLamp();
        await ok('automation.save', {
          'form': 'rule',
          'spec': _evening,
          'trusted': true,
        });
        await ok('automation.template.save', {'id': 'evening_lights'});
        final out = await ok('automation.template.export', {
          'id': 'my_evening_lights',
        });
        expect((out['file'] as Map)['kind'], templateFileKind);
        final imported = await ok('automation.template.import', {
          'text': out['text'],
        });
        final template = imported['template'] as Map;
        expect(template['id'], 'my_evening_lights_2');
        expect(template['imported'], isTrue);
        final listed = ((await ok('automation.templates'))['templates'] as List)
            .cast<Map>()
            .firstWhere((t) => t['id'] == 'my_evening_lights_2');
        expect(listed['imported'], isTrue);
        final filled = await ok('automation.templates', {
          'id': 'my_evening_lights_2',
          'values': const {},
        });
        expect(
          ((filled['templates'] as List).single as Map)['imported'],
          isTrue,
        );
      },
    );

    test('a template file that does not fill to a rule is refused', () async {
      final unknown = await fails('automation.template.import', {
        'text': jsonEncode({
          'kind': templateFileKind,
          'version': 1,
          'template': {
            'name': 'Odd',
            'placeholders': [
              {'key': 'light', 'label': 'Light', 'kind': 'toggle'},
            ],
            'spec': {
              'name': 'Odd',
              'when': ['manual'],
              'then': [
                {
                  'do': '<lamp>',
                  'params': {'value': true},
                },
              ],
            },
          },
        }),
      });
      expect(paths(unknown), ['template.spec']);
      final kind = await fails('automation.template.import', {
        'text': jsonEncode({
          'kind': templateFileKind,
          'version': 1,
          'template': {
            'name': 'Odd',
            'placeholders': [
              {'key': 'x', 'kind': 'program'},
            ],
            'spec': {'name': 'Odd'},
          },
        }),
      });
      expect(paths(kind), ['template.placeholders[0].kind']);
      final notRule = await fails('automation.template.import', {
        'text': jsonEncode({
          'kind': templateFileKind,
          'version': 1,
          'template': {
            'name': 'Odd',
            'placeholders': const [],
            'spec': {
              'name': 'Odd',
              'when': [
                {'time': 'noon'},
              ],
              'then': ['wait:1s'],
            },
          },
        }),
      });
      expect(paths(notRule), contains('template.spec.when[0].time'));
    });

    test('only a rule becomes a template', () async {
      await addLamp();
      await ok('scene.save', {
        'name': 'Bright',
        'actions': ['lamp.power=true'],
        'trusted': true,
      });
      final id =
          '${(((await ok('scene.list'))['scenes'] as List).single as Map)['id']}';
      expect(
        (await fails('automation.template.save', {'id': id}))['message'],
        contains('Only a rule'),
      );
    });
  });

  test('omni share writes a file and adds it back', () async {
    await addLamp();
    await ok('automation.save', {
      'form': 'rule',
      'spec': _evening,
      'trusted': true,
    });
    await engine.close();
    final file = '${home.path}/evening.json';
    Future<(int, String)> omni(List<String> args) async {
      final out = StringBuffer();
      final code = await OmniCommandRunner(
        out: out,
        input: const Stream.empty(),
        engineFactory: (h, {tap}) => OmniEngine.open(
          home: h,
          secrets: InMemorySecretStore(),
          tap: tap,
          mdns: MdnsDiscovery(client: () => FakeMdns(const [])),
        ),
      ).run(['--home', home.path, ...args]);
      return (code, out.toString());
    }

    expect(
      (await omni(['share', 'export', 'evening_lights', '--out', file])).$1,
      0,
    );
    expect(
      jsonDecode(await File(file).readAsString())['kind'],
      automationFileKind,
    );
    final (checked, words) = await omni(['share', 'import', file, '--check']);
    expect(checked, 0, reason: words);
    expect(words, contains('"missing": []'));
    expect((await omni(['share', 'import', file])).$1, 0);
    expect((await omni(['share', 'save-template', 'evening_lights'])).$1, 0);
    engine = await open();
    expect(
      ((await ok('automation.list'))['automations'] as List).map(
        (a) => (a as Map)['id'],
      ),
      containsAll(['evening_lights', 'evening_lights_2']),
    );
    expect(
      ((await ok('automation.templates'))['templates'] as List).map(
        (t) => (t as Map)['id'],
      ),
      contains('my_evening_lights'),
    );
  });

  test('an agent reads exports, and imports at setup, always untrusted', () {
    for (final c in ['automation.export', 'automation.template.export']) {
      expect(agentRefusal(c, const {}, AgentAccess.read), isNull);
    }
    for (final c in [
      'automation.import',
      'automation.template.import',
      'automation.template.save',
      'automation.template.remove',
    ]) {
      expect(agentRefusal(c, const {}, AgentAccess.read), isNotNull);
      expect(agentRefusal(c, const {}, AgentAccess.setup), isNull);
    }
  });
}
