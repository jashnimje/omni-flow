import 'dart:convert';

import 'engine_calls.dart' show ApiFailure, Json, Reply;
import 'engine_client.dart';

/// A file someone shared: an automation or a template, as the engine's
/// `automation.export` and `automation.template.export` write it.
enum SharedKind { automation, template, unknown }

/// A thing a shared automation names that this home lacks, from
/// `automation.import {check: true}`.
class MissingThing {
  const MissingThing(this.id, {this.name, this.kind});

  factory MissingThing.fromJson(Json json) => MissingThing(
    '${json['id']}',
    name: json['name'] as String?,
    kind: json['kind'] as String?,
  );

  final String id;
  final String? name;
  final String? kind;

  /// The name the other home gave it, or its id.
  String get called => name ?? id;
}

/// What an automation file would add, before anything is saved.
class ImportCheck {
  const ImportCheck({
    required this.form,
    required this.name,
    this.missing = const [],
  });

  factory ImportCheck.fromJson(Json json) => ImportCheck(
    form: '${json['form'] ?? 'rule'}',
    name: '${json['name'] ?? ''}',
    missing: [
      for (final m in (json['missing'] as List? ?? const []))
        if (m is Map) MissingThing.fromJson(Map<String, Object?>.from(m)),
    ],
  );

  final String form;
  final String name;
  final List<MissingThing> missing;
}

/// A broker an MQTT trigger or step can name, from `mqtt.broker.list`.
class BrokerChoice {
  const BrokerChoice(this.id, this.name, {this.isDefault = false});

  final String id;
  final String name;
  final bool isDefault;
}

/// A webhook a trigger can name, from `webhook.list`. Never its token.
class WebhookChoice {
  const WebhookChoice(this.id, this.name);

  final String id;
  final String name;
}

/// The calls that share one automation or a template as a file, read one
/// back, save a rule as a template, and list the brokers and webhooks the
/// editor's message and webhook parts name. Each follows the engine's
/// handler of the same name.
abstract final class ShareCalls {
  static const export = 'automation.export';
  static const import = 'automation.import';
  static const templateSave = 'automation.template.save';
  static const templateRemove = 'automation.template.remove';
  static const templateExport = 'automation.template.export';
  static const templateImport = 'automation.template.import';
  static const brokerList = 'mqtt.broker.list';
  static const webhookList = 'webhook.list';

  /// What the engine writes in a file's `kind`.
  static const automationKind = 'omniflow.automation';
  static const templateKind = 'omniflow.template';

  /// What [text] says it is, read without the engine, so the import page
  /// knows which import to send.
  static SharedKind kindOf(String text) {
    try {
      final json = jsonDecode(text);
      if (json is Map) {
        return switch (json['kind']) {
          automationKind => SharedKind.automation,
          templateKind => SharedKind.template,
          _ => SharedKind.unknown,
        };
      }
    } on FormatException {
      // Not a file of ours.
    }
    return SharedKind.unknown;
  }
}

/// [ShareCalls] over one engine connection.
class ShareApi {
  const ShareApi(this._client);

  final EngineClient _client;

  Future<Reply<T>> _call<T>(
    String command,
    Json args,
    T Function(Json result) read,
  ) async {
    Json result;
    try {
      result = await _client.call(command, args);
    } on Object {
      return const Reply.failed(ApiFailure.unreachable);
    }
    if (result['ok'] != true) return Reply.failed(ApiFailure.of(result));
    return Reply.ok(read(result));
  }

  /// The automation [id] as `(fileName, text)`.
  Future<Reply<({String fileName, String text})>> export(String id) => _call(
    ShareCalls.export,
    {'id': id},
    (r) => (fileName: '${r['fileName']}', text: '${r['text']}'),
  );

  /// The saved template [id] as `(fileName, text)`.
  Future<Reply<({String fileName, String text})>> exportTemplate(String id) =>
      _call(ShareCalls.templateExport, {
        'id': id,
      }, (r) => (fileName: '${r['fileName']}', text: '${r['text']}'));

  /// What the file [text] would add, saving nothing.
  Future<Reply<ImportCheck>> check(String text) => _call(ShareCalls.import, {
    'text': text,
    'check': true,
  }, ImportCheck.fromJson);

  /// Adds the automation of [text], with [things] pointing its things at
  /// this home's. The reply is `automation.save`'s, with `waitsForApproval`.
  Future<Reply<Json>> import(String text, {Map<String, String>? things}) =>
      _call(ShareCalls.import, {
        'text': text,
        if (things != null && things.isNotEmpty) 'things': things,
      }, (r) => r);

  /// Adds the template of [text]. The reply is the template.
  Future<Reply<Json>> importTemplate(String text) => _call(
    ShareCalls.templateImport,
    {'text': text},
    (r) => Map<String, Object?>.from(r['template'] as Map? ?? const {}),
  );

  /// Saves the rule [id] as a template called [name].
  Future<Reply<Json>> saveTemplate(String id, {String? name}) => _call(
    ShareCalls.templateSave,
    {'id': id, 'name': ?name},
    (r) => Map<String, Object?>.from(r['template'] as Map? ?? const {}),
  );

  Future<Reply<void>> removeTemplate(String id) =>
      _call(ShareCalls.templateRemove, {'id': id}, (_) {});

  Future<Reply<List<BrokerChoice>>> brokers() => _call(
    ShareCalls.brokerList,
    const {},
    (r) => [
      for (final b in (r['brokers'] as List? ?? const []))
        if (b is Map && b['id'] is String)
          BrokerChoice(
            b['id'] as String,
            '${b['name'] ?? b['host'] ?? b['id']}',
            isDefault: b['isDefault'] == true,
          ),
    ],
  );

  Future<Reply<List<WebhookChoice>>> webhooks() => _call(
    ShareCalls.webhookList,
    const {},
    (r) => [
      for (final w in (r['webhooks'] as List? ?? const []))
        if (w is Map && w['id'] is String)
          WebhookChoice(w['id'] as String, '${w['name'] ?? w['id']}'),
    ],
  );
}
