import '../../../api/engine_calls.dart' show Json;

/// The calls the media library makes beyond `MediaCalls`: linking a Plex
/// server to the user's Plex account. The engine owns the flow, and the
/// app only shows the link and asks whether it is done.
abstract final class LibraryCalls {
  static const plexLinkStart = 'plex.link.start';
  static const plexLinkFinish = 'plex.link.finish';

  static Json idArgs(String id) => {'id': id};

  /// The error type of a failed call, such as `needs_user`.
  static String? errorType(Json result) {
    final error = result['error'];
    return error is Map ? error['type'] as String? : null;
  }
}

/// `plex.link.start`: the sign-in link to open and its code.
class PlexLinkView {
  const PlexLinkView(this.json);

  final Json json;

  String get code => '${json['code'] ?? ''}';
  Uri? get link => Uri.tryParse('${json['linkUrl'] ?? ''}');
  DateTime? get expires => DateTime.tryParse('${json['expires'] ?? ''}');
}
