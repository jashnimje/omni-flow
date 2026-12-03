import 'dart:io';

import 'package:omniflow_engine/src/api/api_error.dart';
import 'package:omniflow_engine/src/api/smart_lights.dart' show JsonFileStore;
import 'package:omniflow_engine/src/lights/light_effects.dart';
import 'package:omniflow_engine/src/lights/light_streamer.dart';
import 'package:test/test.dart';

import 'fake_light_bus.dart';

void main() {
  late Directory home;
  late FakeLightBus bus;
  late LightEffectsCommands effects;
  final ended = <Map<String, Object?>>[];

  LightEffectsCommands open() => LightEffectsCommands(
    bus,
    JsonFileStore(home, 'light_effects.json'),
    gapOf: (_) => const Duration(milliseconds: 5),
    emit: ended.add,
  );

  setUp(() async {
    home = await Directory.systemTemp.createTemp('omni_effects');
    bus = FakeLightBus()
      ..add('wiz', 'philips_wiz_udp', state: {'state': true, 'dimming': 50})
      ..add('hue', 'philips_hue_light', state: {'on': true, 'bri': 100})
      ..add('plug', 'tasmota_mqtt', state: {'POWER': true, 'Dimmer': 50});
    ended.clear();
    effects = open();
  });

  tearDown(() async {
    await effects.close();
    await home.delete(recursive: true);
  });

  final party = {
    'name': 'Party',
    'steps': [
      {'color': '#ff0000', 'brightness': 100, 'holdMs': 150, 'fadeMs': 0},
      {'color': '#0000ff', 'brightness': 50, 'holdMs': 150, 'fadeMs': 100},
      {'kelvin': 2700, 'brightness': 80, 'holdMs': 150},
    ],
    'loop': false,
    'lights': ['wiz', 'hue'],
  };

  Future<ApiError> refused(Future<Object?> call) async {
    try {
      await call;
    } on ApiError catch (e) {
      return e;
    }
    fail('was not refused');
  }

  test('saves, lists and removes, kept with the home', () async {
    final saved = await effects.save(party);
    expect((saved['effect'] as Map)['id'], 'party');
    await effects.close();
    effects = open();
    final listed = await effects.list(const {});
    final one = (listed['effects'] as List).cast<Map>().single;
    expect(one['name'], 'Party');
    expect(one['steps'], hasLength(3));
    expect(one['playing'], isEmpty);
    expect((await refused(effects.save(party))).type, 'exists');
    await effects.save({...party, 'id': 'party', 'loop': true});
    expect(await effects.remove({'id': 'party'}), {'removed': 'party'});
    expect((await refused(effects.remove({'id': 'party'}))).type, 'not_found');
  });

  test('says what is wrong with a scene', () async {
    final e = await refused(
      effects.save({
        'name': '',
        'steps': [
          {'color': 'red', 'holdMs': -1},
          {'color': '#ff0000', 'kelvin': 3000},
          {'brightness': 0},
        ],
        'loop': 'yes',
        'lights': [],
      }),
    );
    expect(e.type, 'invalid');
    for (final words in [
      'name is needed',
      'step 1: color must be like #ff8800',
      'step 1: holdMs must be 0 to 3600000',
      'step 2 needs a color or a kelvin, one of them',
      'step 3: brightness must be 1 to 100',
      'loop must be true or false',
      'lights must be a list of light ids',
    ]) {
      expect(e.message, contains(words));
    }
    final spin = await refused(
      effects.save({
        ...party,
        'loop': true,
        'steps': [
          {'color': '#ff0000', 'holdMs': 0, 'fadeMs': 0},
        ],
      }),
    );
    expect(spin.message, contains('at least 500 ms'));
    final notColour = await refused(
      effects.save({
        ...party,
        'lights': ['plug'],
      }),
    );
    expect(notColour.message, 'plug is not a colour light');
  });

  test('plays each step on every light, a white as the light\'s own '
      'white, and ends', () async {
    await effects.save(party);
    await effects.start({'id': 'party'});
    expect((await effects.list(const {}))['effects'], [
      containsPair('playing', ['wiz', 'hue']),
    ]);
    await Future<void>.delayed(const Duration(milliseconds: 800));
    expect(ended.single, {
      'event': 'lights.effect.ended',
      'id': 'party',
      'why': 'done',
    });
    final wiz = bus.to('wiz');
    expect(wiz.first.capability, 'rgb');
    expect(wiz.first.params, {'r': 255, 'g': 0, 'b': 0, 'brightness': 100});
    expect(wiz.every((s) => s.by == 'effect'), isTrue);
    // The change to blue passes through purple on the way.
    expect(
      wiz.any(
        (s) =>
            s.params['r'] is int &&
            (s.params['r'] as int) > 0 &&
            (s.params['b'] as int? ?? 0) > 0,
      ),
      isTrue,
    );
    expect(wiz.last.capability, 'color_temp');
    expect(wiz.last.params, {'value': 2700, 'brightness': 80});
    // A Hue white takes its brightness as a second command.
    final hue = bus.to('hue');
    expect(hue.last.capability, 'brightness');
    expect(hue.last.params['value'], 203);
    final white = hue.lastWhere((s) => s.capability == 'color_temp');
    expect(white.params['value'], 370);
  });

  test('a light someone else commands leaves the scene, and the last '
      'light leaving stops it', () async {
    await effects.save({...party, 'loop': true});
    await effects.start({'id': 'party'});
    await Future<void>.delayed(const Duration(milliseconds: 60));
    bus.change('wiz', {'state': true, 'dimming': 30}, by: 'user');
    final before = bus.to('wiz').length;
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(bus.to('wiz'), hasLength(before));
    expect((await effects.list(const {}))['effects'], [
      containsPair('playing', ['hue']),
    ]);
    bus.change('hue', {'on': false, 'bri': 100});
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(ended.single['why'], 'no_lights');
  });

  test(
    'stops by id, by light, or all, and a newer scene takes a light',
    () async {
      await effects.save({...party, 'loop': true});
      await effects.save({
        ...party,
        'name': 'Calm',
        'loop': true,
        'lights': ['wiz'],
      });
      await effects.start({'id': 'party'});
      await effects.start({'id': 'calm'});
      final listed = (await effects.list(const {}))['effects'] as List;
      expect(listed, [
        containsPair('playing', ['hue']),
        containsPair('playing', ['wiz']),
      ]);
      expect(
        await effects.stop({
          'lights': ['hue'],
        }),
        {
          'stopped': ['party'],
        },
      );
      expect(await effects.stop({'id': 'calm'}), {
        'stopped': ['calm'],
      });
      await effects.start({
        'id': 'party',
        'lights': ['hue'],
      });
      expect(await effects.stop(const {}), {
        'stopped': ['party'],
      });
      expect((await refused(effects.start({'id': 'gone'}))).type, 'not_found');
    },
  );

  group('the streamer', () {
    test(
      'sends no faster than the light takes, only the newest look',
      () async {
        final rig = (await bus.light('wiz'))!;
        final sent = <Map<String, Object?>>[];
        final s = LightStreamer(
          rig,
          (_, params) async => sent.add(params),
          gap: const Duration(milliseconds: 50),
        );
        for (var i = 0; i < 10; i++) {
          s.push(LightLook(rgb: (r: i * 25, g: 0, b: 0), brightness: 50));
        }
        await Future<void>.delayed(const Duration(milliseconds: 80));
        s.close();
        expect(sent, hasLength(2));
        expect(sent.first['r'], 0);
        expect(sent.last['r'], 225);
      },
    );

    test('a look the eye cannot tell apart is not sent', () async {
      final rig = (await bus.light('wiz'))!;
      final sent = <Map<String, Object?>>[];
      final s = LightStreamer(
        rig,
        (_, params) async => sent.add(params),
        gap: Duration.zero,
      );
      s.push(const LightLook(rgb: (r: 100, g: 0, b: 0), brightness: 50));
      await s.idle();
      s.push(const LightLook(rgb: (r: 103, g: 0, b: 0), brightness: 51));
      await s.idle();
      s.close();
      expect(sent, hasLength(1));
    });

    test('a white on a colour light without a white of its own is sent '
        'as its colour', () {
      expect(rgbOfKelvin(2700), (r: 255, g: 167, b: 87));
      expect(rgbOfKelvin(6500).b, greaterThan(240));
    });
  });
}
