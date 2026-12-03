import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:mqtt_client/mqtt_client.dart';
import 'package:mqtt_client/mqtt_server_client.dart';

import 'api_error.dart';
import 'command_args.dart';
import 'engine_core.dart';
import 'house_things.dart' show houseIdOf;
import 'mode_commands.dart' show HomeFile;
import '../dag/message_parts.dart';
import '../transports/packet_tap.dart';

/// Where a broker's password is kept in the secret store.
String mqttBrokerSecretKey(String id) => 'mqtt/$id/password';

/// The most topics the browser keeps per broker.
const mqttBrowseTopicsMax = 2000;

/// The most `mqtt.message` events a browsed broker sends a second. The
/// rest still update the topic tree, which the browser reads again.
const mqttBrowseEventsPerSecond = 20;

/// The longest payload text the browser keeps per topic.
const mqttBrowsePayloadMax = 4096;

/// A broker the home's automations and the topic browser use: an MQTT
/// 3.1.1 server on the home network.
class MqttBroker {
  const MqttBroker({
    required this.id,
    required this.name,
    required this.host,
    this.port = 1883,
    this.username,
    this.tls = false,
  });

  final String id;
  final String name;
  final String host;
  final int port;
  final String? username;

  /// Whether the connection is encrypted (usually port 8883).
  final bool tls;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'host': host,
    'port': port,
    'username': ?username,
    'tls': tls,
  };

  static final _host = RegExp(r'^[A-Za-z0-9.\-:\[\]]{1,253}$');

  /// [json] checked, with the problems as `invalid` and the field.
  static MqttBroker parse(Map<String, Object?> json, {String? id}) {
    final name = '${json['name'] ?? ''}'.trim();
    if (name.isEmpty || name.length > 60) {
      throw ApiError('invalid', 'name is the broker\'s name, up to 60 letters');
    }
    final host = '${json['host'] ?? ''}'.trim();
    if (!_host.hasMatch(host)) {
      throw ApiError(
        'invalid',
        'host is the broker\'s address, like 192.168.1.20 or broker.local',
      );
    }
    final port = json['port'] ?? (json['tls'] == true ? 8883 : 1883);
    if (port is! int || port < 1 || port > 65535) {
      throw ApiError('invalid', 'port must be 1 to 65535');
    }
    final username = json['username'];
    if (username != null && (username is! String || username.length > 200)) {
      throw ApiError('invalid', 'username must be text');
    }
    final tls = json['tls'];
    if (tls != null && tls is! bool) {
      throw ApiError('invalid', 'tls must be true or false');
    }
    final chosen = id ?? json['id'];
    if (chosen != null &&
        (chosen is! String || !partIdPattern.hasMatch(chosen))) {
      throw ApiError(
        'invalid',
        'id must be lower snake case, like home_broker',
      );
    }
    return MqttBroker(
      id: (chosen as String?) ?? houseIdOf(name) ?? 'broker',
      name: name,
      host: host,
      port: port,
      username: (username as String?)?.isEmpty ?? true ? null : username,
      tls: tls == true,
    );
  }
}

/// The value the browser last saw on one topic.
class _TopicValue {
  _TopicValue(this.payload, this.retained, this.at);

  String payload;
  bool retained;
  DateTime at;
  var count = 1;

  Map<String, Object?> toJson(String topic) => {
    'topic': topic,
    'payload': payload,
    'retained': retained,
    'at': at.toUtc().toIso8601String(),
    'count': count,
  };
}

/// One broker's connection, with what it listens on.
class _Link {
  _Link(this.broker);

  final MqttBroker broker;
  Future<MqttServerClient>? client;
  MqttServerClient? ready;
  String? error;
  final subscribed = <String>{};
  var browsing = false;
  final tree = <String, _TopicValue>{};
  var _eventsThisSecond = 0;
  var _second = 0;

  bool takeEvent(DateTime now) {
    final second = now.millisecondsSinceEpoch ~/ 1000;
    if (second != _second) {
      _second = second;
      _eventsThisSecond = 0;
    }
    return ++_eventsThisSecond <= mqttBrowseEventsPerSecond;
  }
}

