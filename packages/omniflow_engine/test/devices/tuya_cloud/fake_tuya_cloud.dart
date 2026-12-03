import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

/// A loopback Tuya IoT Platform OpenAPI that checks every signature the way
/// the Tuya signature docs describe it (developer.tuya.com, "Sign requests
/// for cloud authorization"), built separately from the client's own code:
///
/// - token request: `sign = HMAC-SHA256(secret, client_id + t + nonce +
///   stringToSign)` in upper case hex
/// - other requests: the same with `access_token` after `client_id`
/// - `stringToSign = method + "\n" + sha256(body) + "\n" + "" + "\n" + url`
///   with the query sorted by key
///
/// Replies have the OpenAPI shape: `{"success": true, "result": ..., "t"}`
/// or `{"success": false, "code": 1004, "msg": "sign invalid"}`. The device
/// list is tinytuya's route, `/v1.0/iot-01/associated-users/devices`, paged
/// by `last_row_key`.
class FakeTuyaCloud {
  FakeTuyaCloud._(this._server, this.accessId, this.accessSecret) {
    _server.listen(_handle);
  }

  static Future<FakeTuyaCloud> start({
    String accessId = 'fakeaccessid0000',
    String accessSecret = 'fake-access-secret-for-tests-only',
  }) async => FakeTuyaCloud._(
    await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    accessId,
    accessSecret,
  );

  final HttpServer _server;
  final String accessId;
  final String accessSecret;
  final token = 'fake-token-1';
  final requests = <String>[];
  var badSigns = 0;

  /// Returns 1106 on the associated-users route, as a project without that
  /// API does.
  var noAssociatedUsers = false;

  /// Answers the next business request with an expired token, once.
  var expireOnce = false;
  var tokensIssued = 0;

  final devices = <Map<String, Object?>>[
    {
      'id': 'bf1234567890abcdef12',
      'name': 'Hall plug',
      'local_key': 'k3y!plugHALL0001',
      'product_id': 'prodplug01',
      'product_name': 'Wipro Smart Plug',
      'category': 'cz',
      'ip': '49.36.1.2',
      'online': true,
    },
    {
      'id': 'bf0987654321fedcba98',
      'name': 'Bedroom bulb',
      'local_key': 'k3y!bulbBED00002',
      'product_id': 'prodbulb01',
      'product_name': 'Wipro Smart Bulb',
      'category': 'dj',
      'online': false,
    },
    {
      'id': 'bfaaaa0000bbbb1111cc',
      'name': 'Kitchen strip',
      'local_key': 'k3y!stripKIT0003',
      'product_name': 'LED strip',
      'category': 'dd',
    },
  ];

  Uri get base => Uri(scheme: 'http', host: '127.0.0.1', port: _server.port);

  Future<void> _handle(HttpRequest req) async {
    final body = await utf8.decoder.bind(req).join();
    final path = req.uri.path;
    final query = req.uri.queryParameters;
    requests.add(req.uri.toString());
    final h = req.headers;
    final t = h.value('t') ?? '';
    final nonce = h.value('nonce') ?? '';
    final accessToken = h.value('access_token');
    final keys = query.keys.toList()..sort();
    final url = keys.isEmpty
        ? path
        : '$path?${keys.map((k) => '$k=${query[k]}').join('&')}';
    final bodyHash = _hex(
      SHA256Digest().process(Uint8List.fromList(utf8.encode(body))),
    );
    final toSign = '${req.method}\n$bodyHash\n\n$url';
    final isToken = path == '/v1.0/token';
    final expected = _hmacHex(
      accessSecret,
      '$accessId${isToken ? '' : accessToken ?? ''}$t$nonce$toSign',
    );
    Object reply;
    if (h.value('client_id') != accessId ||
        h.value('sign_method') != 'HMAC-SHA256' ||
        h.value('sign') != expected ||
        t.length != 13) {
      badSigns++;
      reply = {'success': false, 'code': 1004, 'msg': 'sign invalid'};
    } else if (isToken) {
      tokensIssued++;
      reply = query['grant_type'] == '1'
          ? _ok({
              'access_token': token,
              'expire_time': 7200,
              'refresh_token': 'fake-refresh',
              'uid': 'bay1600000000000aaaa',
            })
          : {'success': false, 'code': 1109, 'msg': 'param is illegal'};
    } else if (accessToken != token) {
      reply = {'success': false, 'code': 1010, 'msg': 'token invalid'};
    } else if (expireOnce) {
      expireOnce = false;
      reply = {'success': false, 'code': 1011, 'msg': 'token expired'};
    } else if (path == '/v1.0/iot-01/associated-users/devices') {
      if (noAssociatedUsers) {
        reply = {'success': false, 'code': 1106, 'msg': 'permission deny'};
      } else {
        final start = int.tryParse(query['last_row_key'] ?? '0') ?? 0;
        final size = int.tryParse(query['size'] ?? '20') ?? 20;
        // Pages of two, whatever size asks, so paging is exercised.
        final page = devices.skip(start).take(size < 2 ? size : 2).toList();
        final next = start + page.length;
        reply = _ok({
          'devices': page,
          'has_more': next < devices.length,
          'last_row_key': '$next',
          'total': devices.length,
        });
      }
    } else if (path == '/v1.0/users/bay1600000000000aaaa/devices') {
      reply = _ok(devices);
    } else if (path.startsWith('/v1.0/devices/')) {
      final id = path.substring('/v1.0/devices/'.length);
      final d = devices.where((d) => d['id'] == id).firstOrNull;
      reply = d == null
          ? {'success': false, 'code': 2001, 'msg': 'device not exist'}
          : _ok(d);
    } else {
      reply = {'success': false, 'code': 1108, 'msg': 'uri path invalid'};
    }
    req.response
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(reply));
    await req.response.close();
  }

  static Map<String, Object?> _ok(Object result) => {
    'success': true,
    'result': result,
    't': DateTime.now().millisecondsSinceEpoch,
  };

  static String _hmacHex(String secret, String text) {
    final mac = HMac(SHA256Digest(), 64)
      ..init(KeyParameter(Uint8List.fromList(utf8.encode(secret))));
    return _hex(mac.process(Uint8List.fromList(utf8.encode(text))))
        .toUpperCase();
  }

  static String _hex(List<int> b) =>
      b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

  Future<void> close() => _server.close(force: true);
}
