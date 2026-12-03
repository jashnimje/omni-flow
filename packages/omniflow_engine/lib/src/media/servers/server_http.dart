import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../../storage/secret_store.dart';
import '../../transports/udp_transport.dart' show TransportTimeoutException;
import '../media_backend.dart';

/// The secret store key of the one id this engine gives itself to Plex and
/// Jellyfin. It is not a secret: it only tells the server which app is
/// calling, and kept so the server lists one OmniFlow, not one per start.
const mediaClientIdKey = 'media/clientId';

/// The largest reply read from a media server. A whole film library is far
/// smaller, and a bigger reply is a wrong address.
const _maxReplyBytes = 16 * 1024 * 1024;

final _controlChar = RegExp(r'[\x00-\x1f\x7f]');

/// The engine's client id, made once from 16 random bytes.
Future<String> mediaClientId(SecretStore store) async {
  final stored = await store.read(mediaClientIdKey);
  if (stored != null && stored.isNotEmpty) return stored;
  final random = Random.secure();
  final id = [
    for (var i = 0; i < 16; i++)
      random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
  await store.write(mediaClientIdKey, id);
  return id;
}

/// A secret that would break a header line cannot be sent.
String headerSafe(String secret, String what) {
  if (_controlChar.hasMatch(secret)) {
    throw MediaFailedException('the stored $what holds a control character');
  }
  return secret;
}

/// One reply from a media server.
class ServerReply {
  const ServerReply(this.status, this.text);

  final int status;

  /// The body, with every secret the request carried replaced by `***`.
  final String text;

  Object? get json {
    if (text.isEmpty) return null;
    try {
      return jsonDecode(text);
    } on FormatException {
      return null;
    }
  }

  Map<String, Object?> get object {
    final decoded = json;
    return decoded is Map ? Map<String, Object?>.from(decoded) : const {};
  }
}

/// Sends one request to a media server or plex.tv and returns its reply.
///
/// A request carrying a secret never follows a redirect, and a 401 or 403
/// is a [MediaFailedException] naming [secretName], never its value. A
/// server that does not answer in [timeout] is a
/// [TransportTimeoutException], and one that refuses the connection a
/// [SocketException], which the media commands report as a timeout.
Future<ServerReply> serverRequest(
  String method,
  Uri uri, {
  required String who,
  Map<String, String> headers = const {},
  Object? jsonBody,
  Iterable<String> secrets = const [],
  String? secretName,
  Duration timeout = const Duration(seconds: 6),
  bool okOnly = true,
}) async {
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final req = await client.openUrl(method, uri).timeout(timeout);
    req.followRedirects = false;
    headers.forEach(req.headers.set);
    if (jsonBody != null) {
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(jsonBody));
    }
    final res = await req.close().timeout(timeout);
    final bytes = <int>[];
    await for (final chunk in res.timeout(timeout)) {
      bytes.addAll(chunk);
      if (bytes.length > _maxReplyBytes) {
        throw MediaFailedException('$who sent a reply too large to read');
      }
    }
    final text = redactSecrets(
      utf8.decode(bytes, allowMalformed: true),
      secrets,
    );
    final status = res.statusCode;
    if (okOnly) checkStatus(status, text, who: who, secretName: secretName);
    return ServerReply(status, text);
  } on TimeoutException {
    throw TransportTimeoutException(
      'no reply from $who at ${uri.host}:${uri.port}',
    );
  } on HttpException catch (e) {
    throw MediaFailedException(
      '$who: the HTTP exchange failed: ${redactSecrets(e.message, secrets)}',
    );
  } finally {
    client.close(force: true);
  }
}

/// Throws [MediaFailedException] for any status but 2xx.
void checkStatus(
  int status,
  String text, {
  required String who,
  String? secretName,
}) {
  if (status >= 200 && status < 300) return;
  if (secretName != null && (status == 401 || status == 403)) {
    throw MediaFailedException(
      '$who refused its $secretName (HTTP $status). It is wrong or expired: '
      'store a new one',
    );
  }
  if (status >= 300 && status < 400) {
    throw MediaFailedException(
      '$who answered HTTP $status, a redirect, which OmniFlow does not '
      'follow with a key',
    );
  }
  final shown = text.length > 200 ? '${text.substring(0, 200)}...' : text;
  throw MediaFailedException(
    '$who answered HTTP $status${shown.trim().isEmpty ? '' : ': $shown'}',
  );
}

/// [text] with every form of each secret (as is, URL encoded, JSON
/// escaped) replaced by `***`.
String redactSecrets(String text, Iterable<String> secrets) {
  var out = text;
  for (final secret in secrets) {
    if (secret.isEmpty) continue;
    final escaped = jsonEncode(secret);
    for (final form in {
      secret,
      Uri.encodeComponent(secret),
      escaped.substring(1, escaped.length - 1),
    }) {
      out = out.replaceAll(form, '***');
    }
  }
  return out;
}

/// The device's base address, `http://host:port`.
Uri serverBase(MediaTarget target, int defaultPort) =>
    Uri(scheme: 'http', host: target.host, port: target.port ?? defaultPort);

/// [value] as a Map, or empty.
Map<String, Object?> asMap(Object? value) =>
    value is Map ? Map<String, Object?>.from(value) : const {};

/// [value] as a list of maps, skipping anything else.
List<Map<String, Object?>> asMaps(Object? value) => [
  if (value is List)
    for (final v in value)
      if (v is Map) Map<String, Object?>.from(v),
];

/// [value] as a string, or null when it is empty or not text or a number.
String? textOf(Object? value) => switch (value) {
  final String s when s.isNotEmpty => s,
  final num n => '$n',
  _ => null,
};

/// [value] as a whole number when it is one (or a numeric string).
int? whole(Object? value) => switch (value) {
  final int i => i,
  final num n => n.round(),
  final String s => int.tryParse(s),
  _ => null,
};