/// The home's MQTT brokers: kept in `home.json` under `mqttBrokers`, the
/// passwords in the secret store. Message triggers listen on the topics
/// the running automations name, publish steps send through them, and the
/// topic browser watches every topic of one broker while it is open.
///
/// A device driven over MQTT keeps its own broker settings (its host and
/// `username`); these are for automations and the browser.
///
/// - `mqtt.broker.list`, `mqtt.broker.save`, `mqtt.broker.password`,
///   `mqtt.broker.remove`
/// - `mqtt.browse.start`, `mqtt.browse.stop`, `mqtt.browse.tree`, and the
///   event `mqtt.message` while browsing
/// - `mqtt.publish`, `mqtt.retained.clear`
class MqttBrokers {
  MqttBrokers(this._core, this._file, {Random? random})
    : _random = random ?? Random.secure();

  final EngineCore _core;
  final HomeFile _file;
  final Random _random;

  static const _key = 'mqttBrokers';
  static const _defaultKey = 'mqttDefaultBroker';

  final _brokers = <String, MqttBroker>{};
  String? _default;
  final _links = <String, _Link>{};
  var _closed = false;
  Timer? _retry;

  /// How long after a broker did not answer it is tried again, while an
  /// automation or the browser wants it.
  static const retryAfter = Duration(seconds: 30);

  /// The broker ids, for checking the rules that name them.
  Set<String> get ids => _brokers.keys.toSet();

  Map<String, CommandHandler> get commands => {
    'mqtt.broker.list': list,
    'mqtt.broker.save': save,
    'mqtt.broker.password': password,
    'mqtt.broker.remove': remove,
    'mqtt.browse.start': browseStart,
    'mqtt.browse.stop': browseStop,
    'mqtt.browse.tree': browseTree,
    'mqtt.publish': publishCommand,
    'mqtt.retained.clear': clearRetained,
  };

  /// Reads the brokers, before the automations are checked or loaded.
  Future<void> load() async {
    final json = await _file.read();
    final saved = json[_key];
    if (saved is List) {
      for (final b in saved) {
        if (b is! Map) continue;
        try {
          final broker = MqttBroker.parse(Map<String, Object?>.from(b));
          _brokers[broker.id] = broker;
        } on ApiError {
          // A damaged entry is left out; the rest still work.
        }
      }
    }
    final chosen = json[_defaultKey];
    _default = chosen is String && _brokers.containsKey(chosen)
        ? chosen
        : _brokers.keys.firstOrNull;
    _core.flows.defaultMqttBroker = _default;
  }

  /// Sends the automations' messages through the brokers and listens on
  /// their topics, once the automations are loaded.
  Future<void> open() async {
    final flows = _core.flows;
    flows
      ..defaultMqttBroker = _default
      ..mqttPublisher = publish
      ..onTriggersChanged = () => _core.track(sync());
    await sync();
  }

  Future<void> _save() => _file.update({
    _key: [for (final b in _brokers.values) b.toJson()],
    _defaultKey: _default,
  });

  Future<Map<String, Object?>> _row(MqttBroker b) async => {
    ...b.toJson(),
    'hasPassword': await _core.secrets.read(mqttBrokerSecretKey(b.id)) != null,
    'isDefault': b.id == _default,
    'connected': _links[b.id]?.ready != null,
    'problem': ?_links[b.id]?.error,
  };

  Future<Map<String, Object?>> list(Map<String, Object?> _) async => {
    'brokers': [for (final b in _brokers.values) await _row(b)],
  };

  /// `{id?, name, host, port?, username?, tls?, isDefault?}`. Saving with
  /// an id that exists changes that broker and reconnects it.
  Future<Map<String, Object?>> save(Map<String, Object?> args) async {
    final given = optStringArg(args, 'id');
    var broker = MqttBroker.parse(args, id: given);
    if (given == null) {
      var id = broker.id;
      for (var n = 2; _brokers.containsKey(id); n++) {
        id = '${broker.id}_$n';
      }
      broker = MqttBroker.parse(args, id: id);
    }
    _brokers[broker.id] = broker;
    if (args['isDefault'] == true || _default == null) _default = broker.id;
    _core.flows.defaultMqttBroker = _default;
    await _save();
    await _drop(broker.id);
    await sync();
    _changed();
    return {'broker': await _row(broker)};
  }

