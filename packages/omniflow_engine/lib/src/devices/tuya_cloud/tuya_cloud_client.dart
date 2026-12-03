import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

/// The Tuya IoT Platform OpenAPI data centres, by the short name the user
/// picks. Wipro Next accounts in India are in `in`.
const tuyaCloudRegions = {
  'in': 'openapi.tuyain.com',
  'us': 'openapi.tuyaus.com',
  'us-e': 'openapi-ueaz.tuyaus.com',
  'eu': 'openapi.tuyaeu.com',
  'eu-w': 'openapi-weaz.tuyaeu.com',
  'cn': 'openapi.tuyacn.com',
};

/// The Tuya cloud refused a request or answered in a shape it never uses.
/// [code] is Tuya's error code, when it gave one (1004 a bad signature,
/// 1010 and 1011 a bad or expired token, 1106 no permission).
class TuyaCloudException implements Exception {
  TuyaCloudException(this.message, {this.code});

  final String message;
  final int? code;

  /// A sign-in the cloud does not take: a wrong Access ID or Secret, or a
  /// project without the API or the region.
  bool get refusedSignIn =>
      code == 1004 || code == 1005 || code == 2009 || code == 1106;

  @override
  String toString() => 'TuyaCloudException: $message';
}

/// Signed requests to the Tuya IoT Platform OpenAPI with the user's own
/// cloud project (its Access ID and Access Secret), the way the tinytuya
/// wizard makes them. Used only to read the devices of the app account
/// linked to that project and their local keys.
///
/// Signing follows the Tuya signature docs (developer.tuya.com, "Sign
/// requests for cloud authorization"): `sign` is HMAC-SHA256 with the
/// Access Secret, as upper case hex, of `client_id + access_token + t +
/// nonce + stringToSign` (no token when asking for one), and stringToSign
/// is `method \n sha256(body) \n headers \n url`, the url being the path
/// with its query sorted by key. No signature headers are signed, so the
/// headers line is empty.
class TuyaCloudClient {
  TuyaCloudClient({
    required this.base,
    required this._accessId,
    required this._accessSecret,
    DateTime Function()? clock,
    this.timeout = const Duration(seconds: 10),
    Random? random,
  }) : _clock = clock ?? DateTime.now,
       _random = random ?? Random.secure();

  /// `https://openapi.tuyain.com` or, in tests, a loopback server.
  final Uri base;
  final Duration timeout;
  final String _accessId;
  final String _accessSecret;
  final DateTime Function() _clock;
  final Random _random;

  String? _token;
  DateTime? _tokenUntil;

  /// The cloud user id the token is for, which the older device list
  /// route takes.
  String? uid;

  /// The base URL for [region], one of [tuyaCloudRegions].
  static Uri endpointFor(String region) {
    final host = tuyaCloudRegions[region];
    if (host == null) {
      throw ArgumentError(
        'region must be one of ${tuyaCloudRegions.keys.join(', ')}',
      );
    }
    return Uri(scheme: 'https', host: host);
  }

  /// The text the signature covers, for a request with no signed headers.
  static String stringToSign(
    String method,
    String path, {
    Map<String, String> query = const {},
    String body = '',
  }) {
    final keys = query.keys.toList()..sort();
    final url = keys.isEmpty
        ? path
        : '$path?${keys.map((k) => '$k=${query[k]}').join('&')}';
    return '${method.toUpperCase()}\n${sha256Hex(utf8.encode(body))}\n\n$url';
  }

  /// The `sign` header for one request. [token] is null for the token
  /// request itself.
  static String sign({
    required String accessId,
    required String accessSecret,
    String? token,
    required String t,
    required String nonce,
    required String stringToSign,
  }) {
    final mac = HMac(SHA256Digest(), 64)
      ..init(KeyParameter(Uint8List.fromList(utf8.encode(accessSecret))));
    final out = mac.process(
      Uint8List.fromList(
        utf8.encode('$accessId${token ?? ''}$t$nonce$stringToSign'),
      ),
    );
    return _hex(out).toUpperCase();
  }

