import 'engine_calls.dart' show Json;

/// Every `sonos.*` call the Sonos page makes, with the fields read back
/// from their results.
abstract final class SonosCalls {
  static const groups = 'sonos.groups';
  static const join = 'sonos.join';
  static const leave = 'sonos.leave';
  static const announce = 'sonos.announce';

  /// An announcement waits for its clip to finish and what played before
  /// to come back.
  static const longRunning = {announce};

  static Json idArgs(String id) => {'id': id};

  static Json joinArgs(String id, String to) => {'id': id, 'to': to};

  /// One of [path] (a file on this phone), [url] or [speech] (typed words).
  static Json announceArgs(
    String id, {
    String? path,
    String? url,
    String? speech,
    int? volume,
  }) => {
    'id': id,
    'path': ?path,
    'url': ?url,
    'speech': ?speech,
    'volume': ?volume,
  };

  static SonosGroupsView groupsOf(Json result) => SonosGroupsView(result);
}

/// `sonos.groups`: every group, and which one the speaker is in.
class SonosGroupsView {
  const SonosGroupsView(this.json);

  final Json json;

  String? get groupId => json['group'] as String?;

  List<SonosGroupView> get groups => [
    for (final g in json['groups'] as List? ?? const [])
      if (g is Map) SonosGroupView(Map<String, Object?>.from(g)),
  ];

  /// The group the speaker is in.
  SonosGroupView? get mine => groups.where((g) => g.id == groupId).firstOrNull;
}

class SonosGroupView {
  const SonosGroupView(this.json);

  final Json json;

  String get id => '${json['id']}';
  String get name => '${json['name'] ?? ''}';

  List<SonosMemberView> get members => [
    for (final m in json['members'] as List? ?? const [])
      if (m is Map) SonosMemberView(Map<String, Object?>.from(m)),
  ];
}

class SonosMemberView {
  const SonosMemberView(this.json);

  final Json json;

  String get uuid => '${json['uuid']}';
  String get name => '${json['name'] ?? ''}';

  /// The OmniFlow thing this speaker is, when it is one.
  String? get thing => json['thing'] as String?;
  bool get coordinator => json['coordinator'] == true;
}
