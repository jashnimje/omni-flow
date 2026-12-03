import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omniflow_app/ui/automations/automations.dart';
import 'package:omniflow_app/ui/automations/rule_blocks.dart'
    show ConditionGroupPage;

import 'automations_fixtures.dart';
import 'fake_engine.dart';

/// A rule with a WHEN and a THEN, to add the new parts to.
const _base = <String, Object?>{
  'name': 'Depth',
  'when': [
    {'manual': true},
  ],
  'then': [
    {
      'notify': {'title': 'Hi'},
    },
  ],
};

Future<void> _open(
  WidgetTester tester,
  FakeEngine engine, [
  Map<String, Object?> spec = _base,
]) => pumpPushed(tester, engine, RuleEditorPage(initial: spec));

Future<void> _type(WidgetTester tester, String key, String text) async {
  final field = find.descendant(
    of: find.byKey(ValueKey(key)),
    matching: find.byType(TextField),
  );
  await tester.enterText(
    field.evaluate().isEmpty ? find.byKey(ValueKey(key)) : field,
    text,
  );
  await tester.pump();
}

Future<void> _save(WidgetTester tester) async {
  await tapKey(tester, 'rule-save');
}

bool _doneEnabled(WidgetTester tester) => buttonEnabled(tester, 'form-done');

