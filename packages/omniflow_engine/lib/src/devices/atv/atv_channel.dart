import 'dart:async';
import 'dart:io';

import '../../manifest/driver_manifest.dart';
import '../../storage/secret_store.dart';
import '../../template/template_renderer.dart';
import '../../transports/udp_transport.dart' show TransportTimeoutException;
import '../adb/tv_keys.dart';
import '../adb/wake_on_lan.dart';
import '../channels.dart';
import '../device.dart';
import 'atv_identity.dart';
import 'atv_link.dart';
import 'atv_names.dart';

/// An Android TV's state, pushed when the remote service reports it.
typedef AtvPush = ({String deviceId, Map<String, Object?> body});

/// The secret that pins an ADB TV's remote, kept apart from anything the
/// ADB route stores.
const atvRemotePinOnAdb = 'remoteCertSha256';

/// A pairing left waiting for its code is dropped after this.
const atvPairingWait = Duration(minutes: 3);

/// The longest text one command types.
const atvMaxText = 1000;

final _linkPattern = RegExp(
  r'^(https?://[^\s]{1,2000}|market://launch\?id=[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z][a-zA-Z0-9_]*)+)$',
);
final _packagePattern = RegExp(
  r'^[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z][a-zA-Z0-9_]*)+$',
);

/// The Android TV Remote protocol v2 for [TransportType.atvremote] devices,
/// and as a second route for an Android TV already added over ADB.
///
/// Pairing is the user's two steps: [pairStart] makes the TV show a code,
/// and [pairFinish] answers it and pins the TV's identity as a device
/// secret. After that one connection per TV stays open, answering the TV's
/// pings, and every command rides it. Without a pin the channel never
/// connects, so a poll or an agent cannot make the TV show a code.
///
/// A rendered command is `{op: key, key, longPress?}` (a key name from the
/// TV key catalog or a key code 0 to 999), `{op: text, text}`, `{op: link,
/// link}` (an `http`, `https` or `market://launch?id=` link), `{op: launch,
/// package}`, `{op: wake_on_lan}` (the `mac` setting, sent without
/// connecting), or `{op: state}`, which answers with the TV's power, app
/// and volume.
class AtvRemoteChannel implements DriverChannel {
  AtvRemoteChannel(
    this._secrets, {
    this.clientName = 'OmniFlow',
    Future<AtvIdentity> Function()? identity,
    WakeOnLanSender? wake,
  }) : _identityLoader = identity,
       _wake = wake ?? broadcastWakeOnLan;

  final WakeOnLanSender _wake;

  final SecretStore _secrets;
  final String clientName;
  final Future<AtvIdentity> Function()? _identityLoader;
  Future<AtvIdentity>? _identity;
  final _remotes = <String, AtvRemote>{};
  final _connecting = <String, Future<AtvRemote>>{};
  final _pairings = <String, ({AtvPairing pairing, Timer expiry})>{};
  final _pushes = StreamController<AtvPush>.broadcast();
  var _closed = false;

  /// State the remote service reported, keyed by device.
  Stream<AtvPush> get pushes => _pushes.stream;

  Future<AtvIdentity> identity() => _identity ??=
      (_identityLoader ?? () => loadOrCreateAtvIdentity(_secrets))();

  /// The secret that holds [manifest]'s devices' pinned TV identity.
  static String pinSecretFor(DriverManifest manifest) =>
      manifest.transport.type == TransportType.atvremote
      ? atvPairedSecret
      : atvRemotePinOnAdb;

  static int _remotePort(Device device, DriverManifest manifest) =>
      manifest.transport.type == TransportType.atvremote
      ? device.port ?? manifest.transport.port ?? atvRemotePort
      : atvRemotePort;

  static int _pairingPort(Device device, DriverManifest manifest) {
    final configured = manifest.transport.options['pairingPort'];
    if (configured is int) return configured;
    return _remotePort(device, manifest) + 1;
  }