  /// `{id, password}`: the broker's password, kept in the secret store. An
  /// empty one removes it.
  Future<Map<String, Object?>> password(Map<String, Object?> args) async {
    final broker = _broker(args);
    final secret = args['password'];
    if (secret is! String) throw ApiError('invalid', 'password must be text');
    final key = mqttBrokerSecretKey(broker.id);
    if (secret.isEmpty) {
      await _core.secrets.delete(key);
    } else {
      await _core.secrets.write(key, secret);
    }
    await _drop(broker.id);
    await sync();
    return {'id': broker.id, 'hasPassword': secret.isNotEmpty};
  }

  Future<Map<String, Object?>> remove(Map<String, Object?> args) async {
    final broker = _broker(args);
    _brokers.remove(broker.id);
    await _drop(broker.id);
    await _core.secrets.delete(mqttBrokerSecretKey(broker.id));
    if (_default == broker.id) _default = _brokers.keys.firstOrNull;
    _core.flows.defaultMqttBroker = _default;
    await _save();
    await sync();
    _changed();
    return {'removed': broker.id};
  }

  void _changed() => _core.emit({'event': 'mqtt.brokersChanged'});

  MqttBroker _broker(Map<String, Object?> args) {
    final id =
        optStringArg(args, 'broker') ?? optStringArg(args, 'id') ?? _default;
    if (id == null) {
      throw ApiError('not_found', 'Add a broker first');
    }
    return _brokers[id] ??
        (throw ApiError('not_found', 'There is no broker $id'));
  }

  /// `{broker?}`: watches every topic of the broker until
  /// `mqtt.browse.stop`, and answers once it is connected or could not be.
  Future<Map<String, Object?>> browseStart(Map<String, Object?> args) async {
    final broker = _broker(args);
    final link = _links.putIfAbsent(broker.id, () => _Link(broker));
    link.browsing = true;
    await sync();
    try {
      await link.client?.timeout(const Duration(seconds: 6));
    } catch (_) {
      // The reply says so.
    }
    return {
      'broker': broker.id,
      'connected': link.ready != null,
      'problem': ?link.error,
    };
  }

  Future<Map<String, Object?>> browseStop(Map<String, Object?> args) async {
    final broker = _broker(args);
    final link = _links[broker.id];
    if (link != null) {
      link.browsing = false;
      link.tree.clear();
    }
    await sync();
    return {'broker': broker.id, 'browsing': false};
  }

  /// `{broker?, prefix?}`: the topics seen while browsing, in topic order.
  Future<Map<String, Object?>> browseTree(Map<String, Object?> args) async {
    final broker = _broker(args);
    final prefix = optStringArg(args, 'prefix') ?? '';
    final link = _links[broker.id];
    final topics = [
      for (final e
          in link?.tree.entries ?? const <MapEntry<String, _TopicValue>>[])
        if (e.key.startsWith(prefix)) e.value.toJson(e.key),
    ]..sort((a, b) => '${a['topic']}'.compareTo('${b['topic']}'));
    return {
      'broker': broker.id,
      'browsing': link?.browsing ?? false,
      'connected': link?.ready != null,
      'problem': ?link?.error,
      'topics': topics,
    };
  }

  /// `{broker?, topic, payload?, retain?, qos?}`.
  Future<Map<String, Object?>> publishCommand(Map<String, Object?> args) async {
    final broker = _broker(args);
    final topic = args['topic'];
    if (mqttTopicProblem(topic) case final why?) {
      throw ApiError('invalid', 'topic $why');
    }
    final qos = optIntArg(args, 'qos') ?? 1;
    if (qos < 0 || qos > 2) throw ApiError('invalid', 'qos must be 0, 1 or 2');
    final raw = args['payload'];
    final text = raw == null
        ? ''
        : raw is String
        ? raw
        : jsonEncode(raw);
    await publish(
      broker: broker.id,
      topic: topic as String,
      payload: text,
      retain: args['retain'] == true,
      qos: qos,
    );
    return {'broker': broker.id, 'topic': topic, 'published': true};
  }

  /// `{broker?, topic}`: removes the message the broker keeps on [topic],
  /// by sending it an empty retained message.
  Future<Map<String, Object?>> clearRetained(Map<String, Object?> args) async {
    final broker = _broker(args);
    final topic = args['topic'];
    if (mqttTopicProblem(topic) case final why?) {
      throw ApiError('invalid', 'topic $why');
    }
    await publish(
      broker: broker.id,
      topic: topic as String,
      payload: '',
      retain: true,
    );
    _links[broker.id]?.tree.remove(topic);
    return {'broker': broker.id, 'topic': topic, 'cleared': true};
  }

