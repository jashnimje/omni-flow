import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/digests/sha256.dart';

import 'api_error.dart';
import 'command_args.dart';
import 'house_things.dart' show houseIdOf;
import '../dag/message_parts.dart' show partIdPattern;

/// Where the hub listens for webhook calls unless its owner chooses
/// another address: this computer only.
const webhookDefaultAddress = '127.0.0.1';
const webhookDefaultPort = 38960;

/// The largest body a webhook call may carry.
const webhookBodyMax = 64 * 1024;

/// The path a webhook is called on: `/hook/<id>`.
const webhookPathPrefix = '/hook/';

/// The header the token travels in, besides `Authorization: Bearer`.
const webhookTokenHeader = 'x-omniflow-token';

/// Why [address] cannot be where the hub listens for webhooks, or null.
/// Only this computer (loopback) or a private network address may be
/// chosen: 10/8, 172.16/12, 192.168/16, 100.64/10 (the shared range many
/// private networks use) and IPv6 unique local fc00::/7. Every interface
/// at once (0.0.0.0, ::) and public addresses are refused, because a
/// webhook must never be reachable from the internet.
String? webhookAddressProblem(String address) {
  final ip = InternetAddress.tryParse(address);
  if (ip == null) return '$address is not an IP address';
  if (ip.isLoopback) return null;
  final b = ip.rawAddress;
  if (b.every((x) => x == 0)) {
    return '$address would listen on every network at once. Choose this '
        'computer (127.0.0.1) or one private network address';
  }
  final private = ip.type == InternetAddressType.IPv4
      ? b[0] == 10 ||
            (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
            (b[0] == 192 && b[1] == 168) ||
            (b[0] == 100 && b[1] >= 64 && b[1] <= 127)
      : (b[0] & 0xFE) == 0xFC;
  if (!private) {
    return '$address is not a private address. Webhooks listen only on this '
        'computer or a private network, never the internet';
  }
  return null;
}

/// SHA-256 of [token], so the token itself is never stored.
Uint8List webhookTokenHash(String token) =>
    SHA256Digest().process(Uint8List.fromList(utf8.encode(token)));

/// Whether [a] and [b] hold the same bytes, taking the same time for any
/// two values of one length.
bool sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

String _hex(List<int> bytes) =>
    [for (final b in bytes) b.toRadixString(16).padLeft(2, '0')].join();

Uint8List _unhex(String hex) => Uint8List.fromList([
  for (var i = 0; i + 1 < hex.length; i += 2)
    int.parse(hex.substring(i, i + 2), radix: 16),
]);

/// One webhook: a name, and the hash of its token.
class Webhook {
  Webhook({
    required this.id,
    required this.name,
    required this.tokenHash,
    required this.createdAt,
    this.lastAt,
    this.lastFrom,
  });

  final String id;
  final String name;
  Uint8List tokenHash;
  final DateTime createdAt;
  DateTime? lastAt;
  String? lastFrom;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'path': '$webhookPathPrefix$id',
    'createdAt': createdAt.toUtc().toIso8601String(),
    if (lastAt case final at?) 'lastAt': at.toUtc().toIso8601String(),
    'lastFrom': ?lastFrom,
  };

  Map<String, Object?> _stored() => {
    ...toJson()..remove('path'),
    'tokenHash': _hex(tokenHash),
  };

  static Webhook? _parse(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final hash = json['tokenHash'];
    if (id is! String ||
        !partIdPattern.hasMatch(id) ||
        hash is! String ||
        hash.length != 64) {
      return null;
    }
    return Webhook(
      id: id,
      name: '${json['name'] ?? id}',
      tokenHash: _unhex(hash),
      createdAt: DateTime.tryParse('${json['createdAt']}') ?? DateTime.now(),
      lastAt: DateTime.tryParse('${json['lastAt']}'),
      lastFrom: json['lastFrom'] is String ? json['lastFrom'] as String : null,
    );
  }
}

/// The hub's webhooks, in `webhooks.json` beside the database (0600):
/// each with a name and the SHA-256 of its token, never the token, which
/// is shown once when made or rotated. Also where the hub listens.
///
/// - `webhook.list`: the webhooks and where the hub listens, no tokens.
/// - `webhook.create {name}` and `webhook.rotate {id}`: the token, once.
/// - `webhook.remove {id}`.
/// - `webhook.listen.set {address, port}`: the hub owner's choice, from
///   the hub's own command line only.
///
/// Webhooks run on the hub only. A phone's engine never listens, so on a
/// phone `webhook.create` is refused.
class Webhooks {
  Webhooks(
    Directory home, {
    required this._emit,
    required this._track,
    bool? onPhone,
    Random? random,
  }) : _file = File('${home.absolute.path}/webhooks.json'),
       _onPhone = onPhone ?? (Platform.isAndroid || Platform.isIOS),
       _random = random ?? Random.secure();

