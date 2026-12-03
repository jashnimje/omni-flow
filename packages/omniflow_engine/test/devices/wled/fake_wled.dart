import 'dart:convert';
import 'dart:io';

/// A loopback WLED device answering its JSON API (kno.wled.ge/interfaces/
/// json-api): `GET /json`, `GET /json/state`, `GET /json/info`,
/// `GET /presets.json` and `POST /json/state`. A POST is applied the way
/// WLED's json.cpp `deserializeState` and `deserializeSegment` apply it: a
/// key left out, or a negative number (`getVal` returns false for one),
/// leaves the value as it is, and a `col` entry is `[r, g, b]`, an
/// `"RRGGBB"` hex string, or a negative number that skips that slot.
class FakeWled {
  FakeWled._(this._server) {
    _server.listen(_handle);
  }

  static Future<FakeWled> start() async =>
      FakeWled._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;
  final posts = <Map<String, Object?>>[];
  final gets = <String>[];
  var presetsMissing = false;

  int get port => _server.port;

  /// The shapes WLED 0.14 sends, trimmed to the keys OmniFlow reads.
  final state = <String, Object?>{
    'on': true,
    'bri': 128,
    'transition': 7,
    'ps': -1,
    'pl': -1,
    'mainseg': 0,
    'seg': <Map<String, Object?>>[
      {
        'id': 0,
        'start': 0,
        'stop': 30,
        'len': 30,
        'on': true,
        'bri': 255,
        'col': [
          [255, 160, 0],
          [0, 0, 0],
          [0, 0, 0],
        ],
        'fx': 0,
        'sx': 128,
        'ix': 128,
        'pal': 0,
      },
      {
        'id': 1,
        'start': 30,
        'stop': 60,
        'len': 30,
        'n': 'Shelf',
        'on': false,
        'bri': 200,
        'col': [
          [0, 0, 255],
          [0, 0, 0],
          [0, 0, 0],
        ],
        'fx': 9,
        'sx': 100,
        'ix': 90,
        'pal': 2,
      },
    ],
  };

  final info = <String, Object?>{
    'ver': '0.14.4',
    'vid': 2405180,
    'leds': {'count': 60, 'rgbw': false, 'fps': 42},
    'name': 'Desk strip',
    'udpport': 21324,
    'arch': 'esp32',
    'mac': 'a4cf12fdaea9',
    'ip': '192.168.1.60',
  };

  static const effects = ['Solid', 'Blink', 'Breathe', 'RSVD', 'Rainbow'];
  static const palettes = ['Default', '* Random Cycle', 'Party'];

  final presets = <String, Object?>{
    '0': {},
    '2': {'n': 'Movie'},
    '1': {'n': 'Evening', 'on': true, 'bri': 90},
    '3': {'on': true},
  };

  Map<String, Object?> segment(int id) => (state['seg'] as List)
      .cast<Map<String, Object?>>()
      .firstWhere((s) => s['id'] == id);

  Future<void> _handle(HttpRequest req) async {
    final body = await utf8.decoder.bind(req).join();
    final path = req.uri.path;
    Object? reply;
    var status = 200;
    if (req.method == 'GET') {
      gets.add(path);
      reply = switch (path) {
        '/json' => {
          'state': state,
          'info': info,
          'effects': effects,
          'palettes': palettes,
        },
        '/json/state' => state,
        '/json/info' => info,
        '/presets.json' when !presetsMissing => presets,
        _ => null,
      };
      if (reply == null) status = 404;
    } else if (req.method == 'POST' && path == '/json/state') {
      final json = Map<String, Object?>.from(jsonDecode(body) as Map);
      posts.add(json);
      _apply(json);
      reply = {'success': true};
    } else {
      status = 404;
    }
    req.response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..write(reply == null ? '{"error":9}' : jsonEncode(reply));
    await req.response.close();
  }

  void _apply(Map<String, Object?> json) {
    if (json['on'] is bool) state['on'] = json['on'];
    _num(json, 'bri', state);
    if (json['ps'] case final int ps when ps > 0) {
      state['ps'] = ps;
      final p = presets['$ps'];
      if (p is Map && p['bri'] is int) state['bri'] = p['bri'];
    }
    final segs = json['seg'];
    for (final s in segs is List ? segs : const []) {
      final change = Map<String, Object?>.from(s as Map);
      final seg = segment(change['id'] as int? ?? 0);
      if (change['on'] is bool) seg['on'] = change['on'];
      for (final key in ['bri', 'fx', 'sx', 'ix', 'pal']) {
        _num(change, key, seg);
      }
      final col = change['col'];
      if (col is List) {
        final current = [...(seg['col'] as List)];
        for (var i = 0; i < col.length && i < 3; i++) {
          final c = col[i];
          if (c is List && c.isNotEmpty) current[i] = c;
          if (c is String && c.length == 6) {
            current[i] = [
              for (var k = 0; k < 6; k += 2)
                int.parse(c.substring(k, k + 2), radix: 16),
            ];
          }
        }
        seg['col'] = current;
      }
    }
  }

  static void _num(
    Map<String, Object?> from,
    String key,
    Map<String, Object?> to,
  ) {
    final v = from[key];
    if (v is int && v >= 0) to[key] = v;
  }

  Future<void> close() => _server.close(force: true);
}