  /// Sends one message. Connects first when nothing is connected to that
  /// broker yet. A publish step names [broker] or the default broker.
  Future<void> publish({
    String? broker,
    required String topic,
    required String payload,
    bool retain = false,
    int qos = 1,
    String? flowId,
  }) async {
    final b =
        _brokers[broker ?? _default] ??
        (throw StateError(
          broker == null
              ? 'add a broker first: nothing to send messages on'
              : 'there is no broker $broker',
        ));
    final link = _links.putIfAbsent(b.id, () => _Link(b));
    final client = await _connected(link);
    final bytes = utf8.encode(payload);
    _core.tap?.record(
      CapturedPacket(
        transport: 'mqtt',
        direction: PacketDirection.outgoing,
        remote: '${b.host} $topic',
        bytes: Uint8List.fromList(bytes),
      ),
    );
    try {
      client.publishMessage(
        topic,
        _qos(qos),
        MqttClientPayloadBuilder().addUTF8String(payload).payload!,
        retain: retain,
      );
    } on ConnectionException {
      throw StateError('the broker ${b.name} is not connected right now');
    } on NoConnectionException {
      throw StateError('the broker ${b.name} is not connected right now');
    }
  }

  static MqttQos _qos(int qos) => switch (qos) {
    0 => MqttQos.atMostOnce,
    2 => MqttQos.exactlyOnce,
    _ => MqttQos.atLeastOnce,
  };

  /// Listens on what each broker is wanted for: the running automations'
  /// topics, and every topic while it is browsed. A broker wanted for
  /// nothing is disconnected.
  Future<void> sync() async {
    if (_closed) return;
    _retry?.cancel();
    _retry = null;
    var failed = false;
    final filters = _core.flows.mqttFilters;
    for (final b in _brokers.values) {
      final wanted = {
        ...?filters[b.id],
        if (b.id == _default) ...?filters[null],
      };
      final link = _links[b.id];
      if (link?.browsing ?? false) wanted.add('#');
      if (wanted.isEmpty) {
        if (link != null && link.ready != null) await _drop(b.id);
        continue;
      }
      final l = _links.putIfAbsent(b.id, () => _Link(b));
      try {
        final client = await _connected(l);
        for (final f in wanted.difference(l.subscribed)) {
          client.subscribe(f, MqttQos.atLeastOnce);
        }
        for (final f in l.subscribed.difference(wanted)) {
          client.unsubscribe(f);
        }
        l.subscribed
          ..clear()
          ..addAll(wanted);
      } catch (_) {
        // Said by the link's problem, and tried again soon.
        failed = true;
      }
    }
    for (final id in _links.keys.toList()) {
      if (!_brokers.containsKey(id)) await _drop(id);
    }
    if (failed && !_closed) {
      _retry = Timer(retryAfter, () => _core.track(sync()));
    }
  }

  Future<MqttServerClient> _connected(_Link link) {
    final existing = link.client;
    if (existing != null) return existing;
    final connecting = _connect(link);
    link.client = connecting;
    connecting.then<void>(
      (c) {
        link
          ..ready = c
          ..error = null;
      },
      onError: (Object e) {
        if (identical(link.client, connecting)) link.client = null;
        link.error = '$e'.replaceFirst('Bad state: ', '');
      },
    );
    return connecting;
  }

