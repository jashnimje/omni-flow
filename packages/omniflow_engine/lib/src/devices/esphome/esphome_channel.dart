import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../../storage/secret_store.dart';
import '../../template/template_renderer.dart';
import '../channels.dart';
import '../device.dart';
import 'esphome_api.dart';
import 'esphome_connection.dart';
import 'esphome_manifest.dart';

/// The secret setting holding the device's base64 `api: encryption: key:`.
const esphomeNoiseKeySecret = 'noiseKey';

/// The secret setting holding the legacy `api: password:`.
const esphomePasswordSecret = 'password';

/// States an ESPHome device pushed, by capability id, for
/// `DeviceService.applyPush`.
class EsphomePush {
  const EsphomePush(this.deviceId, this.body);

  final String deviceId;
  final Map<String, Object?> body;
}

/// What a device listed when OmniFlow connected, for storing as its
/// [esphomeEntitiesSetting].
class EsphomeListing {
  const EsphomeListing(this.deviceId, this.entities, this.info, {this.mac});

  final String deviceId;
  final List<EsphomeEntity> entities;
  final Map<String, Object?> info;
  final String? mac;
}

/// The ESPHome native API ([TransportType.esphome]), one connection per
/// device, kept open so the device pushes its states.
///
/// A command renders to `{"esphome": kind, "key": entity key, ...}`, which
/// [esphomeCapabilities] writes, or `{"esphome": "states"}`, the poll, which
/// opens the connection when needed and answers every state known. Pushed
/// states arrive on [pushes], keyed by capability id like a poll, and each
/// new connection's entity list on [listings]. A changed `noiseKey` or
/// `password` secret opens a new connection on the next command.
class EsphomeChannel implements DriverChannel {
  EsphomeChannel({
    required this._secrets,
    this.timeout = const Duration(seconds: 5),
    this.initialStates = const Duration(seconds: 2),
    this.clientInfo = 'OmniFlow',
  });

  final SecretStore _secrets;
  final Duration timeout;

  /// How long a fresh connection waits for the first states to come in.
  final Duration initialStates;
  final String clientInfo;
  final _renderer = const TemplateRenderer();
  final _live = <String, _Live>{};
  final _opening = <String, Future<_Live>>{};
  final _pushes = StreamController<EsphomePush>.broadcast();
  final _listings = StreamController<EsphomeListing>.broadcast();

  Stream<EsphomePush> get pushes => _pushes.stream;
  Stream<EsphomeListing> get listings => _listings.stream;

  @override
  Future<ChannelReply> send(ChannelRequest request) async {
    final rendered = _renderer.render(request.command, request.context);
    if (rendered is! Map || rendered['esphome'] is! String) {
      throw ArgumentError('an ESPHome command renders to {"esphome": ...}');
    }
    final command = Map<String, Object?>.from(rendered);
    final live = await _connection(request);
    final kind = command['esphome'] as String;
    if (kind == 'states') return ChannelReply(_allStates(live));
    if (kind == 'info') {
      return ChannelReply({
        ...live.conn.info,
        'name': live.conn.name,
        'mac': ?live.conn.mac,
        'encrypted': live.psk != null,
        esphomeEntitiesSetting: [
          for (final e in live.conn.entities) e.toJson(),
        ],
      });
    }
    final key = command['key'];
    if (key is! int) throw ArgumentError('an ESPHome command names a key');
    live.conn.send(_message(kind, key, command));
    return const ChannelReply({});
  }

  /// Drops [deviceId]'s connection, for a device removed or re-keyed.
  Future<void> forget(String deviceId) async {
    final live = _live.remove(deviceId);
    await live?.close();
  }

  Future<void> close() async {
    for (final id in [..._live.keys]) {
      await forget(id);
    }
    await _pushes.close();
    await _listings.close();
  }

  (int, Uint8List) _message(String kind, int key, Map<String, Object?> c) {
    bool on(Object? v) => v == true;
    double number(Object? v, String what) => v is num
        ? v.toDouble()
        : throw ArgumentError('an ESPHome $what is a number');
    switch (kind) {
      case 'switch':
        return EsphomeCommand.switchState(key, on(c['state']));
      case 'fan':
        return EsphomeCommand.fan(key, on(c['state']));
      case 'button':
        return EsphomeCommand.button(key);
      case 'number':
        return EsphomeCommand.number(key, number(c['state'], 'number'));
      case 'select':
        final option = c['state'];
        if (option is! String) {
          throw ArgumentError('an ESPHome select takes one of its options');
        }
        return EsphomeCommand.select(key, option);
      case 'cover':
        return EsphomeCommand.cover(
          key,
          (number(c['position'], 'position') / 100).clamp(0, 1).toDouble(),
        );
      case 'light':
        final brightness = c['brightness'];
        final r = c['r'], g = c['g'], b = c['b'];
        final kelvin = c['kelvin'];
        return EsphomeCommand.light(
          key,
          // Brightness 0 is off, since ESPHome keeps a light on at 0.
          state: brightness is num
              ? brightness > 0
              : c.containsKey('state')
              ? on(c['state'])
              : null,
          brightness: brightness is num && brightness > 0
              ? (brightness / 100).clamp(0, 1).toDouble()
              : null,
          rgb: r is num && g is num && b is num
              ? (r / 255, g / 255, b / 255)
              : null,
          mireds: kelvin is num && kelvin > 0 ? 1000000 / kelvin : null,
        );
    }
    throw ArgumentError('ESPHome has no command $kind');
  }

