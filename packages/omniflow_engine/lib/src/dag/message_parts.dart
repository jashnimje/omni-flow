import 'dart:convert';

import '../manifest/validation.dart';
import 'conditions.dart' show valuesEqual;

/// The rule parts that come from or go to other services: a message on a
/// broker topic (`mqtt_message` trigger, `mqtt_publish` step) and a call
/// to one of the hub's webhooks (`webhook` trigger).

/// A broker or webhook id: lower snake case.
final partIdPattern = RegExp(r'^[a-z][a-z0-9_]{0,39}$');

/// A dotted path into a message, `state.temp` or `items.0.name`.
final messagePathPattern = RegExp(r'^[A-Za-z0-9_]+(\.[A-Za-z0-9_]+)*$');

/// The longest topic a rule names.
const mqttTopicMax = 256;

/// Why [topic] is not a topic filter a trigger can listen on, or null. `+`
/// stands for one level and `#`, last, for the rest.
String? mqttFilterProblem(Object? topic) {
  if (topic is! String || topic.isEmpty) {
    return 'must be a topic, like home/+/temp';
  }
  if (topic.length > mqttTopicMax) {
    return 'must be at most $mqttTopicMax characters';
  }
  if (topic.contains('\u0000')) return 'must not hold a null character';
  final levels = topic.split('/');
  for (var i = 0; i < levels.length; i++) {
    final l = levels[i];
    if (l == '#' && i != levels.length - 1) return '# goes only at the end';
    if (l != '#' && l.contains('#')) return '# must be a level on its own';
    if (l != '+' && l.contains('+')) return '+ must be a level on its own';
  }
  return null;
}

/// Why [topic] is not a topic a message can be sent on, or null: a filter
/// with no `+` or `#`.
String? mqttTopicProblem(Object? topic) {
  final problem = mqttFilterProblem(topic);
  if (problem != null) return problem;
  final t = topic as String;
  if (t.contains('+') || t.contains('#')) {
    return 'a message goes to one topic, so no + or #';
  }
  return null;
}

/// MQTT topic filter matching: `+` is one level, `#` the rest.
bool mqttTopicMatches(String filter, String topic) {
  final f = filter.split('/');
  final t = topic.split('/');
  for (var i = 0; i < f.length; i++) {
    if (f[i] == '#') return true;
    if (i >= t.length) return false;
    if (f[i] != '+' && f[i] != t[i]) return false;
  }
  return f.length == t.length;
}

/// [text] as JSON when it parses, else the text itself.
Object? decodedPayload(String text) {
  try {
    return jsonDecode(text);
  } on FormatException {
    return text;
  }
}

/// The value at the dotted [path] of [from], or null.
Object? valueAtPath(Object? from, String path) {
  Object? at = from;
  for (final part in path.split('.')) {
    if (at is Map) {
      at = at[part];
    } else if (at is List) {
      final i = int.tryParse(part);
      if (i == null || i < 0 || i >= at.length) return null;
      at = at[i];
    } else {
      return null;
    }
  }
  return at;
}

/// The run message an `mqtt_message` trigger with config [c] starts with,
/// for [text] arriving on [topic] of [broker], or null when it does not
/// fire. [defaultBroker] is the broker a trigger naming none listens on.
Map<String, Object?>? mqttTriggerMessage(
  Map<String, Object?> c, {
  required String broker,
  required String? defaultBroker,
  required String topic,
  required String text,
  bool retained = false,
}) {
  if ((c['broker'] ?? defaultBroker) != broker) return null;
  final filter = c['topic'];
  if (filter is! String || !mqttTopicMatches(filter, topic)) return null;
  if (c['payload'] is String && c['payload'] != text) return null;
  final payload = decodedPayload(text);
  final path = c['path'];
  Object? value;
  if (path is String) {
    value = valueAtPath(payload, path);
    if (c.containsKey('value')) {
      if (!valuesEqual(value, c['value'])) return null;
    } else if (value == null) {
      return null;
    }
  }
  return {
    'topic': topic,
    'payload': payload,
    'broker': broker,
    'retained': retained,
    if (path is String) 'value': value,
  };
}

/// Checks the config of an `mqtt_message` trigger.
void checkMqttTrigger(
  Map<String, Object?> c,
  String p,
  IssueCollector i,
  Set<String>? brokers,
) {
  if (mqttFilterProblem(c['topic']) case final why?) i.add('$p.topic', why);
  _broker(c, p, i, brokers);
  if (c['payload'] != null && c['payload'] is! String) {
    i.add('$p.payload', 'must be the exact text of the message');
  }
  final path = c['path'];
  if (path != null && (path is! String || !messagePathPattern.hasMatch(path))) {
    i.add('$p.path', 'must be a dotted path like state.temp');
  }
  if (c.containsKey('value') && path == null) {
    i.add('$p.value', 'needs a path to compare');
  }
}

/// Checks the config of an `mqtt_publish` step.
void checkMqttPublish(
  Map<String, Object?> c,
  String p,
  IssueCollector i,
  Set<String>? brokers,
) {
  if (mqttTopicProblem(c['topic']) case final why?) i.add('$p.topic', why);
  _broker(c, p, i, brokers);
  if (c['retain'] != null && c['retain'] is! bool) {
    i.add('$p.retain', 'must be true or false');
  }
  final qos = c['qos'];
  if (qos != null && (qos is! int || qos < 0 || qos > 2)) {
    i.add('$p.qos', 'must be 0, 1 or 2');
  }
}

void _broker(
  Map<String, Object?> c,
  String p,
  IssueCollector i,
  Set<String>? brokers,
) {
  final broker = c['broker'];
  if (broker != null &&
      (broker is! String || !partIdPattern.hasMatch(broker))) {
    i.add('$p.broker', 'must be a broker id');
    return;
  }
  if (brokers == null) return;
  if (brokers.isEmpty) {
    i.add(p, 'add a broker first, in Settings or with omni mqtt broker add');
  } else if (broker != null && !brokers.contains(broker)) {
    i.add('$p.broker', 'there is no broker $broker');
  }
}

/// Checks the config of a `webhook` trigger.
void checkWebhookTrigger(
  Map<String, Object?> c,
  String p,
  IssueCollector i,
  Set<String>? webhooks,
) {
  final id = c['webhook'];
  if (id is! String || !partIdPattern.hasMatch(id)) {
    i.add('$p.webhook', 'must be a webhook id');
    return;
  }
  if (webhooks != null && !webhooks.contains(id)) {
    i.add(
      '$p.webhook',
      'there is no webhook $id: make one on the hub with omni webhook add',
    );
  }
}