  final void Function(Map<String, Object?> event) _emit;
  final void Function(Future<void> work) _track;
  final File _file;
  final bool _onPhone;
  final Random _random;

  final _hooks = <String, Webhook>{};
  String address = webhookDefaultAddress;
  int port = webhookDefaultPort;

  /// Where a running listener is bound, set by the listener itself.
  ({String address, int port})? serving;

  /// The event sent after a webhook or the listening address changes.
  static const changedEvent = 'webhook.changed';

  Set<String> get ids => _hooks.keys.toSet();
  Webhook? operator [](String id) => _hooks[id];
  Iterable<Webhook> get all => _hooks.values;

  Map<String, CommandHandler> get commands => {
    'webhook.list': list,
    'webhook.create': create,
    'webhook.rotate': rotate,
    'webhook.remove': remove,
    'webhook.listen.set': listenSet,
  };

  Future<void> open() async {
    try {
      final json = jsonDecode(await _file.readAsString());
      if (json is Map) {
        for (final h in json['webhooks'] as List? ?? const []) {
          final hook = Webhook._parse(h);
          if (hook != null) _hooks[hook.id] = hook;
        }
        final a = json['address'];
        if (a is String && webhookAddressProblem(a) == null) address = a;
        final p = json['port'];
        if (p is int && p > 0 && p < 65536) port = p;
      }
    } on FileSystemException {
      // None made yet.
    } on FormatException {
      // A damaged file reads as none; the next save replaces it.
    }
  }

  Future<void> _write() async {
    final temp = File('${_file.path}.tmp');
    await temp.writeAsString(
      jsonEncode({
        'address': address,
        'port': port,
        'webhooks': [for (final h in _hooks.values) h._stored()],
      }),
      flush: true,
    );
    if (!Platform.isWindows) {
      await Process.run('chmod', ['600', temp.path]);
    }
    await temp.rename(_file.path);
  }

  String _url(Webhook h) {
    final host = address.contains(':') ? '[$address]' : address;
    return 'http://$host:$port$webhookPathPrefix${h.id}';
  }

  Future<Map<String, Object?>> list(Map<String, Object?> _) async => {
    'webhooks': [
      for (final h in _hooks.values) {...h.toJson(), 'url': _url(h)},
    ],
    'listen': {
      'address': address,
      'port': port,
      'running': serving != null,
      'onlyThisComputer':
          InternetAddress.tryParse(address)?.isLoopback ?? false,
    },
    'header': 'Authorization: Bearer <token>',
  };

  String _newToken() {
    final bytes = Uint8List.fromList([
      for (var i = 0; i < 32; i++) _random.nextInt(256),
    ]);
    return base64Url.encode(bytes).replaceAll('=', '');
  }

  /// `{name}`: a new webhook, and its token, shown only now.
  Future<Map<String, Object?>> create(Map<String, Object?> args) async {
    if (_onPhone) {
      throw ApiError(
        'invalid',
        'Webhooks run on the hub. Connect this phone to your hub, then add '
            'one there',
      );
    }
    final name = stringArg(args, 'name').trim();
    if (name.isEmpty || name.length > 60) {
      throw ApiError('invalid', 'name is up to 60 letters');
    }
    final base = houseIdOf(name) ?? 'webhook';
    var id = base.length > 36 ? base.substring(0, 36) : base;
    for (var n = 2; _hooks.containsKey(id); n++) {
      id = '${base.length > 33 ? base.substring(0, 33) : base}_$n';
    }
    final token = _newToken();
    final hook = _hooks[id] = Webhook(
      id: id,
      name: name,
      tokenHash: webhookTokenHash(token),
      createdAt: DateTime.now(),
    );
    await _write();
    _changed(id);
    return {'webhook': hook.toJson(), 'token': token, 'url': _url(hook)};
  }

  Webhook _hook(Map<String, Object?> args) {
    final id = stringArg(args, 'id');
    return _hooks[id] ??
        (throw ApiError('not_found', 'There is no webhook $id'));
  }

  /// `{id}`: a new token for the webhook; the old one stops working now.
  Future<Map<String, Object?>> rotate(Map<String, Object?> args) async {
    final hook = _hook(args);
    final token = _newToken();
    hook.tokenHash = webhookTokenHash(token);
    await _write();
    _changed(hook.id);
    return {'webhook': hook.toJson(), 'token': token, 'url': _url(hook)};
  }

  Future<Map<String, Object?>> remove(Map<String, Object?> args) async {
    final hook = _hook(args);
    _hooks.remove(hook.id);
    await _write();
    _changed(hook.id);
    return {'removed': hook.id};
  }