  /// Whether [device] has been paired over the remote protocol.
  Future<bool> isPaired(Device device, DriverManifest manifest) async =>
      await _secrets.read(deviceSecretKey(device.id, pinSecretFor(manifest))) !=
      null;

  /// Starts pairing: the TV shows a six digit code until [pairFinish] or
  /// [atvPairingWait] passes.
  Future<void> pairStart(Device device, DriverManifest manifest) async {
    _checkOpen();
    _dropPairing(device.id);
    final pairing = await AtvPairing.start(
      host: device.host,
      port: _pairingPort(device, manifest),
      identity: await identity(),
      clientName: clientName,
      timeout: Duration(milliseconds: manifest.reliability.timeoutMs),
    );
    _pairings[device.id] = (
      pairing: pairing,
      expiry: Timer(atvPairingWait, () => _dropPairing(device.id)),
    );
  }

  /// Whether a pairing for [deviceId] waits for its code.
  bool pairingWaits(String deviceId) {
    final p = _pairings[deviceId];
    return p != null && !p.pairing.isClosed;
  }

  /// Answers the code the TV shows. On success the TV's identity is pinned
  /// and the next command connects. A code that does not match leaves the
  /// pairing waiting, so it can be typed again.
  Future<void> pairFinish(
    Device device,
    DriverManifest manifest,
    String code,
  ) async {
    final waiting = _pairings[device.id];
    if (waiting == null || waiting.pairing.isClosed) {
      _dropPairing(device.id);
      throw AtvPairingException(
        'no pairing is waiting for ${device.name.isEmpty ? device.id : device.name}. Start pairing again',
      );
    }
    final String pinned;
    try {
      pinned = await waiting.pairing.finish(
        code,
        timeout: Duration(milliseconds: manifest.reliability.timeoutMs),
      );
    } on AtvPairingException catch (e) {
      // A mistyped code was refused before it was sent, and the TV still
      // shows its code. Anything else ended the pairing.
      if (!e.wrongCode || waiting.pairing.isClosed) _dropPairing(device.id);
      rethrow;
    }
    _dropPairing(device.id);
    forget(device.id);
    await _secrets.write(
      deviceSecretKey(device.id, pinSecretFor(manifest)),
      pinned,
    );
  }

  void _dropPairing(String deviceId) {
    final p = _pairings.remove(deviceId);
    p?.expiry.cancel();
    p?.pairing.close();
  }

  /// The open remote for [device], connecting when needed. A TV that is not
  /// paired fails with [PairingRequiredException], and nothing is sent.
  Future<AtvRemote> remoteFor(Device device, DriverManifest manifest) async {
    _checkOpen();
    final existing = _remotes[device.id];
    if (existing != null &&
        !existing.isClosed &&
        existing.host == device.host &&
        existing.port == _remotePort(device, manifest)) {
      return existing;
    }
    // The callback must not return the removed future: whenComplete would
    // wait for it, and so for itself.
    return _connecting[device.id] ??= _connect(device, manifest).whenComplete(
      () {
        _connecting.remove(device.id);
      },
    );
  }

  Future<AtvRemote> _connect(Device device, DriverManifest manifest) async {
    _drop(device.id);
    final pin = await _secrets.read(
      deviceSecretKey(device.id, pinSecretFor(manifest)),
    );
    if (pin == null) {
      throw PairingRequiredException(device.id, name: device.name);
    }
    final AtvRemote remote;
    try {
      remote = await AtvRemote.connect(
        host: device.host,
        port: _remotePort(device, manifest),
        identity: await identity(),
        deviceId: device.id,
        pinnedIdentity: pin,
        timeout: Duration(milliseconds: manifest.reliability.timeoutMs),
        onChange: (state) {
          if (!_pushes.isClosed) {
            _pushes.add((deviceId: device.id, body: state.toJson()));
          }
        },
      );
    } on AtvHandshakeException {
      // The TV ends the handshake for a client it no longer trusts (its
      // remote service data was cleared, or it was reset).
      throw CommandFailedException(
        '${device.name.isEmpty ? device.id : device.name} no longer trusts '
        'OmniFlow. Pair it again with the code the TV shows',
      );
    }
    if (_closed) {
      remote.close();
      _checkOpen();
    }
    _remotes[device.id] = remote;
    unawaited(
      remote.done.then((_) {
        if (identical(_remotes[device.id], remote)) _remotes.remove(device.id);
      }),
    );
    return remote;
  }

