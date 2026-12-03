import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'light_rig.dart';
import 'light_streamer.dart';

/// The sample rates a sound frame may state, in Hz.
const soundRateMin = 8000;
const soundRateMax = 48000;

/// [base64] as 16-bit little-endian mono samples. Throws [FormatException]
/// when it is not base64 or has an odd number of bytes.
Int16List samplesFromBase64(String base64) {
  final bytes = base64Decode(base64);
  if (bytes.length.isOdd) {
    throw const FormatException('16-bit samples come in pairs of bytes');
  }
  final data = ByteData.sublistView(bytes);
  return Int16List.fromList([
    for (var i = 0; i < bytes.length; i += 2) data.getInt16(i, Endian.little),
  ]);
}

/// An in-place radix-2 FFT of [re] and [im], whose length is a power of
/// two.
void fft(Float64List re, Float64List im) {
  final n = re.length;
  for (var i = 1, j = 0; i < n; i++) {
    var bit = n >> 1;
    for (; j & bit != 0; bit >>= 1) {
      j ^= bit;
    }
    j ^= bit;
    if (i < j) {
      final tr = re[i];
      re[i] = re[j];
      re[j] = tr;
      final ti = im[i];
      im[i] = im[j];
      im[j] = ti;
    }
  }
  for (var len = 2; len <= n; len <<= 1) {
    final angle = -2 * math.pi / len;
    final wr = math.cos(angle);
    final wi = math.sin(angle);
    for (var i = 0; i < n; i += len) {
      var cr = 1.0;
      var ci = 0.0;
      for (var k = 0; k < len ~/ 2; k++) {
        final a = i + k;
        final b = a + len ~/ 2;
        final xr = re[b] * cr - im[b] * ci;
        final xi = re[b] * ci + im[b] * cr;
        re[b] = re[a] - xr;
        im[b] = im[a] - xi;
        re[a] += xr;
        im[a] += xi;
        final next = cr * wr - ci * wi;
        ci = cr * wi + ci * wr;
        cr = next;
      }
    }
  }
}

/// What one frame of sound holds: its loudness against the recent loudest
/// (0 to 1), whether a beat landed, the share of bass, mids and treble,
/// and where the sound sits from low (0) to high (1).
class SoundFrame {
  const SoundFrame({
    required this.level,
    required this.beat,
    required this.bass,
    required this.mid,
    required this.treble,
    required this.pitch,
  });

  final double level;
  final bool beat;
  final double bass;
  final double mid;
  final double treble;
  final double pitch;
}

/// Turns sound frames into [SoundFrame]s: an FFT over the last 64 ms, the
/// level against a peak that falls slowly, and a beat when the bass jumps
/// well above its last second. [sensitivity] (0 to 100) widens the level's
/// range and lowers the beat's bar.
class SoundAnalyzer {
  SoundAnalyzer({this.sensitivity = 50});

  int sensitivity;

  var _rate = 0;
  var _window = Float64List(0);
  var _filled = 0;
  double? _peakDb;
  Duration? _lastAt;
  Duration? _lastBeat;
  final _bassHistory = <(Duration, double)>[];