  /// `{address, port?}`: where the hub listens, loopback or one private
  /// address. The running listener moves at once.
  Future<Map<String, Object?>> listenSet(Map<String, Object?> args) async {
    final a = stringArg(args, 'address').trim();
    if (webhookAddressProblem(a) case final why?) {
      throw ApiError('invalid', why);
    }
    final p = optIntArg(args, 'port') ?? port;
    if (p < 1024 || p > 65535) {
      throw ApiError('invalid', 'port must be 1024 to 65535');
    }
    address = a;
    port = p;
    await _write();
    _changed(null);
    return {'address': address, 'port': port};
  }

  void _changed(String? id) => _emit({'event': changedEvent, 'id': ?id});

  /// Notes a call that got in, for the list's "last called".
  void called(Webhook hook, String from) {
    hook
      ..lastAt = DateTime.now()
      ..lastFrom = from;
    _dirty ??= Timer(const Duration(seconds: 5), () {
      _dirty = null;
      _track(_write());
    });
  }

  Timer? _dirty;

  Future<void> close() async {
    if (_dirty != null) {
      _dirty!.cancel();
      _dirty = null;
      await _write();
    }
  }
}

/// How many calls one address may make per minute, and the whole
/// listener.
const webhookCallsPerMinute = 30;
const webhookAllCallsPerMinute = 120;

/// After this many calls with a wrong token from one address within
/// [webhookLockout], that address is turned away until it passes.
const webhookBadTokensAllowed = 10;
const webhookLockout = Duration(minutes: 10);

