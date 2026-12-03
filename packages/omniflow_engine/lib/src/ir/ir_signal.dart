import '../api/api_error.dart';

/// One infrared transmission as Android's `ConsumerIrManager.transmit`
/// takes it: a carrier in Hz and alternating on and off times in
/// microseconds, starting with on.
class IrSignal {
  IrSignal(this.frequency, List<int> pattern)
    : pattern = List.unmodifiable(pattern);

  final int frequency;
  final List<int> pattern;

  /// How long the whole pattern takes, in microseconds.
  int get durationUs => pattern.fold(0, (a, b) => a + b);

  /// This signal, then [then] after a gap of [gapUs], on the same carrier.
  IrSignal followedBy(IrSignal then, int gapUs) {
    if (then.frequency != frequency) {
      throw ArgumentError('two signals on different carriers');
    }
    return IrSignal(frequency, [...pattern, gapUs, ...then.pattern]);
  }

  Map<String, Object?> toJson() => {'frequency': frequency, 'pattern': pattern};

  @override
  String toString() => 'IrSignal($frequency Hz, ${pattern.length} times)';
}

/// The carriers a consumer IR receiver takes. Remotes use 30 to 60 kHz,
/// most of them 36 to 40.
const irMinFrequency = 15000;
const irMaxFrequency = 500000;

/// The longest pattern the engine sends: 1024 times and 2 seconds. Android
/// does not publish a limit, and some IR HALs refuse longer ones.
const irMaxPatternLength = 1024;
const irMaxPatternUs = 2000000;

/// [frequency] and [pattern] checked as a sender takes them. Throws
/// `invalid` with what is wrong.
IrSignal checkedSignal(Object? frequency, Object? pattern) {
  if (frequency is! int ||
      frequency < irMinFrequency ||
      frequency > irMaxFrequency) {
    throw ApiError(
      'invalid',
      'frequency is the carrier in Hz, $irMinFrequency to $irMaxFrequency '
          '(most remotes use 36000 to 40000)',
    );
  }
  if (pattern is! List || pattern.isEmpty) {
    throw ApiError(
      'invalid',
      'pattern is a list of on and off times in microseconds, starting '
          'with on',
    );
  }
  final times = <int>[];
  for (final t in pattern) {
    if (t is! int || t < 1 || t > irMaxPatternUs) {
      throw ApiError(
        'invalid',
        'each time in pattern is a whole number of microseconds, 1 to '
            '$irMaxPatternUs',
      );
    }
    times.add(t);
  }
  final signal = IrSignal(frequency, times);
  checkLimits(signal);
  return signal;
}

/// Throws `invalid` when [signal] is longer than a sender takes.
void checkLimits(IrSignal signal) {
  if (signal.pattern.length > irMaxPatternLength) {
    throw ApiError(
      'invalid',
      'the pattern has ${signal.pattern.length} times, more than the '
          '$irMaxPatternLength a phone sends at once',
    );
  }
  if (signal.durationUs > irMaxPatternUs) {
    throw ApiError(
      'invalid',
      'the pattern lasts ${signal.durationUs ~/ 1000} ms, longer than the '
          '${irMaxPatternUs ~/ 1000} ms a phone sends at once',
    );
  }
}

/// Builds a pattern from marks and spaces given one at a time, joining two
/// of the same kind in a row (a bi-phase code such as RC5 or RC6 ends one
/// bit and starts the next on the same level).
class PatternBuilder {
  final _times = <int>[];
  var _lastOn = false;

  void mark(int us) => _add(us, true);

  void space(int us) => _add(us, false);

  void _add(int us, bool on) {
    if (us <= 0) return;
    if (_times.isEmpty) {
      // A pattern starts with on: a leading space is the idle line.
      if (!on) return;
      _times.add(us);
      _lastOn = true;
      return;
    }
    if (on == _lastOn) {
      _times[_times.length - 1] += us;
    } else {
      _times.add(us);
      _lastOn = on;
    }
  }

  /// The pattern, ending on a mark: a trailing space is the idle line.
  List<int> build() {
    final out = [..._times];
    if (out.isNotEmpty && !_lastOn) out.removeLast();
    return out;
  }
}
