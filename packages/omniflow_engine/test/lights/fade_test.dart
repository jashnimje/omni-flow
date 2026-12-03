import 'package:omniflow_engine/src/dag/executor.dart' show RunCancelled;
import 'package:omniflow_engine/src/dag/fade_step.dart';
import 'package:omniflow_engine/src/dag/node_types.dart';
import 'package:omniflow_engine/src/dag/rules.dart';
import 'package:omniflow_engine/src/lights/light_fade.dart';
import 'package:omniflow_engine/src/lights/light_rig.dart';
import 'package:omniflow_engine/src/manifest/validation.dart';
import 'package:test/test.dart';

import 'fake_light_bus.dart';

Map<String, Object?> _fade(
  String light, {
  num? brightness,
  num? kelvin,
  String? color,
  num minutes = 1,
}) => {
  'deviceId': light,
  'brightness': ?brightness,
  'kelvin': ?kelvin,
  'color': ?color,
  'minutes': minutes,
};

void main() {
  late FakeLightBus bus;
  late LightFader fader;
  late RecordingSleep sleep;

  setUp(() {
    bus = FakeLightBus();
    fader = LightFader(bus);
    sleep = RecordingSleep();
  });

  group('the plan', () {
    test('a WiZ bulb steps once a second over a minute, one percent '
        'at a time where it can', () async {
      bus.add(
        'lamp',
        'philips_wiz_udp',
        state: {'state': true, 'dimming': 100},
      );
      final rig = (await bus.light('lamp'))!;
      final plan = planFade(
        rig,
        rig.device.state,
        FadeTarget.of(_fade('lamp', brightness: 20)),
      );
      // 80 of the bulb's 90 steps want 89 points, but a minute at one a
      // second has room for 60.
      expect(plan.points, hasLength(60));
      expect(plan.every, const Duration(seconds: 1));
      expect(plan.points.first.brightness, 99);
      expect(plan.points[29].brightness, 60);
      expect(plan.points.last.brightness, 20);
      expect(plan.points.last.at, const Duration(minutes: 1));
      expect(plan.thenOff, isFalse);
    });

    test('a long fade sends fewer, further apart', () async {
      bus.add(
        'lamp',
        'philips_wiz_udp',
        state: {'state': true, 'dimming': 100},
      );
      final rig = (await bus.light('lamp'))!;
      final plan = planFade(
        rig,
        rig.device.state,
        FadeTarget.of(_fade('lamp', brightness: 20, minutes: 1440)),
      );
      expect(plan.points, hasLength(89));
      expect(plan.every.inMinutes, 16);
      expect(plan.points.last.at, const Duration(hours: 24));
    });

    test('a Tuya bulb takes one command every two seconds, in its own '
        '10 to 1000 scale', () async {
      bus.add('strip', 'tuya_light', state: {'20': true, '22': 1000});
      final rig = (await bus.light('strip'))!;
      final plan = planFade(
        rig,
        rig.device.state,
        FadeTarget.of(_fade('strip', brightness: 20)),
      );
      expect(plan.every, const Duration(seconds: 2));
      expect(plan.points, hasLength(30));
      expect(plan.points.last.brightness, 200);
    });

    test('a Hue light fades its white in mireds and its brightness of '
        '254 together, two commands a step', () async {
      bus.add(
        'hue',
        'philips_hue_light',
        state: {'on': true, 'bri': 254, 'ct': 153},
      );
      final rig = (await bus.light('hue'))!;
      final plan = planFade(
        rig,
        rig.device.state,
        FadeTarget.of(_fade('hue', brightness: 20, kelvin: 2700, minutes: 2)),
      );
      expect(plan.every, const Duration(seconds: 2));
      expect(plan.points, hasLength(60));
      expect(plan.points.last.brightness, 51);
      expect(plan.points.last.temp, 370);
    });

    test('a light that is off starts at its lowest at once', () async {
      bus.add(
        'lamp',
        'philips_wiz_udp',
        state: {'state': false, 'dimming': 80},
      );
      final rig = (await bus.light('lamp'))!;
      final plan = planFade(
        rig,
        rig.device.state,
        FadeTarget.of(_fade('lamp', brightness: 60)),
      );
      expect(plan.points.first.at, Duration.zero);
      expect(plan.points.first.brightness, 10);
      expect(plan.points.last.brightness, 60);
    });

    test(
      'a fade to 0 ends at the lowest and then turns the light off',
      () async {
        bus.add(
          'lamp',
          'philips_wiz_udp',
          state: {'state': true, 'dimming': 50},
        );
        final rig = (await bus.light('lamp'))!;
        final plan = planFade(
          rig,
          rig.device.state,
          FadeTarget.of(_fade('lamp', brightness: 0)),
        );
        expect(plan.points.last.brightness, 10);
        expect(plan.thenOff, isTrue);
      },
    );

    test('a colour fade on WiZ mixes the channels and carries the '
        'brightness in the same command', () async {
      bus.add(
        'lamp',
        'philips_wiz_udp',
        state: {'state': true, 'dimming': 100, 'r': 255, 'g': 0, 'b': 0},
      );
      final rig = (await bus.light('lamp'))!;
      final plan = planFade(
        rig,
        rig.device.state,
        FadeTarget.of(_fade('lamp', color: '#0000ff', brightness: 50)),
      );
      expect(plan.every, const Duration(seconds: 1));
      expect(plan.points[29].rgb, (r: 128, g: 0, b: 128));
      expect(plan.points.last.rgb, (r: 0, g: 0, b: 255));
    });

    test('a Tuya colour is read from its hex, a Hue colour starts at the '
        'target', () async {
      bus.add(
        'strip',
        'tuya_light',
        state: {'20': true, '22': 1000, '24': '000003e803e8'},
      );
      final tuya = (await bus.light('strip'))!;
      expect(tuya.rgbOf(tuya.device.state), (r: 255, g: 0, b: 0));
      bus.add(
        'hue',
        'philips_hue_light',
        state: {
          'on': true,
          'xy': [0.3, 0.3],
        },
      );
      final hue = (await bus.light('hue'))!;
      expect(hue.rgbOf(hue.device.state), isNull);
      final plan = planFade(
        hue,
        hue.device.state,
        FadeTarget.of(_fade('hue', color: '#00ff00')),
      );
      expect(plan.points, hasLength(1));
      expect(plan.points.single.rgb, (r: 0, g: 255, b: 0));
    });
  });

  group('every driver with levels', () {
    final cases = <(String, Map<String, Object?>, String, Object)>[
      ('philips_wiz_udp', {'state': true, 'dimming': 100}, 'brightness', 20),
      ('philips_hue_light', {'on': true, 'bri': 254}, 'brightness', 51),
      ('tuya_light', {'20': true, '22': 1000}, 'brightness', 200),
      ('tasmota_mqtt', {'POWER': true, 'Dimmer': 100}, 'dimmer', 20),
      (
        'zigbee2mqtt_device',
        {'state': true, 'brightness': 254},
        'brightness',
        51,
      ),
      (
        'home_assistant_entity',
        {'state': true, 'brightness': 255},
        'brightness',
        51,
      ),
    ];
    for (final (driver, state, capability, last) in cases) {
      test('$driver fades its $capability to 20%', () async {
        bus.add('light', driver, state: state);
        final result = await fader.fade(
          _fade('light', brightness: 20),
          flowId: 'bedtime',
          sleep: sleep.call,
        );
        expect(result['ended'], 'reached');
        final sent = bus.to('light');
        expect(sent, isNotEmpty);
        expect(sent.every((s) => s.capability == capability), isTrue);
        expect(sent.every((s) => s.by == 'bedtime'), isTrue);
        expect(sent.last.params['value'], last);
        // Never faster than the driver takes: one a second, Tuya one
        // every two.
        final least = driver == 'tuya_light' ? 2000 : 1000;
        expect(sleep.waits.every((w) => w.inMilliseconds >= least), isTrue);
        expect(sleep.total, const Duration(minutes: 1));
      });
    }

    test('the white of WiZ, Hue and Tuya in their own units', () async {
      bus
        ..add('wiz', 'philips_wiz_udp', state: {'state': true, 'temp': 6500})
        ..add('hue', 'philips_hue_light', state: {'on': true, 'ct': 153})
        ..add('tuya', 'tuya_light', state: {'20': true, '23': 1000});
      for (final id in ['wiz', 'hue', 'tuya']) {
        await fader.fade(_fade(id, kelvin: 2700), sleep: sleep.call);
      }
      expect(bus.to('wiz').last.params['value'], 2700);
      expect(bus.to('hue').last.params['value'], 370);
      expect(bus.to('tuya').last.params['value'], 0);
    });
  });

  group('the run', () {
    test('sends each point once, the last at the target, and only what '
        'changed', () async {
      bus.add('lamp', 'philips_wiz_udp', state: {'state': true, 'dimming': 30});
      final result = await fader.fade(
        _fade('lamp', brightness: 20),
        sleep: sleep.call,
      );
      // 10 of 90 is 12 points; rounding never sends the same value twice.
      final values = [for (final s in bus.to('lamp')) s.params['value']];
      expect(values.toSet(), hasLength(values.length));
      expect(values.last, 20);
      expect(result['steps'], 12);
      expect(result['everyMs'], 5000);
      expect(sleep.waits.toSet(), {const Duration(seconds: 5)});
    });

    test('a fade to 0 turns the light off at the end', () async {
      bus.add('lamp', 'philips_wiz_udp', state: {'state': true, 'dimming': 40});
      await fader.fade(_fade('lamp', brightness: 0), sleep: sleep.call);
      final last = bus.to('lamp').last;
      expect(last.capability, 'power');
      expect(last.params, {'value': false});
    });

    test('someone else commanding the light stops the fade, which does '
        'not fight back', () async {
      bus.add(
        'lamp',
        'philips_wiz_udp',
        state: {'state': true, 'dimming': 100},
      );
      sleep.onWait = (i) {
        if (i == 10) {
          bus.change('lamp', {'state': true, 'dimming': 70}, by: 'user');
        }
      };
      final result = await fader.fade(
        _fade('lamp', brightness: 20),
        flowId: 'bedtime',
        sleep: sleep.call,
      );
      expect(result['ended'], 'taken');
      expect(result['by'], 'user');
      expect(bus.to('lamp'), hasLength(10));
      expect(bus.devices['lamp']!.state['dimming'], 70);
      expect(fader.fading, isEmpty);
    });

    test('a level the light reports by itself away from the fade stops '
        'it, while its echo of the fade does not', () async {
      bus.add(
        'lamp',
        'philips_wiz_udp',
        state: {'state': true, 'dimming': 100},
      );
      sleep.onWait = (i) {
        final now = bus.devices['lamp']!.state['dimming'];
        if (i == 3) bus.change('lamp', {'state': true, 'dimming': now});
        if (i == 6) bus.change('lamp', {'state': true, 'dimming': 30});
      };
      final result = await fader.fade(
        _fade('lamp', brightness: 20),
        sleep: sleep.call,
      );
      expect(result['ended'], 'taken');
      expect(bus.to('lamp'), hasLength(6));
    });

    test('the wall switch turning it off stops the fade', () async {
      bus.add(
        'lamp',
        'philips_wiz_udp',
        state: {'state': true, 'dimming': 100},
      );
      sleep.onWait = (i) {
        if (i == 2) bus.change('lamp', {'state': false, 'dimming': 98});
      };
      final result = await fader.fade(
        _fade('lamp', brightness: 20),
        sleep: sleep.call,
      );
      expect(result['ended'], 'taken');
    });

    test('a newer fade on the same light ends the older one', () async {
      bus.add(
        'lamp',
        'philips_wiz_udp',
        state: {'state': true, 'dimming': 100},
      );
      Future<Map<String, Object?>>? newer;
      sleep.onWait = (i) {
        if (i == 5) {
          newer ??= fader.fade(
            _fade('lamp', brightness: 80),
            sleep: (_) async {},
          );
        }
      };
      final older = await fader.fade(
        _fade('lamp', brightness: 20),
        flowId: 'a',
        sleep: sleep.call,
      );
      expect(older['ended'], 'replaced');
      expect((await newer!)['ended'], 'reached');
      expect(bus.devices['lamp']!.state['dimming'], 80);
    });

    test('a cancelled run ends the fade at once', () async {
      bus.add(
        'lamp',
        'philips_wiz_udp',
        state: {'state': true, 'dimming': 100},
      );
      var waits = 0;
      await expectLater(
        fader.fade(
          _fade('lamp', brightness: 20),
          sleep: (_) async {
            if (++waits == 4) throw RunCancelled();
          },
        ),
        throwsA(isA<RunCancelled>()),
      );
      expect(bus.to('lamp'), hasLength(3));
      expect(fader.fading, isEmpty);
    });

    test('a few dropped commands are retried on the next point, more '
        'fail the step', () async {
      bus.add(
        'lamp',
        'philips_wiz_udp',
        state: {'state': true, 'dimming': 100},
      );
      bus.failing['lamp'] = 2;
      final ok = await fader.fade(
        _fade('lamp', brightness: 20),
        sleep: sleep.call,
      );
      expect(ok['ended'], 'reached');
      bus.failing['lamp'] = 100;
      await expectLater(
        fader.fade(_fade('lamp', brightness: 90), sleep: sleep.call),
        throwsA(isA<StateError>()),
      );
    });

    test(
      'a light without the part it is asked to fade fails the step',
      () async {
        bus.add('plug', 'tasmota_mqtt', state: {'POWER': true, 'Dimmer': 50});
        await expectLater(
          fader.fade(_fade('plug', kelvin: 2700), sleep: sleep.call),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              'plug has no white temperature to fade',
            ),
          ),
        );
        bus.add('off', 'philips_wiz_udp', state: {'state': false});
        final off = await fader.fade(
          _fade('off', kelvin: 2700),
          sleep: sleep.call,
        );
        expect(off['ended'], 'off');
        expect(bus.to('off'), isEmpty);
      },
    );
  });

  group('the rule step', () {
    Map<String, Object?> rule(Map<String, Object?> fade) => {
      'name': 'Bedtime',
      'when': [
        {'time': '22:00'},
      ],
      'then': [
        {'fade': fade},
      ],
    };

    List<String> problems(Map<String, Object?> fade) {
      try {
        normalizeRule(rule(fade));
        return const [];
      } on ValidationException catch (e) {
        return [for (final i in e.issues) '${i.path}: ${i.message}'];
      }
    }

    test('normalizes one light to lights and lower case colour', () {
      final r = normalizeRule(
        rule({'light': 'lamp', 'color': '#FF8800', 'minutes': 30}),
      );
      expect((r['then'] as List).single, {
        'fade': {
          'lights': ['lamp'],
          'color': '#ff8800',
          'minutes': 30,
        },
      });
    });

    test('says each problem at its rule path', () {
      expect(
        problems({'lights': <String>[], 'brightness': 20, 'minutes': 30}),
        ['then[0].fade.lights: needs at least one light'],
      );
      expect(problems({'light': 'lamp', 'brightness': 20, 'minutes': 0}), [
        'then[0].fade.minutes: must be whole minutes, 1 to 1440 (24 hours)',
      ]);
      expect(problems({'light': 'lamp', 'brightness': 20, 'minutes': 1441}), [
        'then[0].fade.minutes: must be whole minutes, 1 to 1440 (24 hours)',
      ]);
      expect(problems({'light': 'lamp', 'minutes': 30}), [
        'then[0].fade: needs a brightness, a white temperature or a colour',
      ]);
      expect(
        problems({
          'light': 'lamp',
          'kelvin': 2700,
          'color': '#ff0000',
          'minutes': 30,
        }),
        ['then[0].fade.color: fades to a colour or a white, not both'],
      );
      expect(problems({'light': 'lamp', 'brightness': 120, 'minutes': 5}), [
        'then[0].fade.brightness: must be a whole percent, 0 to 100',
      ]);
      expect(problems({'light': 'lamp', 'color': 'red', 'minutes': 5}), [
        'then[0].fade.color: must be a colour like #ff8800',
      ]);
      expect(
        problems({'light': 'lamp', 'brightness': 5, 'minutes': 5, 'speed': 2}),
        ['then[0].fade.speed: is not part of a fade step'],
      );
    });

    test('compiles one light to a fade node, several to one each side by '
        'side', () {
      final one = compileRule(
        normalizeRule(rule({'light': 'lamp', 'brightness': 20, 'minutes': 30})),
      ).flow;
      final node = (one['nodes'] as List).cast<Map>().last;
      expect(node['type'], 'light_fade');
      expect(node['label'], 'fade lamp to 20% over 30 min');
      expect(node['config'], {
        'deviceId': 'lamp',
        'brightness': 20,
        'minutes': 30,
      });

      final two = compileRule(
        normalizeRule(
          rule({
            'lights': ['desk', 'hall'],
            'brightness': 0,
            'minutes': 45,
          }),
        ),
      ).flow;
      final nodes = (two['nodes'] as List).cast<Map>();
      expect(
        [for (final n in nodes) n['type']],
        ['time_of_day', 'parallel', 'light_fade', 'light_fade'],
      );
      expect(nodes[1]['label'], 'fade desk and hall out over 45 min');
      expect(
        [for (final n in nodes.skip(2)) n['config']['deviceId']],
        ['desk', 'hall'],
      );
      final edges = (two['edges'] as List).cast<Map>();
      expect(edges.where((e) => e['from']['port'] == 'branch'), hasLength(2));
    });

    test('the node needs a light that has the part it fades', () {
      final issues = IssueCollector();
      builtInNodeTypes['light_fade']!.check(
        {'deviceId': 'plug', 'kelvin': 2700, 'minutes': 5},
        'nodes[1].config',
        issues,
        FlowReferences(devices: const {'plug'}, capabilityOf: (_, _) => null),
      );
      expect(
        issues.issues.single.message,
        'plug has no white temperature to fade',
      );
      final missing = IssueCollector();
      builtInNodeTypes['light_fade']!.check(
        {'deviceId': 'gone', 'brightness': 5, 'minutes': 5},
        'nodes[1].config',
        missing,
        const FlowReferences(),
      );
      expect(missing.issues.single.message, 'no device gone');
    });

    test('its words', () {
      String words(Map<String, Object?> f) => fadeStepWords(
        {'fade': f},
        nameOf: (id) => {'lamp': 'Lamp', 'desk': 'Desk', 'hall': 'Hall'}[id]!,
      )!;
      expect(
        words({
          'lights': ['lamp'],
          'brightness': 20,
          'minutes': 30,
        }),
        'fade Lamp to 20% over 30 min',
      );
      expect(
        words({
          'lights': ['desk', 'hall'],
          'kelvin': 2700,
          'brightness': 40,
          'minutes': 60,
        }),
        'fade Desk and Hall to warm white 2700 K at 40% over 1 h',
      );
      expect(
        words({
          'lights': ['lamp'],
          'color': '#ff0000',
          'minutes': 90,
        }),
        'fade Lamp to red over 1 h 30 min',
      );
      expect(
        words({
          'lights': ['lamp'],
          'brightness': 0,
          'minutes': 45,
        }),
        'fade Lamp out over 45 min',
      );
      expect(fadeStepWords({'wait': 5}, nameOf: (id) => id), isNull);
    });
  });

  test('colour helpers round trip', () {
    expect(rgbFromHex('#FF8800'), (r: 255, g: 136, b: 0));
    expect(rgbToHex((r: 255, g: 136, b: 0)), '#ff8800');
    expect(rgbFromHex('nope'), isNull);
    expect(rgbFromHsv(240, 1, 1), (r: 0, g: 0, b: 255));
  });
}