  @override
  Future<ChannelReply> send(ChannelRequest request) async {
    final rendered = const TemplateRenderer().render(
      request.command,
      request.context,
    );
    if (rendered is! Map) {
      throw ArgumentError('an Android TV remote command renders to an object');
    }
    final command = Map<String, Object?>.from(rendered);
    if (command['op'] == 'wake_on_lan') {
      // The TV is asleep, so nothing connects: the packet wakes it.
      final mac = request.device.settings['mac'];
      if (mac is! String || mac.isEmpty) {
        throw CommandFailedException(
          'set the mac setting of ${request.device.id} to wake it over the network',
        );
      }
      await _wake(wakeOnLanPacketFor(mac));
      return const ChannelReply({'sent': 'wake_on_lan'});
    }
    final run = _parse(command);
    final remote = await remoteFor(request.device, request.manifest);
    try {
      run(remote);
    } on SocketException {
      _drop(request.device.id);
      throw TransportTimeoutException(
        '${request.device.id} closed its remote connection',
        mayHaveMoved: false,
      );
    }
    return ChannelReply({...remote.state.toJson(), 'sent': command['op']});
  }

  void Function(AtvRemote) _parse(Map<String, Object?> command) {
    final unknown = command.keys.where(
      (k) => !const {
        'op',
        'key',
        'longPress',
        'text',
        'link',
        'package',
      }.contains(k),
    );
    if (unknown.isNotEmpty) {
      throw ArgumentError('unknown fields: ${unknown.join(', ')}');
    }
    switch (command['op']) {
      case 'key':
        final keycode = atvKeycode(command['key']);
        final long = command['longPress'] == true;
        return (r) => r.key(keycode, longPress: long);
      case 'text':
        final text = command['text'];
        if (text is! String || text.isEmpty || text.length > atvMaxText) {
          throw ArgumentError('text is 1 to $atvMaxText characters');
        }
        return (r) => r.text(text);
      case 'link':
        final link = command['link'];
        if (link is! String || !_linkPattern.hasMatch(link)) {
          throw ArgumentError(
            'a link is http, https or market://launch?id=<package>',
          );
        }
        return (r) => r.link(link);
      case 'launch':
        final package = command['package'];
        if (package is! String || !_packagePattern.hasMatch(package)) {
          throw ArgumentError('a package is a Java package name');
        }
        return (r) => r.link('market://launch?id=$package');
      case 'state':
        return (_) {};
    }
    throw ArgumentError('op must be key, text, link, launch or state');
  }

  /// Drops the device's connection and any pairing waiting, so the next
  /// command reconnects with the secrets as they are now.
  void forget(String deviceId) {
    _drop(deviceId);
    _dropPairing(deviceId);
  }

  void _drop(String deviceId) => _remotes.remove(deviceId)?.close();

  void _checkOpen() {
    if (_closed) {
      throw CommandFailedException('the Android TV remote is shut down');
    }
  }

  Future<void> close() async {
    _closed = true;
    for (final id in [..._remotes.keys, ..._pairings.keys]) {
      forget(id);
    }
    await _pushes.close();
  }
}

/// The key code for a catalog key name or a number 0 to 999.
int atvKeycode(Object? key) {
  if (key is int && key >= 0 && key <= 999) return key;
  if (key is String) {
    final code = tvKeyCodes[key] ?? int.tryParse(key);
    if (code != null && code >= 0 && code <= 999) return code;
  }
  throw ArgumentError('$key is not a TV key name or a key code 0 to 999');
}
