import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:omniflow_engine/src/dag/message_parts.dart';
import 'package:omniflow_engine/src/dag/untrusted_templates.dart';
import 'package:test/test.dart';

/// London, on the Greenwich line, so UTC times read as its clock in
/// winter: sunset near 15:53 on 21 December and 20:21 on 21 June.
const london = (latitude: 51.5, longitude: 0.0);

/// North of the Arctic Circle: no sunrise in late December, no sunset in
/// late June.
const north = (latitude: 69.65, longitude: 18.96);

bool dark(DateTime at, HomeLocation home, {int after = 0, int before = 0}) =>
    inSunWindow(
      at,
      home,
      after: SunEvent.sunset,
      before: SunEvent.sunrise,
      afterOffset: after,
      beforeOffset: before,
    );

bool light(DateTime at, HomeLocation home) =>
    inSunWindow(at, home, after: SunEvent.sunrise, before: SunEvent.sunset);

Map<String, Object?> rule(Map<String, Object?> extra) => normalizeRule({
  'name': 'Test',
  'when': [
    {'manual': true},
  ],
  'then': [
    {
      'notify': {'title': 'hi'},
    },
  ],
  ...extra,
});

List<String> issuePaths(void Function() f) {
  try {
    f();
  } on ValidationException catch (e) {
    return [for (final i in e.issues) i.path];
  }
  return const [];
}

