import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:omniflow_engine/src/api/api_error.dart';
import 'package:omniflow_engine/src/lights/music_sync.dart';
import 'package:omniflow_engine/src/lights/sound_analysis.dart';
import 'package:test/test.dart';

import 'fake_light_bus.dart';

/// [ms] of a sine at [hz] and [amplitude] (0 to 1), as 16-bit samples.
Int16List _tone(double hz, int ms, {double amplitude = 0.5, int rate = 16000}) {
  final n = rate * ms ~/ 1000;
  return Int16List.fromList([
    for (var i = 0; i < n; i++)
      (math.sin(2 * math.pi * hz * i / rate) * amplitude * 32767).round(),
  ]);
}

String _base64(Int16List samples) => base64Encode(
  samples.buffer.asUint8List(samples.offsetInBytes, samples.lengthInBytes),
);

void main() {
  group('listening', () {
    test('the FFT finds a tone in its bin', () {
      const n = 1024;
      final re = Float64List(n);
      final im = Float64List(n);
      for (var i = 0; i < n; i++) {
        re[i] = math.sin(2 * math.pi * 64 * i / n);
      }
      fft(re, im);
      var best = 0;
      for (var k = 1; k < n ~/ 2; k++) {
        if (re[k] * re[k] + im[k] * im[k] >
            re[best] * re[best] + im[best] * im[best]) {
          best = k;
        }
      }
      expect(best, 64);
    });

    test('samples come as little-endian pairs of bytes', () {
      expect(samplesFromBase64(base64Encode([0x01, 0x00, 0xff, 0xff])), [
        1,
        -1,
      ]);
      expect(
        () => samplesFromBase64(base64Encode([1, 2, 3])),
        throwsFormatException,
      );
    });

    test('bass is bass and treble is treble, and the pitch says so', () {
      final low = SoundAnalyzer().add(_tone(100, 100), 16000, Duration.zero);
      final high = SoundAnalyzer().add(_tone(4000, 100), 16000, Duration.zero);
      expect(low.bass, greaterThan(0.9));
      expect(high.treble, greaterThan(0.9));
      expect(low.pitch, lessThan(0.2));
      expect(high.pitch, greaterThan(0.7));
    });

    test('silence is level 0, and the level follows the recent loudest', () {
      final a = SoundAnalyzer();
      final quiet = a.add(Int16List(1600), 16000, Duration.zero);
      expect(quiet.level, 0);
      final loud = a.add(
        _tone(440, 100),
        16000,
        const Duration(milliseconds: 100),
      );
      expect(loud.level, closeTo(1, 0.01));
      final softer = a.add(
        _tone(440, 100, amplitude: 0.1),
        16000,
        const Duration(milliseconds: 200),
      );
      expect(softer.level, inInclusiveRange(0.2, 0.8));
    });

    test('a kick after quiet bass is a beat, but not twice within a '
        'quarter second', () {
      final a = SoundAnalyzer();
      var t = Duration.zero;
      const step = Duration(milliseconds: 50);
      SoundFrame add(Int16List s) {
        t += step;
        return a.add(s, 16000, t);
      }

      for (var i = 0; i < 10; i++) {
        expect(add(_tone(80, 50, amplitude: 0.05)).beat, isFalse);
      }
      expect(add(_tone(80, 50, amplitude: 0.9)).beat, isTrue);
      expect(add(_tone(80, 50, amplitude: 0.9)).beat, isFalse);
    });

    test(
      'pulse moves the colour on a beat and flashes, calm drifts slowly',
      () {
        final pulse = MusicMapper(MusicMode.pulse);
        const beat = SoundFrame(
          level: 0.5,
          beat: true,
          bass: 1,
          mid: 0,
          treble: 0,
          pitch: 0,
        );
        final one = pulse.next(beat, const Duration(milliseconds: 100));
        final two = pulse.next(beat, const Duration(milliseconds: 100));
        expect(one.brightness, 100);
        expect(one.rgb, isNot(two.rgb));
        final calm = MusicMapper(MusicMode.calm);
        final a = calm.next(beat, const Duration(milliseconds: 100));
        final b = calm.next(beat, const Duration(milliseconds: 100));
        expect((a.brightness - b.brightness).abs(), lessThan(5));
        expect(a.brightness, inInclusiveRange(30, 80));
        final spectrum = MusicMapper(MusicMode.spectrum);
        final red = spectrum.next(beat, const Duration(milliseconds: 100));
        expect(red.rgb!.r, 255);
      },
    );
  });

  group('the commands', () {
    late FakeLightBus bus;
    late LightMusicCommands music;
    var now = Duration.zero;

    setUp(() {
      now = Duration.zero;
      bus = FakeLightBus()
        ..add(
          'wiz',
          'philips_wiz_udp',
          state: {'state': true, 'dimming': 60, 'temp': 3000},
        )
        ..add('strip', 'tuya_light', state: {'20': true, '22': 500, '23': 0})
        ..add('plug', 'tasmota_mqtt', state: {'POWER': true, 'Dimmer': 50});
      music = LightMusicCommands(
        bus,
        gapOf: (_) => Duration.zero,
        clock: () => now,
      );
    });

    tearDown(() => music.close());

    Future<ApiError> refused(Future<Object?> call) async {
      try {
        await call;
      } on ApiError catch (e) {
        return e;
      }
      fail('was not refused');
    }

    Future<Map<String, Object?>> frame(Int16List s) {
      now += const Duration(milliseconds: 100);
      return music.frame({'samples': _base64(s), 'rate': 16000});
    }

    test('start checks the lights, mode and sensitivity', () async {
      expect(
        (await refused(
          music.start({
            'lights': ['plug'],
          }),
        )).message,
        'plug is not a colour light',
      );
      expect(
        (await refused(
          music.start({
            'lights': ['gone'],
          }),
        )).type,
        'not_found',
      );
      expect(
        (await refused(
          music.start({
            'lights': ['wiz'],
            'mode': 'disco',
          }),
        )).message,
        'mode must be pulse, spectrum, calm',
      );
      expect(
        (await refused(
          music.start({
            'lights': ['wiz'],
            'sensitivity': 101,
          }),
        )).message,
        'sensitivity must be 0 to 100',
      );
      expect((await refused(frame(Int16List(10)))).type, 'conflict');
      final started = await music.start({
        'lights': ['wiz', 'strip'],
        'mode': 'spectrum',
      });
      expect(started['running'], isTrue);
      expect(started['mode'], 'spectrum');
      expect(started['lights'], ['wiz', 'strip']);
    });

    test('frames turn into colours on every light, and stopping puts them '
        'back as they were', () async {
      await music.start({
        'lights': ['wiz', 'strip'],
      });
      final r = await frame(_tone(100, 100, amplitude: 0.8));
      expect(r['level'], greaterThan(0.5));
      expect(r['lights'], ['wiz', 'strip']);
      await Future<void>.delayed(Duration.zero);
      expect(bus.to('wiz').first.capability, 'rgb');
      expect(bus.to('wiz').first.by, 'music');
      expect(bus.to('strip').first.capability, 'rgb');
      bus.sent.clear();
      final stopped = await music.stop();
      expect(stopped, {
        'stopped': true,
        'restored': ['wiz', 'strip'],
      });
      expect(bus.devices['wiz']!.state['dimming'], 60);
      expect(bus.devices['wiz']!.state['temp'], 3000);
      expect(bus.devices['strip']!.state['22'], 500);
      expect(music.status()['running'], isFalse);
    });

    test(
      'bad frames are refused and frames sent too fast are dropped',
      () async {
        await music.start({
          'lights': ['wiz'],
        });
        expect(
          (await refused(music.frame({'samples': 'AAA', 'rate': 16000})))
              .message,
          contains('base64'),
        );
        expect(
          (await refused(music.frame({'samples': '', 'rate': 4000}))).message,
          contains('8000 to 48000'),
        );
        expect(
          (await refused(frame(Int16List(16001)))).message,
          'a frame carries at most 1 s of sound',
        );
        await frame(_tone(200, 100));
        final fast = await music.frame({
          'samples': _base64(_tone(200, 10)),
          'rate': 16000,
        });
        expect(fast['dropped'], isTrue);
      },
    );

    test('a light someone else commands leaves music sync and is not put '
        'back', () async {
      await music.start({
        'lights': ['wiz', 'strip'],
      });
      await frame(_tone(100, 100, amplitude: 0.8));
      bus.change('wiz', {'state': true, 'dimming': 20}, by: 'user');
      expect(music.status()['lights'], ['strip']);
      final stopped = await music.stop();
      expect(stopped['restored'], ['strip']);
      expect(bus.devices['wiz']!.state['dimming'], 20);
    });

    test('status says how it goes and each light\'s pace', () async {
      await music.start({
        'lights': ['wiz'],
        'sensitivity': 70,
      });
      await frame(_tone(100, 100));
      final s = music.status();
      expect(s['running'], isTrue);
      expect(s['sensitivity'], 70);
      expect(s['frames'], 1);
      expect(s['paceMs'], {'wiz': 0});
    });
  });
}
