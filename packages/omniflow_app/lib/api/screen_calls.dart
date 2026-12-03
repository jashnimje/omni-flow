import 'engine_calls.dart' show Json;

/// The engine commands the settings, board and device screens send, by
/// name, so every command the app sends is named in `lib/api/`. Each
/// screen still makes the call itself through the engine client.

/// Variables: `var.list`, `var.set`, `var.remove`.
abstract final class VarCalls {
  static const list = 'var.list';
  static const set = 'var.set';
  static const remove = 'var.remove';
}

/// What agents may do: `agent.access`, `agent.access.set`.
abstract final class AgentCalls {
  static const access = 'agent.access';
  static const setAccess = 'agent.access.set';
}

/// Backups: `config.export`, `config.import`.
abstract final class BackupCalls {
  static const export = 'config.export';
  static const import = 'config.import';

  /// The automatic backup: `{on, every, keep, target, nextAt?, lastAt?,
  /// lastFile?, lastError?, copy?: {at?, file?, error?}, backups}`.
  static const autoGet = 'backup.auto.get';

  /// `{on?, every?: daily | weekly, keep?, target?: {kind: engine |
  /// folder | device_folder | share, path?, uri?, label?}, now?}`.
  static const autoSet = 'backup.auto.set';

  /// `{ok, file?, error?}`: the copy to the phone folder, or the offer in
  /// the share sheet, worked or did not.
  static const autoCopied = 'backup.auto.copied';

  /// Written: `{file, name, at, keep, target}`, which the service copies.
  static const doneEvent = 'backup.done';

  /// The schedule, target or copy status changed.
  static const changedEvent = 'backup.changed';
}

/// Boards on USB: the ports, flashing, finding one and setting it up.
abstract final class BoardCalls {
  static const ports = 'board.ports';
  static const flash = 'board.flash';
  static const setup = 'board.setup';

  /// `board.erase`: the whole flash of an ESP board, with nothing left.
  static const erase = 'board.erase';
}

/// The serial terminal: its ports, a port held open while the terminal
/// shows it, what is sent, and the speed and reset lines. What arrives
/// comes as `serial.data` events, base64 in `data`.
abstract final class SerialCalls {
  static const ports = 'serial.ports';
  static const open = 'serial.open';
  static const write = 'serial.write';
  static const set = 'serial.set';
  static const close = 'serial.close';
  static const data = 'serial.data';
  static const closed = 'serial.closed';
}

/// Devices beyond the unified calls: finding, reading one, adding one,
/// its SSH host key, and pointing it at a new address.
abstract final class DeviceCalls {
  static const list = 'device.list';
  static const get = 'device.get';
  static const discover = 'device.discover';
  static const hostKey = 'device.hostkey';
  static const add = 'thing.add';

  /// `device.move`: the engine adds [id] again at the address of [find],
  /// keeping its driver, name, room, settings and automations.
  static const move = 'device.move';

  static Json moveArgs(String id, Json find) => {
    'id': id,
    'host': find['host'],
    'port': ?find['port'],
    'stableId': ?find['stableId'],
  };
}

/// Flows, for the run log.
abstract final class FlowCalls {
  static const list = 'flow.list';
}
