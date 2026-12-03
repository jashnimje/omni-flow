import 'dart:convert';
import 'dart:io';

import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:omniflow_engine/src/api/hub_phone_session.dart'
    show phoneCommandRefusal;
import 'package:omniflow_engine/src/api/webhooks.dart';
import 'package:test/test.dart';

import '../devices/fake_mdns.dart';

/// The hub's webhook listener: where it may listen, who gets in, how often,
/// and the automations a call starts.
void main() {
  group('where a webhook may listen', () {
    test('this computer and private networks only', () {
      for (final ok in [
        '127.0.0.1',
        '::1',
        '10.1.2.3',
        '172.20.0.5',
        '192.168.1.40',
        '100.101.102.103',
        'fd7a:115c:a1e0::1',
      ]) {
        expect(webhookAddressProblem(ok), isNull, reason: ok);
      }
      for (final bad in [
        '0.0.0.0',
        '::',
        '8.8.8.8',
        '172.32.0.1',
        '100.128.0.1',
        '2001:db8::1',
        'example.com',
      ]) {
        expect(webhookAddressProblem(bad), isNotNull, reason: bad);
      }
      expect(webhookAddressProblem('0.0.0.0'), contains('every network'));
    });
  });

  group('the limiter', () {
    test('lets 30 calls a minute through from one address', () {
      var now = DateTime.utc(2026, 12, 2);
      final limiter = WebhookLimiter(clock: () => now);
      for (var i = 0; i < webhookCallsPerMinute; i++) {
        expect(limiter.check('10.0.0.2'), isNull);
      }
      expect(limiter.check('10.0.0.2'), isNotNull);
      // Another address has its own count.
      expect(limiter.check('10.0.0.3'), isNull);
      now = now.add(const Duration(minutes: 1, seconds: 1));
      expect(limiter.check('10.0.0.2'), isNull);
    });

    test('turns an address away after ten wrong tokens', () {
      var now = DateTime.utc(2026, 12, 2);
      final limiter = WebhookLimiter(clock: () => now);
      for (var i = 0; i < webhookBadTokensAllowed; i++) {
        limiter.badToken('10.0.0.9');
      }
      expect(limiter.check('10.0.0.9'), isNotNull);
      now = now.add(webhookLockout + const Duration(seconds: 1));
      expect(limiter.check('10.0.0.9'), isNull);
    });

    test('caps every address together', () {
      final limiter = WebhookLimiter();
      for (var i = 0; i < webhookAllCallsPerMinute; i++) {
        expect(limiter.check('10.0.${i ~/ 20}.${i % 20}'), isNull);
      }
      expect(limiter.check('10.9.9.9'), isNotNull);
    });
  });

  test('tokens compare by their hash, the same way for any value', () {
    final a = webhookTokenHash('one');
    expect(sameBytes(a, webhookTokenHash('one')), isTrue);
    expect(sameBytes(a, webhookTokenHash('two')), isFalse);
    expect(sameBytes(a, a.sublist(1)), isFalse);
    expect(a, hasLength(32));
  });

  test('a phone never makes a webhook', () async {
    final home = await Directory.systemTemp.createTemp('omni_hooks_phone');
    try {
      final phone = Webhooks(home, emit: (_) {}, track: (_) {}, onPhone: true);
      await expectLater(
        phone.create({'name': 'Door'}),
        throwsA(
          isA<ApiError>().having((e) => e.message, 'message', contains('hub')),
        ),
      );
    } finally {
      await home.delete(recursive: true);
    }
  });

  group('on the hub', () {
    late Directory home;
    late OmniEngine engine;
    late WebhookServer server;
    late HttpClient http;

    setUp(() async {
      home = await Directory.systemTemp.createTemp('omni_hooks');
      engine = await OmniEngine.open(
        home: home,
        secrets: InMemorySecretStore(),
        mdns: MdnsDiscovery(client: () => FakeMdns(const [])),
      );
      // Any free port, on this computer, as the default is.
      engine.webhooks.port = 0;
      server = await WebhookServer.start(
        engine.webhooks,
        engine.events,
        engine.flows.webhookCalled,
      );
      http = HttpClient();
    });

    tearDown(() async {
      http.close(force: true);
      await server.close();
      await engine.close();
      await home.delete(recursive: true);
    });

    Future<Map<String, Object?>> ok(
      String command, [
      Map<String, Object?> args = const {},
    ]) async {
      final r = await engine.handle(command, args);
      expect(r['ok'], isTrue, reason: '$command -> $r');
      return r;
    }

    Future<(int, Map<String, Object?>, HttpHeaders)> call(
      String path, {
      String? token,
      String method = 'POST',
      String body = '',
      bool header = false,
    }) async {
      final bound = server.bound!;
      final request = await http.open(method, bound.address, bound.port, path);
      if (token != null) {
        if (header) {
          request.headers.set(webhookTokenHeader, token);
        } else {
          request.headers.set('authorization', 'Bearer $token');
        }
      }
      if (body.isNotEmpty) {
        request.headers.contentType = ContentType.json;
        request.write(body);
      }
      final response = await request.close();
      final text = await utf8.decodeStream(response);
      return (
        response.statusCode,
        Map<String, Object?>.from(jsonDecode(text) as Map),
        response.headers,
      );
    }

    Future<Object?> global(String name) async =>
        ((await ok('var.list'))['variables'] as Map)[name];

    test('listens on this computer only once a webhook exists', () async {
      expect(server.bound, isNull);
      final made = await ok('webhook.create', {'name': 'Front door'});
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(server.bound?.address, '127.0.0.1');
      expect(made['token'], isA<String>());
      expect((made['token'] as String).length, greaterThanOrEqualTo(43));
      expect(made['url'], startsWith('http://127.0.0.1:'));
      // The list and the file never hold the token.
      final listed = await ok('webhook.list');
      expect(jsonEncode(listed), isNot(contains(made['token'] as String)));
      expect((listed['listen'] as Map)['running'], isTrue);
      expect((listed['listen'] as Map)['onlyThisComputer'], isTrue);
      final file = File('${home.path}/webhooks.json');
      expect(
        await file.readAsString(),
        isNot(contains(made['token'] as String)),
      );
      if (!Platform.isWindows) {
        expect((await file.stat()).mode & 0x3F, 0, reason: 'mode 600');
      }
    });

    test('a call with the right token starts its automation', () async {
      final made = await ok('webhook.create', {'name': 'Door bell'});
      final token = made['token'] as String;
      await ok('automation.save', {
        'form': 'rule',
        'trusted': true,
        'spec': {
          'name': 'Bell',
          'when': [
            {'webhook': 'door_bell'},
          ],
          'then': [
            {
              'set': {
                'var': r'$Bell',
                'value': '{{msg.payload.who}} {{msg.query.room}}',
              },
            },
          ],
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final (status, body, _) = await call(
        '/hook/door_bell?room=hall',
        token: token,
        body: '{"who": "Asha"}',
      );
      expect(status, 202);
      expect(body, {'ok': true, 'started': 1});
      for (var i = 0; i < 50 && await global('Bell') == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(await global('Bell'), 'Asha hall');
      // The token header works too.
      final (again, _, _) = await call(
        '/hook/door_bell',
        token: token,
        header: true,
      );
      expect(again, 202);
      final listed = (await ok('webhook.list'))['webhooks'] as List;
      expect((listed.single as Map)['lastFrom'], '127.0.0.1');
      final words = (await ok('automation.list'))['automations'] as List;
      expect(jsonEncode(words), contains('the webhook Door bell is called'));
    });

    test(
      'no token, a wrong token and an unknown webhook all get 401',
      () async {
        final made = await ok('webhook.create', {'name': 'Door bell'});
        await Future<void>.delayed(const Duration(milliseconds: 100));
        final token = made['token'] as String;
        final (none, b1, h1) = await call('/hook/door_bell');
        final (wrong, b2, _) = await call('/hook/door_bell', token: 'x$token');
        final (unknown, b3, _) = await call('/hook/nobody', token: token);
        expect([none, wrong, unknown], [401, 401, 401]);
        expect(b1, b2);
        expect(b2, b3);
        expect(h1.value('www-authenticate'), 'Bearer');
        final (other, _, _) = await call('/admin', token: token);
        expect(other, 404);
        final (method, _, _) = await call(
          '/hook/door_bell',
          token: token,
          method: 'DELETE',
        );
        expect(method, 404);
      },
    );

    test('rotating a token stops the old one at once', () async {
      final made = await ok('webhook.create', {'name': 'Door bell'});
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final rotated = await ok('webhook.rotate', {'id': 'door_bell'});
      expect(rotated['token'], isNot(made['token']));
      final (old, _, _) = await call(
        '/hook/door_bell',
        token: '${made['token']}',
      );
      final (fresh, _, _) = await call(
        '/hook/door_bell',
        token: '${rotated['token']}',
      );
      expect([old, fresh], [401, 202]);
      await ok('webhook.remove', {'id': 'door_bell'});
      await Future<void>.delayed(const Duration(milliseconds: 100));
      // With none left it stops listening.
      expect(server.bound, isNull);
    });

    test('too many calls get 429 with when to try again', () async {
      final made = await ok('webhook.create', {'name': 'Busy'});
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final token = made['token'] as String;
      for (var i = 0; i < webhookCallsPerMinute; i++) {
        final (status, _, _) = await call('/hook/busy', token: token);
        expect(status, 202);
      }
      final (limited, body, headers) = await call('/hook/busy', token: token);
      expect(limited, 429);
      expect(body['error'], 'too many calls');
      expect(int.parse(headers.value('retry-after')!), greaterThan(0));
    });

    test('ten wrong tokens lock the caller out, right token or not', () async {
      final made = await ok('webhook.create', {'name': 'Guarded'});
      await Future<void>.delayed(const Duration(milliseconds: 100));
      for (var i = 0; i < webhookBadTokensAllowed; i++) {
        await call('/hook/guarded', token: 'guess$i');
      }
      final (status, _, _) = await call(
        '/hook/guarded',
        token: '${made['token']}',
      );
      expect(status, 429);
    });

    test('a body over 64 KB is refused', () async {
      final made = await ok('webhook.create', {'name': 'Big'});
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final (status, _, _) = await call(
        '/hook/big',
        token: '${made['token']}',
        body: '"${'x' * (webhookBodyMax + 10)}"',
      );
      expect(status, 413);
    });

    test(
      'the hub owner picks a private address, never every network',
      () async {
        final everywhere = await engine.handle('webhook.listen.set', {
          'address': '0.0.0.0',
        });
        expect(everywhere['ok'], isFalse);
        final public = await engine.handle('webhook.listen.set', {
          'address': '8.8.8.8',
        });
        expect(public['ok'], isFalse);
        final low = await engine.handle('webhook.listen.set', {
          'address': '127.0.0.1',
          'port': 80,
        });
        expect(low['ok'], isFalse);
        await ok('webhook.listen.set', {'address': '127.0.0.1', 'port': 38961});
        // A file edited by hand to every network still listens only on
        // this computer.
        await engine.close();
        final file = File('${home.path}/webhooks.json');
        final json = jsonDecode(await file.readAsString()) as Map;
        await file.writeAsString(jsonEncode({...json, 'address': '0.0.0.0'}));
        engine = await OmniEngine.open(
          home: home,
          secrets: InMemorySecretStore(),
          mdns: MdnsDiscovery(client: () => FakeMdns(const [])),
        );
        expect(engine.webhooks.address, '127.0.0.1');
      },
    );

    test('agents never see or make a token, and phones cannot move it', () {
      for (final c in [
        'webhook.create',
        'webhook.rotate',
        'webhook.remove',
        'webhook.listen.set',
      ]) {
        expect(
          agentRefusal(c, const {}, AgentAccess.setup),
          contains('for the user only'),
          reason: c,
        );
      }
      expect(agentRefusal('webhook.list', const {}, AgentAccess.read), isNull);
      expect(phoneCommandRefusal('webhook.create'), isNull);
      expect(phoneCommandRefusal('webhook.rotate'), isNull);
      expect(phoneCommandRefusal('webhook.listen.set'), isNotNull);
    });
  });
}