  Map<String, Object?> _allStates(_Live live) => {
    esphomeOnlineKey: true,
    for (final e in live.conn.entities)
      if (live.conn.values.containsKey(e.key))
        ...esphomeStateOf(e, live.conn.values[e.key]),
  };

  Future<_Live> _connection(ChannelRequest request) async {
    final device = request.device;
    final psk = await _psk(device);
    final password =
        await _secrets.read(
          deviceSecretKey(device.id, esphomePasswordSecret),
        ) ??
        '';
    final host = device.host;
    final port = device.port ?? request.manifest.transport.port ?? 6053;
    final current = _live[device.id];
    if (current != null &&
        current.conn.isOpen &&
        current.same(host, port, psk, password)) {
      return current;
    }
    if (current != null) await forget(device.id);
    final pending = _opening[device.id];
    if (pending != null) return pending;
    final opening = _open(device.id, host, port, psk, password);
    _opening[device.id] = opening;
    try {
      return await opening;
    } finally {
      _opening.remove(device.id);
    }
  }

  Future<_Live> _open(
    String deviceId,
    String host,
    int port,
    Uint8List? psk,
    String password,
  ) async {
    final conn = await EsphomeConnection.open(
      host: host,
      port: port,
      psk: psk,
      password: password,
      clientInfo: clientInfo,
      timeout: timeout,
    );
    try {
      final info = await conn.deviceInfo();
      final entities = await conn.listEntities();
      final byKey = {for (final e in entities) e.key: e};
      final live = _Live(conn, host, port, psk, password);
      live.sub = conn.states.listen((s) {
        final e = byKey[s.key];
        if (e == null || _pushes.isClosed) return;
        final body = esphomeStateOf(e, s.value);
        if (body.isNotEmpty) _pushes.add(EsphomePush(deviceId, body));
      });
      unawaited(
        conn.done.then((_) {
          if (identical(_live[deviceId], live)) {
            _live.remove(deviceId);
            if (!_pushes.isClosed) {
              _pushes.add(
                EsphomePush(deviceId, const {esphomeOnlineKey: false}),
              );
            }
          }
        }),
      );
      _live[deviceId] = live;
      if (!_listings.isClosed) {
        _listings.add(EsphomeListing(deviceId, entities, info, mac: conn.mac));
      }
      conn.subscribe();
      await _firstStates(conn, entities);
      return live;
    } on Object {
      await conn.close();
      rethrow;
    }
  }

  /// Waits until every entity with a state has sent one, or
  /// [initialStates] passes, so the first poll is not empty.
  Future<void> _firstStates(
    EsphomeConnection conn,
    List<EsphomeEntity> entities,
  ) async {
    final wanted = {
      for (final e in entities)
        if (e.kind != EsphomeKind.button) e.key,
    };
    bool all() => wanted.every(conn.values.containsKey);
    if (all()) return;
    final done = Completer<void>();
    final sub = conn.states.listen((_) {
      if (all() && !done.isCompleted) done.complete();
    });
    try {
      await Future.any([done.future, conn.done]).timeout(initialStates);
    } on TimeoutException {
      // A device can hold back a state it has not read yet.
    } finally {
      await sub.cancel();
    }
  }

  Future<Uint8List?> _psk(Device device) async {
    final name = deviceSecretKey(device.id, esphomeNoiseKeySecret);
    final text = (await _secrets.read(name))?.trim();
    if (text == null || text.isEmpty) return null;
    final Uint8List bytes;
    try {
      bytes = base64.decode(text);
    } on FormatException {
      throw CommandFailedException(
        'the noiseKey secret of ${device.id} is not base64. Copy the key '
        'under api: encryption: in the device configuration',
      );
    }
    if (bytes.length != 32) {
      throw CommandFailedException(
        'the noiseKey secret of ${device.id} is not a 32-byte key',
      );
    }
    return bytes;
  }
}

class _Live {
  _Live(this.conn, this.host, this.port, this.psk, this.password);

  final EsphomeConnection conn;
  final String host;
  final int port;
  final Uint8List? psk;
  final String password;
  StreamSubscription<Object?>? sub;

  bool same(String h, int p, Uint8List? k, String pw) =>
      h == host &&
      p == port &&
      pw == password &&
      (k == null) == (psk == null) &&
      (k == null || _equal(k, psk!));

  static bool _equal(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  Future<void> close() async {
    await sub?.cancel();
    await conn.close();
  }
}