  Future<MqttServerClient> _connect(_Link link) async {
    final b = link.broker;
    final id = 'omniflow_${_random.nextInt(1 << 32).toRadixString(16)}';
    final client = MqttServerClient.withPort(b.host, id, b.port)
      ..logging(on: false)
      ..setProtocolV311()
      ..keepAlivePeriod = 30
      ..connectTimeoutPeriod = 3000
      ..autoReconnect = true
      ..resubscribeOnAutoReconnect = true
      ..secure = b.tls;
    final password = b.username == null
        ? null
        : await _core.secrets.read(mqttBrokerSecretKey(b.id));
    try {
      await client.connect(b.username, password);
    } on Exception {
      // Told below from the connection status.
    }
    final status = client.connectionStatus;
    if (status?.state != MqttConnectionState.connected) {
      client.disconnect();
      final code = status?.returnCode;
      if (code == MqttConnectReturnCode.notAuthorized ||
          code == MqttConnectReturnCode.badUsernameOrPassword) {
        throw StateError(
          '${b.name} turned the user name or password down. Check them in '
          'the broker\'s settings',
        );
      }
      throw StateError(
        '${b.name} did not answer at ${b.host}:${b.port}. Check the address '
        'and that it is on',
      );
    }
    client.updates?.listen((messages) {
      for (final m in messages) {
        final message = m.payload;
        if (message is! MqttPublishMessage) continue;
        final bytes = Uint8List.fromList(message.payload.message);
        _core.tap?.record(
          CapturedPacket(
            transport: 'mqtt',
            direction: PacketDirection.incoming,
            remote: '${b.host} ${m.topic}',
            bytes: bytes,
          ),
        );
        _received(
          link,
          m.topic,
          utf8.decode(bytes, allowMalformed: true),
          retained: message.header?.retain ?? false,
        );
      }
    });
    return client;
  }

  void _received(
    _Link link,
    String topic,
    String text, {
    required bool retained,
  }) {
    // A retained message arrives because the subscription is new, not
    // because something happened, so it starts no automation.
    if (!retained) {
      _core.flows.mqttMessage(
        broker: link.broker.id,
        topic: topic,
        text: text,
        retained: retained,
      );
    }
    if (!link.browsing) return;
    final now = DateTime.now();
    final shown = text.length > mqttBrowsePayloadMax
        ? text.substring(0, mqttBrowsePayloadMax)
        : text;
    // An empty message is how a kept one is cleared, and brokers pass it
    // on as a plain message, so it takes the topic out of the tree.
    if (text.isEmpty) {
      link.tree.remove(topic);
    } else if (link.tree[topic] case final seen?) {
      seen
        ..payload = shown
        ..retained = retained
        ..at = now
        ..count += 1;
    } else if (link.tree.length < mqttBrowseTopicsMax) {
      link.tree[topic] = _TopicValue(shown, retained, now);
    }
    if (link.takeEvent(now)) {
      _core.emit({
        'event': 'mqtt.message',
        'broker': link.broker.id,
        'topic': topic,
        'payload': shown,
        'retained': retained,
        'at': now.toUtc().toIso8601String(),
      });
    }
  }

  Future<void> _drop(String id) async {
    final link = _links[id];
    if (link == null) return;
    final browsing = link.browsing;
    _links.remove(id);
    try {
      (await link.client)?.disconnect();
    } catch (_) {
      // It never connected.
    }
    // A broker changed while browsed keeps being browsed.
    if (browsing && _brokers[id] != null) {
      _links[id] = _Link(_brokers[id]!)..browsing = true;
    }
  }

  /// What a backup keeps: the brokers, never their passwords.
  Map<String, Object?> backupJson() => {
    'brokers': [for (final b in _brokers.values) b.toJson()],
    'default': ?_default,
  };

  /// Puts back the brokers a backup keeps. A broker this home already has
  /// stays as it is; its password, which a backup never holds, is asked for
  /// again.
  Future<void> restore(Object? json) async {
    if (json is! Map) return;
    var added = false;
    for (final b in json['brokers'] as List? ?? const []) {
      if (b is! Map) continue;
      try {
        final broker = MqttBroker.parse(Map<String, Object?>.from(b));
        if (_brokers.containsKey(broker.id)) continue;
        _brokers[broker.id] = broker;
        added = true;
      } on ApiError {
        // A damaged entry is left out.
      }
    }
    final chosen = json['default'];
    if (_default == null && chosen is String && _brokers.containsKey(chosen)) {
      _default = chosen;
    }
    _default ??= _brokers.keys.firstOrNull;
    _core.flows.defaultMqttBroker = _default;
    if (!added) return;
    await _save();
    _changed();
  }

  Future<void> close() async {
    _closed = true;
    _retry?.cancel();
    for (final id in _links.keys.toList()) {
      final link = _links.remove(id)!;
      try {
        (await link.client)?.disconnect();
      } catch (_) {
        // It never connected.
      }
    }
  }
}