void main() {
  group('the sun window', () {
    test(
      'moves with the seasons: 18:00 is dark in winter, light in summer',
      () {
        expect(dark(DateTime.utc(2026, 12, 21, 18), london), isTrue);
        expect(light(DateTime.utc(2026, 12, 21, 18), london), isFalse);
        expect(dark(DateTime.utc(2026, 6, 21, 18), london), isFalse);
        expect(light(DateTime.utc(2026, 6, 21, 18), london), isTrue);
      },
    );

    test('crosses midnight and ends at sunrise', () {
      expect(dark(DateTime.utc(2026, 12, 21, 2), london), isTrue);
      expect(dark(DateTime.utc(2026, 12, 21, 7, 50), london), isTrue);
      expect(dark(DateTime.utc(2026, 12, 21, 8, 30), london), isFalse);
      expect(dark(DateTime.utc(2026, 12, 21, 12), london), isFalse);
    });

    test('takes an offset at each end', () {
      // 15:40 is before sunset (about 15:53), and inside 30 min before it.
      final at = DateTime.utc(2026, 12, 21, 15, 40);
      expect(dark(at, london), isFalse);
      expect(dark(at, london, after: -30), isTrue);
      // An hour before sunrise the window that ends 90 min early is over.
      final morning = DateTime.utc(2026, 12, 21, 7);
      expect(dark(morning, london), isTrue);
      expect(dark(morning, london, before: -90), isFalse);
    });

    test('holds through a polar night and not through a polar day', () {
      expect(dark(DateTime.utc(2026, 12, 21, 12), north), isTrue);
      expect(light(DateTime.utc(2026, 12, 21, 12), north), isFalse);
      expect(dark(DateTime.utc(2026, 6, 21, 0), north), isFalse);
      expect(light(DateTime.utc(2026, 6, 21, 0), north), isTrue);
    });

    test('a sun_window rule reads the run\'s home, and none means no', () {
      const rule = {
        'type': 'sun_window',
        'after': 'sunset',
        'before': 'sunrise',
      };
      final at = DateTime.utc(2026, 12, 21, 18);
      expect(evaluateRule(rule, EvalContext(now: at, home: london)), isTrue);
      expect(evaluateRule(rule, EvalContext(now: at)), isFalse);
    });
  });

  group('the sun condition in a rule', () {
    test('fills the other end and keeps only offsets that move it', () {
      final r = rule({
        'onlyIf': [
          {
            'sun': {'after': 'sunset', 'afterOffset': -30, 'beforeOffset': 0},
          },
        ],
      });
      expect(r['onlyIf'], [
        {
          'sun': {'after': 'sunset', 'before': 'sunrise', 'afterOffset': -30},
        },
      ]);
      final before = rule({
        'onlyIf': [
          {
            'sun': {'before': 'sunset'},
          },
        ],
      });
      expect(before['onlyIf'], [
        {
          'sun': {'after': 'sunrise', 'before': 'sunset'},
        },
      ]);
    });

    test('compiles to a sun window and reads in words', () {
      final flow = compileRule(
        rule({
          'onlyIf': [
            {
              'sun': {'after': 'sunset', 'afterOffset': -30},
            },
          ],
        }),
      ).flow;
      final node = (flow['nodes'] as List).cast<Map>().firstWhere(
        (n) => n['type'] == 'sun_window',
      );
      expect(node['config'], {
        'after': 'sunset',
        'before': 'sunrise',
        'afterOffsetMinutes': -30,
      });
      expect(node['label'], 'only if between 30 min before sunset and sunrise');
      expect(
        sunConditionWords({'after': 'sunrise', 'before': 'sunset'}),
        'between sunrise and sunset',
      );
    });

    test('refuses the same event at both ends, odd events and offsets', () {
      expect(
        issuePaths(
          () => rule({
            'onlyIf': [
              {
                'sun': {'after': 'sunset', 'before': 'sunset'},
              },
            ],
          }),
        ),
        ['onlyIf[0].sun.before'],
      );
      expect(
        issuePaths(
          () => rule({
            'onlyIf': [
              {
                'sun': {'after': 'noon', 'afterOffset': 900},
              },
            ],
          }),
        ),
        containsAll(['onlyIf[0].sun.after', 'onlyIf[0].sun.afterOffset']),
      );
      expect(
        issuePaths(
          () => rule({
            'onlyIf': [
              {'sun': <String, Object?>{}},
            ],
          }),
        ),
        ['onlyIf[0].sun'],
      );
    });

    test('needs home to have a location, like a sun trigger', () {
      final flow = FlowSpec.parse(
        compileRule(
          rule({
            'onlyIf': [
              {
                'sun': {'after': 'sunset'},
              },
            ],
          }),
        ).flow,
      );
      final issues = validateFlow(
        flow,
        refs: const FlowReferences(homeLocationSet: false),
      );
      expect(issues.map((i) => i.message), contains(homeLocationMissing));
    });
  });

  group('the message trigger', () {
    test('normalizes, compiles and reads in words', () {
      final r = normalizeRule({
        'name': 'Door',
        'when': [
          {'mqtt': 'home/+/door', 'path': 'state', 'value': 'open'},
        ],
        'then': [
          {
            'notify': {'title': 'Door {{msg.topic}}'},
          },
        ],
      });
      expect(r['when'], [
        {'mqtt': 'home/+/door', 'path': 'state', 'value': 'open'},
      ]);
      final node = (compileRule(r).flow['nodes'] as List).cast<Map>().first;
      expect(node['type'], 'mqtt_message');
      expect(node['config'], {
        'topic': 'home/+/door',
        'path': 'state',
        'value': 'open',
      });
      expect(
        mqttTriggerWords((r['when'] as List)[0] as Map<String, Object?>),
        'a message arrives on home/+/door with state at "open"',
      );
    });

    test('refuses a bad filter, a value with no path and a bad broker', () {
      List<String> paths(Map<String, Object?> t) => issuePaths(
        () => normalizeRule({
          'name': 'X',
          'when': [t],
          'then': ['wait:1s'],
        }),
      );
      expect(paths({'mqtt': 'home/#/x'}), ['when[0].mqtt']);
      expect(paths({'mqtt': 'home/a+'}), ['when[0].mqtt']);
      expect(paths({'mqtt': ''}), ['when[0].mqtt']);
      expect(paths({'mqtt': 'a', 'value': 1}), ['when[0].value']);
      expect(paths({'mqtt': 'a', 'broker': 'Not ok'}), ['when[0].broker']);
      expect(paths({'mqtt': 'a', 'path': 'a..b'}), ['when[0].path']);
      expect(paths({'mqtt': 'a', 'topic': 'b'}), ['when[0].topic']);
    });

    test('matches the topic, the broker, the text and a value at a path', () {
      Map<String, Object?>? fire(
        Map<String, Object?> c,
        String topic,
        String text, {
        String broker = 'home',
      }) => mqttTriggerMessage(
        c,
        broker: broker,
        defaultBroker: 'home',
        topic: topic,
        text: text,
      );
      final any = {'topic': 'home/#'};
      expect(fire(any, 'home/a/b', 'x')?['payload'], 'x');
      expect(fire(any, 'away/a', 'x'), isNull);
      expect(fire(any, 'home/a', 'x', broker: 'other'), isNull);
      expect(
        fire({...any, 'broker': 'other'}, 'home/a', 'x', broker: 'other'),
        isNotNull,
      );
      final text = {'topic': 'door', 'payload': 'open'};
      expect(fire(text, 'door', 'open'), isNotNull);
      expect(fire(text, 'door', 'closed'), isNull);
      final value = {'topic': 'sensor', 'path': 'temp.c', 'value': 21};
      final hit = fire(value, 'sensor', '{"temp": {"c": 21.0}}');
      expect(hit?['value'], 21.0);
      expect(hit?['payload'], {
        'temp': {'c': 21.0},
      });
      expect(fire(value, 'sensor', '{"temp": {"c": 22}}'), isNull);
      expect(fire({'topic': 'sensor', 'path': 'temp'}, 'sensor', '5'), isNull);
      expect(
        fire(
          {'topic': 'sensor', 'path': 'list.1'},
          'sensor',
          '{"list":[1,2]}',
        )?['value'],
        2,
      );
    });

    test('checks the broker against the brokers there are', () {
      Iterable<String> messages(Set<String>? brokers, [String? broker]) {
        final issues = IssueCollector();
        checkMqttTrigger(
          {'topic': 'a', 'broker': ?broker},
          r'$',
          issues,
          brokers,
        );
        return issues.issues.map((i) => i.message);
      }

      expect(messages(null), isEmpty);
      expect(messages({}), [contains('add a broker first')]);
      expect(messages({'home'}, 'other'), ['there is no broker other']);
      expect(messages({'home'}, 'home'), isEmpty);
    });
  });

  group('the publish step', () {
    test('normalizes to the short form and compiles', () {
      final r = rule({
        'then': [
          {
            'publish': {
              'topic': 'home/lamp/set',
              'payload': {'on': true},
              'retain': false,
              'qos': 1,
            },
          },
        ],
      });
      expect(r['then'], [
        {
          'publish': {
            'topic': 'home/lamp/set',
            'payload': {'on': true},
          },
        },
      ]);
      final node = (compileRule(r).flow['nodes'] as List).cast<Map>().last;
      expect(node['type'], 'mqtt_publish');
      expect(node['label'], 'send a message on home/lamp/set');
    });

    test('refuses wildcards, a bad QoS and unknown keys', () {
      expect(
        issuePaths(
          () => rule({
            'then': [
              {
                'publish': {'topic': 'home/+', 'qos': 3, 'colour': 'red'},
              },
            ],
          }),
        ),
        containsAll([
          'then[0].publish.topic',
          'then[0].publish.qos',
          'then[0].publish.colour',
        ]),
      );
    });

    test('an agent\'s rule cannot publish what its trigger brought', () {
      final flow = FlowSpec.parse(
        compileRule(
          normalizeRule({
            'name': 'Relay',
            'when': [
              {'mqtt': 'in'},
            ],
            'then': [
              {
                'publish': {'topic': 'out', 'payload': '{{msg.payload}}'},
              },
            ],
          }),
        ).flow,
      );
      expect(untrustedTriggerTextProblem(flow), isNotNull);
    });
  });

  group('the webhook trigger', () {
    test('normalizes, compiles and checks the webhook exists', () {
      final r = normalizeRule({
        'name': 'Hook',
        'when': [
          {'webhook': 'door_bell'},
        ],
        'then': ['wait:1s'],
      });
      final json = compileRule(r).flow;
      final flow = FlowSpec.parse(json);
      final node = (json['nodes'] as List).cast<Map>().first;
      expect(node['type'], 'webhook');
      expect(node['config'], {'webhook': 'door_bell'});
      final missing = validateFlow(
        flow,
        refs: const FlowReferences(webhooks: {'other'}),
      );
      expect(missing.single.message, contains('there is no webhook door_bell'));
      expect(
        validateFlow(flow, refs: const FlowReferences(webhooks: {'door_bell'})),
        isEmpty,
      );
    });
  });

  test('the new node types are known to the validator', () {
    for (final t in ['mqtt_message', 'webhook', 'mqtt_publish', 'sun_window']) {
      expect(builtInNodeTypes, contains(t));
    }
    expect(mqttTopicMatches('a/+/c', 'a/b/c'), isTrue);
    expect(mqttTopicMatches('a/#', 'a'), isTrue);
    expect(mqttTopicMatches('a/+', 'a/b/c'), isFalse);
  });
}
