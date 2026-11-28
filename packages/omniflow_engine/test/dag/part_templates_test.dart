import 'dart:async';

import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:omniflow_engine/src/dag/templates.dart';
import 'package:test/test.dart';

/// A host that records what the flows switch.
class _Host implements FlowHost {
  final sent = <String>[];
  final _events = StreamController<Map<String, Object?>>.broadcast();

  @override
  Future<Map<String, Object?>?> invokeDevice(
    String deviceId,
    String capabilityId,
    Map<String, Object?> params, {
    String? flowId,
  }) async {
    sent.add('$deviceId.$capabilityId=${params['value']}');
    return null;
  }

  @override
  Future<Map<String, Object?>?> toggleDevice(
    String deviceId,
    String capabilityId, {
    String? flowId,
  }) async {
    sent.add('$deviceId.$capabilityId toggled');
    return null;
  }

  @override
  Future<void> saveGlobal(String name, Object? value) async {}

  @override
  Future<void> saveTrace(Map<String, Object?> trace) async {}

  @override
  Future<bool> ranAt(String flowId, String scheduled) async => false;

  @override
  Future<void> markScheduled(String flowId, String scheduled) async {}

  @override
  Future<String?> webSecret(String name) async => null;

  @override
  Future<Map<String, Object?>?> deviceState(String deviceId) async => null;

  @override
  Future<List<String>> roomDevices(String room) async => const [];

  @override
  void emit(Map<String, Object?> event) {}

  @override
  Stream<Map<String, Object?>> get events => _events.stream;

  void state(String id, Map<String, Object?> state) => _events.add({
    'event': 'device.stateChanged',
    'device': {'id': id, 'state': state},
  });
}

RuleTemplate _template(String id) => templateById(id)!;

Map<String, Object?> _filled(String id, Map<String, Object?> values) =>
    normalizeRule({'id': id, ...fillTemplate(_template(id), values)});

/// The filled rule as a flow, with every held trigger waiting [holdMs]
/// instead of its minutes, so the test runs in real time.
FlowSpec _flow(Map<String, Object?> rule, {int holdMs = 150}) {
  final flow = compileRule(rule).flow;
  for (final n in (flow['nodes'] as List).cast<Map<String, Object?>>()) {
    final config = n['config'] as Map<String, Object?>;
    if (config.containsKey('forMs')) config['forMs'] = holdMs;
    if (n['type'] == 'delay') config['ms'] = holdMs;
  }
  return FlowSpec.parse(flow);
}

Future<void> _settle(int ms) =>
    Future<void>.delayed(Duration(milliseconds: ms));

List<String> _kinds(List<Object?> steps) => [
  for (final s in steps.cast<Map>()) s.keys.first as String,
];

