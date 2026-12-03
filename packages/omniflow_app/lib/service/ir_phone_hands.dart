import 'package:flutter/services.dart';

import '../api/engine_client.dart';
import '../api/ir_calls.dart';
import 'phone_actions.dart';

/// The phone's IR blaster, as IrBlasterBridge.kt gives it.
abstract interface class IrBlaster {
  /// Whether this phone has an IR emitter. False on phones without one and
  /// on the emulator.
  Future<bool> hasEmitter();

  /// The carrier ranges it sends, `[[min, max], ...]` in Hz.
  Future<List<List<int>>> carrierFrequencies();

  /// Sends [pattern] (on and off times in microseconds, starting with on)
  /// at [frequency] Hz. Answers `{ok, error?, errorType?}`.
  Future<Map<String, Object?>> transmit(int frequency, List<int> pattern);
}

/// IrBlasterBridge.kt on the `omniflow/ir` channel.
class AndroidIrBlaster implements IrBlaster {
  const AndroidIrBlaster([this._channel = const MethodChannel(channelName)]);

  static const channelName = 'omniflow/ir';

  final MethodChannel _channel;

  @override
  Future<bool> hasEmitter() async {
    try {
      return await _channel.invokeMethod<bool>('hasIrEmitter') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<List<List<int>>> carrierFrequencies() async {
    try {
      final ranges = await _channel.invokeMethod<List<Object?>>(
        'carrierFrequencies',
      );
      return [
        for (final r in ranges ?? const [])
          if (r is List && r.length == 2 && r[0] is int && r[1] is int)
            [r[0] as int, r[1] as int],
      ];
    } on MissingPluginException {
      return const [];
    } on PlatformException {
      return const [];
    }
  }

  @override
  Future<Map<String, Object?>> transmit(
    int frequency,
    List<int> pattern,
  ) async {
    try {
      await _channel.invokeMethod<void>('transmit', {
        'frequency': frequency,
        'pattern': pattern,
      });
      return const {'ok': true};
    } on MissingPluginException {
      return const {
        'ok': false,
        'error': 'This phone cannot send infrared from OmniFlow',
        'errorType': 'unavailable',
      };
    } on PlatformException catch (e) {
      return {
        'ok': false,
        'error': e.message ?? 'The phone could not send the code',
        'errorType': e.code == 'no_emitter' ? 'unavailable' : 'device_error',
      };
    }
  }
}

/// The phone's hands with the IR blaster added: `ir_transmit` goes to
/// [blaster], every other action to [inner]. The engine asks for it as
/// for any phone action and waits for `phone.actionDone`.
class IrPhoneHands implements PhoneHands {
  const IrPhoneHands(this.inner, {this.blaster = const AndroidIrBlaster()});

  static const transmitAction = 'ir_transmit';

  final PhoneHands inner;
  final IrBlaster blaster;

  @override
  Future<Map<String, Object?>> run(
    String action,
    Map<String, Object?> params,
  ) async {
    if (action != transmitAction) return inner.run(action, params);
    final frequency = params['frequency'];
    final pattern = params['pattern'];
    if (frequency is! int ||
        pattern is! List ||
        pattern.isEmpty ||
        pattern.any((t) => t is! int || t <= 0)) {
      return const {
        'ok': false,
        'error': 'That is not an infrared pattern',
        'errorType': 'invalid',
      };
    }
    return blaster.transmit(frequency, pattern.cast<int>());
  }

  @override
  Future<void> watch(Map<String, Object?> watch) => inner.watch(watch);

  @override
  Future<List<Map<String, Object?>>> calendar(List<String> words) =>
      inner.calendar(words);
}

/// Tells the engine once whether this phone has an IR blaster, and the
/// carriers it sends (`phone.ir`). It does not change while the app runs.
Future<void> reportIrBlaster(
  EngineClient engine, {
  IrBlaster blaster = const AndroidIrBlaster(),
}) async {
  final has = await blaster.hasEmitter();
  final ranges = has ? await blaster.carrierFrequencies() : <List<int>>[];
  try {
    await engine.call(IrCalls.phoneIr, IrCalls.phoneIrArgs(has, ranges));
  } on Object {
    return;
  }
}
