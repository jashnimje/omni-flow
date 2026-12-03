import '../devices/device.dart';
import '../manifest/capability.dart';
import '../manifest/driver_manifest.dart';
import 'ir_library.dart';

/// The driver of a thing that is worked by infrared.
const irRemoteDriverId = 'ir_remote';

/// Its settings: the codeset it sends (`tv.samsung`, `ac.lg`, or
/// `learned.<board>` for the buttons a board learned), and who sends it
/// (`phone`, a phone thing, or an OmniFlow board).
const irCodesetSetting = 'codeset';
const irSenderSetting = 'sender';

/// The sender that means this engine's own phone.
const irPhoneSender = 'phone';

/// A codeset made of the buttons an OmniFlow board learned:
/// `learned.<board id>`.
const irLearnedPrefix = 'learned.';

/// The phone action that sends one pattern, answered with
/// `phone.actionDone` like the others.
const irTransmitAction = 'ir_transmit';

/// The capability the phone driver gets for [irTransmitAction], so a
/// phone that is not connected is named with what it could not do.
const irTransmitCapability = CapabilitySpec(
  id: irTransmitAction,
  type: CapabilityType.action,
  label: 'Send infrared',
  params: {},
  command: {'phoneAction': irTransmitAction},
);

/// The command keys in the driver: `{"irKey": "power"}` for a key,
/// `{"irDigits": "{{value}}"}` for a channel number, and `{"irAc":
/// "state"}` (or one field, `"temperature"`) for an air conditioner.
const irKeyCommand = 'irKey';
const irDigitsCommand = 'irDigits';
const irAcCommand = 'irAc';

/// The capabilities an AC codeset keeps.
const irAcCapabilities = {
  'ac_state',
  'ac_power',
  'ac_mode',
  'ac_temperature',
  'ac_fan',
  'ac_swing',
};

bool isIrRemote(DriverManifest? manifest) =>
    manifest?.id == irRemoteDriverId ||
    manifest?.transport.type == TransportType.ir;

/// The `ir_remote` manifest as it applies to [device]: a TV or set-top box
/// keeps the keys its codeset has, and `channel_number` when it has the
/// digits; an air conditioner keeps the AC capabilities, narrowed to the
/// modes, fans and temperatures its protocol takes. A learned codeset
/// keeps every key, since the board's buttons are read when it sends.
DriverManifest irManifestFor(DriverManifest base, Device device) {
  final id = device.settings[irCodesetSetting];
  if (id is! String || id.startsWith(irLearnedPrefix)) return base;
  final codeset = irCodeset(id);
  if (codeset == null) return base;
  final ac = codeset.ac;
  if (ac == null) {
    return base.withCapabilities(
      const [],
      keep: (c) =>
          codeset.keys.containsKey(c.id) ||
          (c.id == 'channel_number' && codeset.hasDigits),
    );
  }
  final modes = [for (final m in ac.modes) m.wireName];
  final fans = [for (final f in ac.fans) f.wireName];
  CapabilitySpec narrow(CapabilitySpec c) => c.withParams({
    for (final MapEntry(:key, :value) in c.params.entries)
      key: switch ((c.id, key)) {
        ('ac_state', 'mode') ||
        ('ac_mode', 'value') => value.copyWith(values: modes),
        ('ac_state', 'fan') ||
        ('ac_fan', 'value') => value.copyWith(values: fans),
        ('ac_state', 'temperature') || ('ac_temperature', 'value') =>
          value.copyWith(min: ac.minTemperature, max: ac.maxTemperature),
        _ => value,
      },
  });
  final kept = [
    for (final c in base.capabilities)
      if (irAcCapabilities.contains(c.id)) narrow(c),
  ];
  return base.withCapabilities(kept, keep: (_) => false);
}