  SoundFrame add(Int16List samples, int rate, Duration at) {
    if (rate != _rate) {
      _rate = rate;
      var n = 256;
      while (n < rate * 0.064 && n < 4096) {
        n <<= 1;
      }
      _window = Float64List(n);
      _filled = 0;
      _bassHistory.clear();
    }
    final n = _window.length;
    // The newest samples go at the end of the window.
    if (samples.length >= n) {
      for (var i = 0; i < n; i++) {
        _window[i] = samples[samples.length - n + i] / 32768;
      }
    } else {
      _window.setRange(0, n - samples.length, _window, samples.length);
      for (var i = 0; i < samples.length; i++) {
        _window[n - samples.length + i] = samples[i] / 32768;
      }
    }
    _filled = math.min(n, _filled + samples.length);

    var sum = 0.0;
    for (final s in samples) {
      sum += (s / 32768) * (s / 32768);
    }
    final rms = samples.isEmpty ? 0.0 : math.sqrt(sum / samples.length);
    final db = rms <= 0 ? -120.0 : 20 * math.log(rms) / math.ln10;
    final dt = _lastAt == null ? 0.0 : (at - _lastAt!).inMicroseconds / 1e6;
    _lastAt = at;
    // The peak falls 3 dB a second, so a quiet song after a loud one
    // still moves the lights.
    final falling = (_peakDb ?? db) - 3 * dt;
    final peak = math.max(db, math.max(falling, -50.0));
    _peakDb = peak;
    final range = 24 + 0.36 * sensitivity.clamp(0, 100);
    final level = db < -70
        ? 0.0
        : ((db - (peak - range)) / range).clamp(0.0, 1.0).toDouble();

    final re = Float64List(n);
    final im = Float64List(n);
    for (var i = 0; i < n; i++) {
      final hann = 0.5 - 0.5 * math.cos(2 * math.pi * i / (n - 1));
      re[i] = _window[i] * hann;
    }
    fft(re, im);
    final binHz = rate / n;
    double band(double lo, double hi) {
      var e = 0.0;
      final a = math.max(1, (lo / binHz).floor());
      final b = math.min(n ~/ 2, (hi / binHz).ceil());
      for (var k = a; k < b; k++) {
        e += re[k] * re[k] + im[k] * im[k];
      }
      return e;
    }

    final nyquist = rate / 2;
    final bass = band(40, 250);
    final mid = band(250, math.min(2000, nyquist));
    final treble = band(2000, math.min(8000, nyquist));
    final total = bass + mid + treble;
    var weighted = 0.0;
    var mags = 0.0;
    for (
      var k = math.max(1, (40 / binHz).floor());
      k < math.min(n ~/ 2, (8000 / binHz).ceil());
      k++
    ) {
      final m = math.sqrt(re[k] * re[k] + im[k] * im[k]);
      weighted += m * k * binHz;
      mags += m;
    }
    final centroid = mags == 0 ? 40.0 : weighted / mags;
    final pitch = (math.log(math.max(centroid, 40) / 40) / math.log(200))
        .clamp(0.0, 1.0)
        .toDouble();

    _bassHistory
      ..add((at, bass))
      ..removeWhere((e) => at - e.$1 > const Duration(seconds: 1));
    final mean =
        _bassHistory.fold<double>(0, (s, e) => s + e.$2) / _bassHistory.length;
    final bar = 1.8 - sensitivity.clamp(0, 100) / 100 * 0.6;
    final beat =
        _bassHistory.length > 3 &&
        level > 0.15 &&
        bass > mean * bar &&
        (_lastBeat == null ||
            at - _lastBeat! > const Duration(milliseconds: 250));
    if (beat) _lastBeat = at;
    return SoundFrame(
      level: level,
      beat: beat,
      bass: total == 0 ? 0 : bass / total,
      mid: total == 0 ? 0 : mid / total,
      treble: total == 0 ? 0 : treble / total,
      pitch: pitch,
    );
  }
}

/// How music turns into light.
enum MusicMode {
  /// A new colour on every beat, a flash that fades, brightness with the
  /// level.
  pulse,

  /// The colour follows where the sound sits, red for bass up to violet
  /// for treble, brightness with the level.
  spectrum,

  /// A slow drift of colour and a gentle, smoothed brightness.
  calm;

  static MusicMode? of(Object? name) =>
      values.where((m) => m.name == name).firstOrNull;
}

/// Turns [SoundFrame]s into a [LightLook] for [mode], keeping what it
/// needs between frames (the hue, a flash, smoothed values).
class MusicMapper {
  MusicMapper(this.mode);

  MusicMode mode;
  double _hue = 0;
  double _flash = 0;
  double _level = 0;
  double _pitch = 0;

  /// The look after [frame], [dt] after the one before.
  LightLook next(SoundFrame frame, Duration dt) {
    final s = dt.inMicroseconds / 1e6;
    switch (mode) {
      case MusicMode.pulse:
        if (frame.beat) {
          _hue = (_hue + 47) % 360;
          _flash = 1;
        } else {
          _flash = math.max(0, _flash - s / 0.3);
        }
        final bri = 15 + 85 * math.max(frame.level * 0.7, _flash);
        return LightLook(rgb: rgbFromHsv(_hue, 1, 1), brightness: bri.round());
      case MusicMode.spectrum:
        _pitch += (frame.pitch - _pitch) * 0.3;
        _level += (frame.level - _level) * 0.5;
        return LightLook(
          rgb: rgbFromHsv(_pitch * 270, 1, 1),
          brightness: (10 + 90 * _level).round(),
        );
      case MusicMode.calm:
        _pitch += (frame.pitch - _pitch) * 0.05;
        _level += (frame.level - _level) * 0.1;
        _hue = (_hue + 6 * s) % 360;
        return LightLook(
          rgb: rgbFromHsv(_hue + _pitch * 60, 0.85, 1),
          brightness: (30 + 50 * _level).round(),
        );
    }
  }
}
