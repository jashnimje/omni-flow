import 'engine_calls.dart' show Json;

/// Every `media.*` and `cast.*` call the now playing card, the cast sheet
/// and the media library make, with the fields read back from their
/// results. When the engine's shape changes, the change is made here and
/// nowhere else.
abstract final class MediaCalls {
  static const state = 'media.state';
  static const control = 'media.control';
  static const volume = 'media.volume';
  static const browse = 'media.browse';
  static const play = 'media.play';
  static const players = 'media.players';
  static const castTargets = 'cast.targets';
  static const cast = 'cast.play';
  static const castStop = 'cast.stop';

  /// Casting a file waits for the TV to fetch the start of it.
  static const longRunning = {cast};

  /// [player] names one of a media server's players.
  static Json idArgs(String id, {String? player}) => {
    'id': id,
    'player': ?player,
  };

  static Json controlArgs(
    String id,
    String action, {
    int? positionMs,
    String? player,
  }) => {
    'id': id,
    'action': action,
    'positionMs': ?positionMs,
    'player': ?player,
  };

  static Json volumeArgs(
    String id, {
    int? level,
    bool? muted,
    String? player,
  }) => {'id': id, 'level': ?level, 'muted': ?muted, 'player': ?player};

  static Json browseArgs(String id, {String? parent, String? query}) => {
    'id': id,
    'parent': ?parent,
    'query': ?query,
  };

  static Json playArgs(String id, String item, {String? player}) => {
    'id': id,
    'item': item,
    'player': ?player,
  };

  /// A link, or a file on this phone at [path], which the engine serves to
  /// that device alone while it plays.
  static Json castArgs(
    String id, {
    String? url,
    String? path,
    required String mime,
    String? title,
  }) => {'id': id, 'url': ?url, 'path': ?path, 'mime': mime, 'title': ?title};

  static List<CastTargetView> targetsOf(Json result) => [
    for (final t in result['targets'] as List? ?? const [])
      if (t is Map) CastTargetView(Map<String, Object?>.from(t)),
  ];

  static List<MediaItemView> itemsOf(Json result) => [
    for (final i in result['items'] as List? ?? const [])
      if (i is Map) MediaItemView(Map<String, Object?>.from(i)),
  ];

  static List<MediaPlayerView> playersOf(Json result) => [
    for (final p in result['players'] as List? ?? const [])
      if (p is Map) MediaPlayerView(Map<String, Object?>.from(p)),
  ];
}

/// `media.state`: what plays and which controls work.
class MediaStateView {
  const MediaStateView(this.json);

  final Json json;

  Set<String> get features => {
    for (final f in json['features'] as List? ?? const []) '$f',
  };

  bool can(String feature) => features.contains(feature);

  String get backend => '${json['backend'] ?? ''}';

  NowPlayingView get nowPlaying => NowPlayingView(
    Map<String, Object?>.from(json['nowPlaying'] as Map? ?? const {}),
  );
}

class NowPlayingView {
  const NowPlayingView(this.json);

  final Json json;

  String get state => '${json['state'] ?? 'idle'}';
  bool get playing => state == 'playing';
  String? get title => json['title'] as String?;
  String? get artist => json['artist'] as String?;
  String? get album => json['album'] as String?;
  String? get artUrl => json['artUrl'] as String?;
  String? get app => json['app'] as String?;
  int? get positionMs => (json['positionMs'] as num?)?.round();
  int? get durationMs => (json['durationMs'] as num?)?.round();
  int? get volume => (json['volume'] as num?)?.round();
  bool? get muted => json['muted'] as bool?;
}

class CastTargetView {
  const CastTargetView(this.json);

  final Json json;

  String get id => '${json['id']}';
  String get name => '${json['name'] ?? json['id']}';
  String get backend => '${json['backend'] ?? ''}';
}

class MediaItemView {
  const MediaItemView(this.json);

  final Json json;

  String get id => '${json['id']}';
  String get title => '${json['title'] ?? ''}';
  String get kind => '${json['kind'] ?? 'item'}';
  String? get subtitle => json['subtitle'] as String?;
  String? get artUrl => json['artUrl'] as String?;
  bool get playable => json['playable'] == true;
  bool get browsable => json['browsable'] == true;
  int? get durationMs => (json['durationMs'] as num?)?.round();
}

class MediaPlayerView {
  const MediaPlayerView(this.json);

  final Json json;

  String get id => '${json['id']}';
  String get name => '${json['name'] ?? json['id']}';
  String? get product => json['product'] as String?;
  String? get state => json['state'] as String?;
}