/// Counts calls in a sliding minute, per caller and in all.
class WebhookLimiter {
  WebhookLimiter({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  final _calls = <String, List<DateTime>>{};
  final _all = <DateTime>[];
  final _bad = <String, List<DateTime>>{};

  static void _trim(List<DateTime> times, DateTime since) =>
      times.removeWhere((t) => t.isBefore(since));

  /// Null when [from] may call now, else how long it should wait.
  Duration? check(String from) {
    final now = _clock();
    final bad = _bad[from];
    if (bad != null) {
      _trim(bad, now.subtract(webhookLockout));
      if (bad.length >= webhookBadTokensAllowed) {
        return bad.first.add(webhookLockout).difference(now);
      }
    }
    final minuteAgo = now.subtract(const Duration(minutes: 1));
    final mine = _calls.putIfAbsent(from, () => []);
    _trim(mine, minuteAgo);
    _trim(_all, minuteAgo);
    if (mine.length >= webhookCallsPerMinute) {
      return mine.first.add(const Duration(minutes: 1)).difference(now);
    }
    if (_all.length >= webhookAllCallsPerMinute) {
      return _all.first.add(const Duration(minutes: 1)).difference(now);
    }
    mine.add(now);
    _all.add(now);
    if (_calls.length > 1000) _calls.removeWhere((_, v) => v.isEmpty);
    return null;
  }

  void badToken(String from) => _bad.putIfAbsent(from, () => []).add(_clock());
}

/// The hub's webhook listener: HTTP on the address its owner chose,
/// loopback unless they chose a private network address. A call is
/// `POST /hook/<id>` (or GET or PUT) with the webhook's token in
/// `Authorization: Bearer <token>` or `X-OmniFlow-Token`, and starts the
/// automations that trigger on that webhook with the body as
/// `msg.payload` (JSON when it parses), the query as `msg.query` and the
/// method as `msg.method`.
///
/// A wrong or missing token and an unknown webhook get the same 401 after
/// the same constant-time check. Calls are limited per address and in all
/// ([WebhookLimiter]), a body is at most [webhookBodyMax] bytes and read
/// within ten seconds, and nothing but `/hook/<id>` answers.
///
/// Only `omni hub` starts one. It binds once a webhook exists, and moves
/// when the owner sets another address.
class WebhookServer {
  WebhookServer._(this._webhooks, this._fire, this._limiter);

  final Webhooks _webhooks;
  final int Function(String id, Map<String, Object?> msg) _fire;
  final WebhookLimiter _limiter;
  HttpServer? _server;

  /// The address and port asked for when it last bound.
  ({String address, int port})? _boundFor;
  StreamSubscription<Map<String, Object?>>? _changes;
  var _closed = false;

  /// Starts serving [webhooks] for the engine whose events are [events],
  /// starting runs through [fire]. Binds now when a webhook exists.
  static Future<WebhookServer> start(
    Webhooks webhooks,
    Stream<Map<String, Object?>> events,
    int Function(String id, Map<String, Object?> msg) fire, {
    WebhookLimiter? limiter,
  }) async {
    final server = WebhookServer._(webhooks, fire, limiter ?? WebhookLimiter());
    server._changes = events
        .where((e) => e['event'] == Webhooks.changedEvent)
        .listen((_) => server._rebind());
    await server._rebind();
    return server;
  }

  /// Where it listens now, or null.
  ({String address, int port})? get bound => _webhooks.serving;

  /// The last bind that failed, in plain words.
  String? problem;

  Future<void> _rebind() async {
    if (_closed) return;
    final want = _webhooks.all.isEmpty
        ? null
        : (address: _webhooks.address, port: _webhooks.port);
    if (want == _boundFor && (want == null || _server != null)) return;
    await _server?.close(force: true);
    _server = null;
    _boundFor = null;
    _webhooks.serving = null;
    if (want == null) return;
    // Checked again here, so no stored or hand-edited value can make it
    // listen beyond this computer or a private network.
    if (webhookAddressProblem(want.address) case final why?) {
      problem = why;
      return;
    }
    try {
      final server = await HttpServer.bind(want.address, want.port);
      server
        ..idleTimeout = const Duration(seconds: 10)
        ..autoCompress = false
        ..serverHeader = null;
      server.listen(_handle, onError: (Object _) {});
      _server = server;
      _boundFor = want;
      _webhooks.serving = (address: want.address, port: server.port);
      problem = null;
    } on SocketException catch (e) {
      problem =
          'could not listen on ${want.address}:${want.port}: ${e.osError?.message ?? e.message}';
    }
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    final from = request.connectionInfo?.remoteAddress.address ?? 'unknown';
    Future<void> answer(int status, Map<String, Object?> body) async {
      response
        ..statusCode = status
        ..headers.contentType = ContentType.json
        ..headers.set('cache-control', 'no-store')
        ..write(jsonEncode(body));
      await response.close();
    }

    try {
      final wait = _limiter.check(from);
      if (wait != null) {
        response.headers.set(
          'retry-after',
          '${max(1, (wait.inMilliseconds / 1000).ceil())}',
        );
        await request.drain<void>().catchError((_) {});
        return await answer(429, {'ok': false, 'error': 'too many calls'});
      }
      final path = request.uri.path;
      if (!path.startsWith(webhookPathPrefix) ||
          !const {'POST', 'PUT', 'GET'}.contains(request.method)) {
        await request.drain<void>().catchError((_) {});
        return await answer(404, {'ok': false, 'error': 'not found'});
      }
      final id = path.substring(webhookPathPrefix.length);
      final token = _tokenOf(request.headers);
      final hook = partIdPattern.hasMatch(id) ? _webhooks[id] : null;
      // The same work for an unknown webhook as for a wrong token, so the
      // answer says nothing about which webhooks exist.
      final expected = hook?.tokenHash ?? Uint8List(32);
      final given = webhookTokenHash(token ?? '');
      if (!sameBytes(expected, given) || hook == null || token == null) {
        _limiter.badToken(from);
        await request.drain<void>().catchError((_) {});
        response.headers.set('www-authenticate', 'Bearer');
        return await answer(401, {'ok': false, 'error': 'unauthorized'});
      }
      final declared = request.contentLength;
      if (declared > webhookBodyMax) {
        await request.drain<void>().catchError((_) {});
        return await answer(413, {'ok': false, 'error': 'body too large'});
      }
      final body = await _body(request).timeout(const Duration(seconds: 10));
      if (body == null) {
        return await answer(413, {'ok': false, 'error': 'body too large'});
      }
      final text = utf8.decode(body, allowMalformed: true);
      Object? payload = text;
      if (text.isNotEmpty) {
        try {
          payload = jsonDecode(text);
        } on FormatException {
          payload = text;
        }
      }
      _webhooks.called(hook, from);
      final started = _fire(hook.id, {
        'payload': payload,
        'query': request.uri.queryParameters,
        'method': request.method,
      });
      return await answer(202, {'ok': true, 'started': started});
    } catch (_) {
      try {
        await answer(400, {'ok': false, 'error': 'bad request'});
      } catch (_) {
        // The caller went away.
      }
    }
  }

  static String? _tokenOf(HttpHeaders headers) {
    final auth = headers.value(HttpHeaders.authorizationHeader);
    if (auth != null && auth.startsWith('Bearer ')) {
      return auth.substring(7).trim();
    }
    return headers.value(webhookTokenHeader)?.trim();
  }

  /// The body, or null when it is longer than [webhookBodyMax].
  static Future<Uint8List?> _body(HttpRequest request) async {
    final out = BytesBuilder(copy: false);
    await for (final chunk in request.timeout(const Duration(seconds: 10))) {
      out.add(chunk);
      if (out.length > webhookBodyMax) return null;
    }
    return out.takeBytes();
  }

  Future<void> close() async {
    _closed = true;
    await _changes?.cancel();
    await _server?.close(force: true);
    _server = null;
    _webhooks.serving = null;
  }
}
