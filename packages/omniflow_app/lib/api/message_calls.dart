import 'engine_calls.dart' show Json;

/// Every call the message broker pages make, with the fields read back.
/// Each follows the engine's handler of the same name.
abstract final class MqttCalls {
  static const brokerList = 'mqtt.broker.list';
  static const brokerSave = 'mqtt.broker.save';
  static const brokerPassword = 'mqtt.broker.password';
  static const brokerRemove = 'mqtt.broker.remove';
  static const browseStart = 'mqtt.browse.start';
  static const browseStop = 'mqtt.browse.stop';
  static const browseTree = 'mqtt.browse.tree';
  static const publish = 'mqtt.publish';
  static const retainedClear = 'mqtt.retained.clear';

  /// A message on a browsed broker: `{broker, topic, payload, retained, at}`.
  static const message = 'mqtt.message';

  /// A broker was added, changed or removed.
  static const brokersChanged = 'mqtt.brokersChanged';
}

/// Every call the webhooks page makes.
abstract final class WebhookCalls {
  static const list = 'webhook.list';
  static const create = 'webhook.create';
  static const rotate = 'webhook.rotate';
  static const remove = 'webhook.remove';

  /// A webhook or the address the hub listens on changed.
  static const changed = 'webhook.changed';
}

/// One broker, as `mqtt.broker.list` gives it.
class BrokerView {
  const BrokerView(this.json);

  final Json json;

  String get id => '${json['id']}';
  String get name => '${json['name'] ?? id}';
  String get host => '${json['host'] ?? ''}';
  int get port => (json['port'] as num?)?.toInt() ?? 1883;
  String? get username => json['username'] as String?;
  bool get tls => json['tls'] == true;
  bool get hasPassword => json['hasPassword'] == true;
  bool get isDefault => json['isDefault'] == true;
  bool get connected => json['connected'] == true;
  String? get problem => json['problem'] as String?;

  /// "192.168.1.20, port 1883" in words.
  String get address => '$host, port $port${tls ? ', encrypted' : ''}';
}

/// What the browser last saw on one topic.
class TopicView {
  const TopicView(this.json);

  final Json json;

  String get topic => '${json['topic']}';
  String get payload => '${json['payload'] ?? ''}';
  bool get retained => json['retained'] == true;
  int get count => (json['count'] as num?)?.toInt() ?? 1;
  DateTime? get at => DateTime.tryParse('${json['at']}')?.toLocal();
}

/// One webhook, as `webhook.list` gives it. The token is never in a list.
class WebhookView {
  const WebhookView(this.json);

  final Json json;

  String get id => '${json['id']}';
  String get name => '${json['name'] ?? id}';
  String get url => '${json['url'] ?? ''}';
  DateTime? get lastAt => DateTime.tryParse('${json['lastAt']}')?.toLocal();
}