void main() {
  late FakeEngine engine;

  setUp(() {
    engine = automationsEngine()
      ..answers['home.location'] = {
        'ok': true,
        'location': {'latitude': 19.07, 'longitude': 72.87},
        'today': {
          'sunrise': '2026-12-02T01:20:00Z',
          'sunset': '2026-12-02T12:30:00Z',
        },
      }
      ..answers['mqtt.broker.list'] = {
        'ok': true,
        'brokers': [
          {'id': 'home', 'name': 'Home broker', 'isDefault': true},
          {'id': 'garage', 'name': 'Garage broker'},
        ],
      }
      ..answers['webhook.list'] = {
        'ok': true,
        'webhooks': [
          {'id': 'doorbell', 'name': 'Doorbell'},
        ],
      };
  });

  group('Only if groups', () {
    testWidgets('any of these holds its own checks on its own page', (
      tester,
    ) async {
      await _open(tester, engine);
      await tapAdd(tester, 'Add condition');
      await tapKey(tester, 'pick-any-of');
      expect(find.byType(ConditionGroupPage), findsOneWidget);
      expect(find.text('Any of these'), findsWidgets);
      await tapText(tester, 'Add condition');
      await tapKey(tester, 'pick-between');
      await tapKey(tester, 'form-done');
      await tapText(tester, 'Add condition');
      await tapKey(tester, 'pick-days');
      await tapKey(tester, 'day-sat');
      await tapKey(tester, 'form-done');
      await tapKey(tester, 'condition-group-done');
      expect(find.byType(ConditionGroupPage), findsNothing);
      await _save(tester);
      expect(savedSpec(engine)['onlyIf'], [
        {
          'anyOf': [
            {
              'between': ['18:00', '23:30'],
            },
            {
              'days': ['sat'],
            },
          ],
        },
      ]);
    });

    testWidgets('a group switches between one is enough and all must hold', (
      tester,
    ) async {
      await _open(tester, engine, {
        ..._base,
        'onlyIf': [
          {
            'anyOf': [
              {
                'days': ['sun'],
              },
            ],
          },
        ],
      });
      await tapKey(tester, 'row-onlyIf[0]');
      await tapKey(tester, 'condition-group-all');
      await tapKey(tester, 'condition-group-done');
      await _save(tester);
      expect(savedSpec(engine)['onlyIf'], [
        {
          'allOf': [
            {
              'days': ['sun'],
            },
          ],
        },
      ]);
    });

    testWidgets('not wraps the check picked next', (tester) async {
      await _open(tester, engine);
      await tapAdd(tester, 'Add condition');
      await tapKey(tester, 'pick-not');
      await tapKey(tester, 'pick-between');
      await tapKey(tester, 'form-done');
      await _save(tester);
      expect(savedSpec(engine)['onlyIf'], [
        {
          'not': {
            'between': ['18:00', '23:30'],
          },
        },
      ]);
    });
  });

  testWidgets('a check on what the trigger brought compares its message', (
    tester,
  ) async {
    await _open(tester, engine);
    await tapAdd(tester, 'Add condition');
    await tapKey(tester, 'pick-msg');
    await _type(tester, 'msg-part', 'payload.temp');
    await tapKey(tester, 'msg-op->');
    await _type(tester, 'msg-value', 'warm');
    expect(_doneEnabled(tester), isFalse, reason: 'above needs a number');
    await _type(tester, 'msg-value', '28');
    await tapKey(tester, 'form-done');
    await _save(tester);
    expect(savedSpec(engine)['onlyIf'], [
      {'msg': 'payload.temp', 'op': '>', 'value': 28},
    ]);
  });

  group('the sun window', () {
    testWidgets('after sunset, starting 30 min early, moves with the seasons', (
      tester,
    ) async {
      await _open(tester, engine);
      await tapAdd(tester, 'Add condition');
      await tapKey(tester, 'pick-sun-window');
      expect(find.byKey(const ValueKey('sun-window-dark')), findsOneWidget);
      await tapKey(tester, 'sun-window-start-earlier');
      await tapKey(tester, 'form-done');
      await _save(tester);
      expect(savedSpec(engine)['onlyIf'], [
        {
          'sun': {'after': 'sunset', 'before': 'sunrise', 'afterOffset': -30},
        },
      ]);
    });

    testWidgets('between sunrise and sunset ends an hour late', (tester) async {
      await _open(tester, engine);
      await tapAdd(tester, 'Add condition');
      await tapKey(tester, 'pick-sun-window');
      await tapKey(tester, 'sun-window-light');
      await tapKey(tester, 'sun-window-end-later');
      await _type(tester, 'sun-window-end-minutes', '60');
      await tapKey(tester, 'form-done');
      await _save(tester);
      expect(savedSpec(engine)['onlyIf'], [
        {
          'sun': {'after': 'sunrise', 'before': 'sunset', 'beforeOffset': 60},
        },
      ]);
    });

    testWidgets('without a home location it asks for one first', (
      tester,
    ) async {
      engine.answers['home.location'] = {'ok': true, 'location': null};
      await _open(tester, engine);
      await tapAdd(tester, 'Add condition');
      await tapKey(tester, 'pick-sun-window');
      expect(find.byKey(const ValueKey('sun-window-no-home')), findsOneWidget);
      expect(_doneEnabled(tester), isFalse);
    });
  });

  group('messages', () {
    testWidgets('a message trigger takes a topic with wildcards and a value '
        'inside the message', (tester) async {
      await _open(tester, engine);
      await tapAdd(tester, 'Add trigger');
      await tapKey(tester, 'pick-mqtt');
      await tapKey(tester, 'mqtt-broker-garage');
      await _type(tester, 'mqtt-topic', 'home/#/temp');
      await tapKey(tester, 'mqtt-match-value');
      await _type(tester, 'mqtt-path', 'state.temp');
      expect(_doneEnabled(tester), isFalse, reason: '# only goes at the end');
      await _type(tester, 'mqtt-topic', 'home/+/temp');
      await _type(tester, 'mqtt-value', '30');
      await tapKey(tester, 'form-done');
      await _save(tester);
      expect((savedSpec(engine)['when'] as List).last, {
        'mqtt': 'home/+/temp',
        'broker': 'garage',
        'path': 'state.temp',
        'value': 30,
      });
    });

    testWidgets('the default broker is not named, and a text match is kept', (
      tester,
    ) async {
      await _open(tester, engine);
      await tapAdd(tester, 'Add trigger');
      await tapKey(tester, 'pick-mqtt');
      await _type(tester, 'mqtt-topic', 'door/front');
      await tapKey(tester, 'mqtt-match-text');
      await _type(tester, 'mqtt-payload', 'OPEN');
      await tapKey(tester, 'form-done');
      await _save(tester);
      expect((savedSpec(engine)['when'] as List).last, {
        'mqtt': 'door/front',
        'payload': 'OPEN',
      });
    });

    testWidgets('with no broker it says to add one', (tester) async {
      engine.answers['mqtt.broker.list'] = {'ok': true, 'brokers': []};
      await _open(tester, engine);
      await tapAdd(tester, 'Add trigger');
      await tapKey(tester, 'pick-mqtt');
      expect(find.byKey(const ValueKey('mqtt-no-broker')), findsOneWidget);
      expect(_doneEnabled(tester), isFalse);
    });

    testWidgets('a publish step sends a message, kept on the broker, exactly '
        'once', (tester) async {
      await _open(tester, engine);
      await tapAdd(tester, 'Add step');
      await tapKey(tester, 'pick-publish');
      await _type(tester, 'publish-topic', 'home/hall/set');
      await _type(tester, 'publish-payload', 'ON');
      await tapKey(tester, 'publish-retain');
      await tapKey(tester, 'publish-qos-2');
      await tapKey(tester, 'form-done');
      await _save(tester);
      expect((savedSpec(engine)['then'] as List).last, {
        'publish': {
          'topic': 'home/hall/set',
          'payload': 'ON',
          'retain': true,
          'qos': 2,
        },
      });
    });
  });

  group('webhooks', () {
    testWidgets('a webhook trigger names one of the hub\'s webhooks', (
      tester,
    ) async {
      await _open(tester, engine);
      await tapAdd(tester, 'Add trigger');
      await tapKey(tester, 'pick-webhook');
      expect(find.textContaining('Runs on the hub only'), findsOneWidget);
      await tapKey(tester, 'form-done');
      await _save(tester);
      expect((savedSpec(engine)['when'] as List).last, {'webhook': 'doorbell'});
    });

    testWidgets('with none it says to make one on the hub', (tester) async {
      engine.answers['webhook.list'] = {'ok': true, 'webhooks': []};
      await _open(tester, engine);
      await tapAdd(tester, 'Add trigger');
      await tapKey(tester, 'pick-webhook');
      expect(find.byKey(const ValueKey('webhook-none')), findsOneWidget);
      expect(_doneEnabled(tester), isFalse);
    });
  });

  group('Options', () {
    testWidgets('run mode and the wait between runs are set in plain words', (
      tester,
    ) async {
      await _open(tester, engine);
      await openSection(tester, 'Options');
      expect(find.text('Ignore new starts while running'), findsOneWidget);
      await tapKey(tester, 'rule-run-mode');
      await tapKey(tester, 'run-mode-queued');
      expect(find.text('Run one after another'), findsWidgets);
      await tapKey(tester, 'rule-cooldown');
      await tapKey(tester, 'cooldown-some');
      await tapKey(tester, 'form-done');
      expect(find.text('At least 5 min between two runs'), findsOneWidget);
      await _save(tester);
      final spec = savedSpec(engine);
      expect((spec['mode'], spec['cooldownSeconds']), ('queued', 300));
    });

    testWidgets('a rule with a keep step offers only the modes it can use', (
      tester,
    ) async {
      await _open(tester, engine, {
        'name': 'Fan',
        'when': const [],
        'then': [
          {
            'keep': {
              'target': 'desk_lamp.power',
              'value': true,
              'while': [
                {
                  'between': ['18:00', '23:00'],
                },
              ],
            },
          },
        ],
      });
      await openSection(tester, 'Options');
      await tapKey(tester, 'rule-run-mode');
      expect(find.byKey(const ValueKey('run-mode-single')), findsNothing);
      expect(find.byKey(const ValueKey('run-mode-restart')), findsNothing);
      expect(find.byKey(const ValueKey('run-mode-queued')), findsOneWidget);
    });

    testWidgets('no wait clears the cooldown', (tester) async {
      await _open(tester, engine, {..._base, 'cooldownSeconds': 60});
      await openSection(tester, 'Options');
      await tapKey(tester, 'rule-cooldown');
      await tapKey(tester, 'cooldown-none');
      await tapKey(tester, 'form-done');
      await _save(tester);
      expect(savedSpec(engine).containsKey('cooldownSeconds'), isFalse);
    });
  });

  testWidgets('a rule with every new part reopens and saves as it came', (
    tester,
  ) async {
    const spec = <String, Object?>{
      'name': 'All of it',
      'when': [
        {
          'mqtt': 'home/+/temp',
          'broker': 'garage',
          'path': 'temp',
          'value': 30,
        },
        {'webhook': 'doorbell'},
      ],
      'onlyIf': [
        {
          'sun': {'after': 'sunset', 'before': 'sunrise', 'beforeOffset': 15},
        },
        {
          'anyOf': [
            {
              'not': {
                'days': ['sun'],
              },
            },
            {'msg': 'payload.temp', 'op': '>', 'value': 20},
          ],
        },
      ],
      'then': [
        {
          'publish': {'topic': 'home/fan/set', 'payload': 'ON', 'qos': 0},
        },
      ],
      'mode': 'restart',
      'cooldownSeconds': 120,
    };
    await _open(tester, engine, spec);
    for (final row in [
      'row-when[0]',
      'row-when[1]',
      'row-onlyIf[0]',
      'row-onlyIf[1]',
      'row-then[0]',
    ]) {
      expect(find.byKey(ValueKey(row)), findsOneWidget, reason: row);
    }
    // Editing the message trigger keeps what it had.
    await tapKey(tester, 'row-when[0]');
    await tapKey(tester, 'form-done');
    await _save(tester);
    expect(savedSpec(engine), spec);
  });
}