  /// Signs in with the project keys, or proves a kept token still works.
  Future<void> signIn() => _ensureToken();

  /// A signed GET of [path], returning the reply's `result`.
  Future<Object?> get(
    String path, {
    Map<String, String> query = const {},
  }) async {
    await _ensureToken();
    try {
      return await _request(path, query: query, token: _token);
    } on TuyaCloudException catch (e) {
      // An expired token gets one fresh one.
      if (e.code != 1010 && e.code != 1011) rethrow;
      _token = null;
      await _ensureToken();
      return _request(path, query: query, token: _token);
    }
  }

  /// Forgets the token. The project keys are the caller's to forget.
  void close() {
    _token = null;
    _tokenUntil = null;
    uid = null;
  }

  Future<void> _ensureToken() async {
    final until = _tokenUntil;
    if (_token != null && until != null && _clock().isBefore(until)) return;
    final result = await _request(
      '/v1.0/token',
      query: const {'grant_type': '1'},
    );
    final token = result is Map ? result['access_token'] : null;
    if (token is! String || token.isEmpty) {
      throw TuyaCloudException('the Tuya cloud sent no access token');
    }
    final expires = result is Map ? result['expire_time'] : null;
    _token = token;
    // A minute early, so a request never goes out with a token about to
    // lapse.
    _tokenUntil = _clock().add(
      Duration(seconds: (expires is int ? expires : 3600) - 60),
    );
    final id = (result as Map)['uid'];
    // It goes into a URL path, so only letters and digits are taken.
    uid = id is String && _uidPattern.hasMatch(id) ? id : null;
  }

  Future<Object?> _request(
    String path, {
    Map<String, String> query = const {},
    String? token,
  }) async {
    final t = '${_clock().millisecondsSinceEpoch}';
    final nonce = List.generate(
      16,
      (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final signature = sign(
      accessId: _accessId,
      accessSecret: _accessSecret,
      token: token,
      t: t,
      nonce: nonce,
      stringToSign: stringToSign('GET', path, query: query),
    );
    final uri = base.replace(
      path: path,
      queryParameters: query.isEmpty ? null : query,
    );
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final req = await client.getUrl(uri).timeout(timeout);
      req.followRedirects = false;
      req.headers
        ..set('client_id', _accessId)
        ..set('t', t)
        ..set('nonce', nonce)
        ..set('sign_method', 'HMAC-SHA256')
        ..set('sign', signature);
      if (token != null) req.headers.set('access_token', token);
      final res = await req.close().timeout(timeout);
      final text = await res
          .transform(const Utf8Decoder(allowMalformed: true))
          .join()
          .timeout(timeout);
      final Object? json;
      try {
        json = jsonDecode(text);
      } on FormatException {
        throw TuyaCloudException(
          'the Tuya cloud answered HTTP ${res.statusCode} without JSON',
        );
      }
      if (json is! Map) {
        throw TuyaCloudException('the Tuya cloud answered in an odd shape');
      }
      if (json['success'] != true) {
        final code = json['code'];
        throw TuyaCloudException(
          'the Tuya cloud said: ${json['msg'] ?? 'no reason given'}'
          '${code == null ? '' : ' (code $code)'}',
          code: code is int ? code : int.tryParse('$code'),
        );
      }
      return json['result'];
    } on TimeoutException {
      throw TuyaCloudException('the Tuya cloud did not answer in time');
    } on SocketException catch (e) {
      throw TuyaCloudException('the Tuya cloud is not reachable: ${e.message}');
    } on HandshakeException {
      throw TuyaCloudException('the Tuya cloud certificate did not check out');
    } finally {
      client.close(force: true);
    }
  }
}

final _uidPattern = RegExp(r'^[A-Za-z0-9]{1,64}$');

String sha256Hex(List<int> data) =>
    _hex(SHA256Digest().process(Uint8List.fromList(data)));

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