void main() {
  const motion = {'motion': 'hall.motion', 'light': 'lamp.power'};

  group('the part templates', () {
    test('are offered by id and not in the gallery', () {
      expect(ruleTemplates.map((t) => t.id), isNot(contains('button_toggle')));
      expect(partTemplates.map((t) => t.id), [
        'motion_light_while',
        'motion_light_for',
        'button_toggle',
        'contact_opened',
      ]);
      for (final t in partTemplates) {
        expect(templateById(t.id), same(t));
        expect(templateCategories, contains(t.category));
        expect(RuleKeys.icons, contains(t.icon));
        expect(RuleKeys.colors, contains(t.color));
      }
      expect(
        _template('motion_light_while').toJson()['placeholders'],
        contains(containsPair('optional', true)),
      );
    });

    test('a motion light with no window or settings drops those parts', () {
      final rule = _filled('motion_light_while', motion);
      final when = (rule['when'] as List).cast<Map>();
      expect(when[0], {
        'on': 'hall.motion',
        'change': {'to': true},
      });
      expect(when[1], {
        'on': 'hall.motion',
        'change': {'to': false},
        'for': 120000,
      });
      final step = (rule['then'] as List).single as Map;
      expect(step['if'], [
        {'state': 'hall.motion', 'op': '==', 'value': true},
      ]);
      expect(_kinds(step['then'] as List), ['do', 'set']);
      expect(rule['mode'], 'queued');
    });

    test(
      'a motion light with a window, brightness and warmth sets them all',
      () {
        final rule = _filled('motion_light_while', {
          ...motion,
          'delay': 300000,
          'from': '23:00',
          'to': '06:00',
          'level': 'lamp.brightness',
          'brightness': 40,
          'warmth_control': 'lamp.color_temp',
          'warmth': 2700,
        });
        expect((rule['when'] as List)[1], containsPair('for', 300000));
        final step = (rule['then'] as List).single as Map;
        expect(step['if'], [
          {'state': 'hall.motion', 'op': '==', 'value': true},
          {
            'between': ['23:00', '06:00'],
          },
        ]);
        expect(
          [
            for (final s in (step['then'] as List).cast<Map>())
              if (s['do'] != null)
                '${s['do']}=${(s['params'] as Map)['value']}',
          ],
          ['lamp.power=true', 'lamp.brightness=40', 'lamp.color_temp=2700'],
        );
      },
    );

    test('each motion light remembers its own flag', () {
      String flag(Map<String, Object?> values) {
        final rule = _filled('motion_light_while', values);
        final then = ((rule['then'] as List).single as Map)['then'] as List;
        return ((then.last as Map)['set'] as Map)['var'] as String;
      }

      final hall = flag(motion);
      expect(hall, matches(RegExp(r'^\$motion_light_while_[0-9a-f]{8}$')));
      expect(flag(motion), hall, reason: 'the same picks give the same name');
      expect(flag({...motion, 'light': 'desk.power'}), isNot(hall));
    });

    test('on for a while keeps the window as an only if', () {
      final rule = _filled('motion_light_for', {
        ...motion,
        'from': '23:00',
        'to': '06:00',
      });
      expect(rule['onlyIf'], [
        {
          'between': ['23:00', '06:00'],
        },
      ]);
      expect(_kinds(rule['then'] as List), ['do', 'wait', 'do']);
      expect(rule['mode'], 'single');
      expect(
        _filled('motion_light_for', motion).containsKey('onlyIf'),
        isFalse,
      );
    });

    test('a button toggles and a contact notifies when it opens', () {
      final button = _filled('button_toggle', {
        'button': 'desk.button.pressed',
        'light': 'lamp.power',
      });
      expect(button['when'], [
        {'on': 'desk.button.pressed', 'event': true},
      ]);
      expect(button['then'], [
        {'toggle': 'lamp.power'},
      ]);
      final door = _filled('contact_opened', {
        'contact': 'desk.front_door',
        'title': 'Front door opened',
      });
      expect(door['when'], [
        {
          'on': 'desk.front_door',
          'change': {'to': false},
        },
      ]);
      expect((door['then'] as List).single, {
        'notify': {'title': 'Front door opened'},
      });
    });

    test('a placeholder that is not optional is still needed', () {
      expect(
        () => fillTemplate(_template('motion_light_while'), {
          'motion': 'hall.motion',
        }),
        throwsA(isA<TemplateFillException>()),
      );
    });
  });

  group('the motion light runs', () {
    late _Host host;
    late FlowEngine engine;

    setUp(() {
      host = _Host();
      engine = FlowEngine(host);
      engine.deviceStates['hall'] = {'motion': false};
      engine.deviceStates['lamp'] = {'state': false};
    });

    tearDown(() => engine.close());

    test('stays on while there is movement and each motion starts the wait '
        'again', () async {
      engine.load([_flow(_filled('motion_light_while', motion))]);
      host.state('hall', {'motion': true});
      await _settle(40);
      expect(host.sent, ['lamp.power=true']);
      // Movement held longer than the wait keeps the light on.
      await _settle(250);
      expect(host.sent, ['lamp.power=true']);
      host.state('hall', {'motion': false});
      await _settle(90);
      // New motion before the wait ran out starts it again.
      host.state('hall', {'motion': true});
      await _settle(30);
      host.state('hall', {'motion': false});
      await _settle(100);
      expect(host.sent, ['lamp.power=true', 'lamp.power=true']);
      await _settle(150);
      expect(host.sent, [
        'lamp.power=true',
        'lamp.power=true',
        'lamp.power=false',
      ]);
    });

    test('outside its window it neither turns the light on nor off', () async {
      final now = DateTime.now();
      String at(Duration d) {
        final t = now.add(d);
        return '${t.hour.toString().padLeft(2, '0')}:'
            '${t.minute.toString().padLeft(2, '0')}';
      }

      engine.load([
        _flow(
          _filled('motion_light_while', {
            ...motion,
            'from': at(const Duration(hours: 2)),
            'to': at(const Duration(hours: 3)),
          }),
        ),
      ]);
      host.state('hall', {'motion': true});
      await _settle(40);
      host.state('hall', {'motion': false});
      await _settle(250);
      expect(host.sent, isEmpty);
    });

    test(
      'on for a while goes off after the time, whatever the motion does',
      () async {
        engine.load([_flow(_filled('motion_light_for', motion))]);
        host.state('hall', {'motion': true});
        await _settle(40);
        host.state('hall', {'motion': false});
        await _settle(20);
        host.state('hall', {'motion': true});
        await _settle(200);
        expect(host.sent, ['lamp.power=true', 'lamp.power=false']);
      },
    );
  });
}
