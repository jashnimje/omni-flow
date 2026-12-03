import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omniflow_app/api/message_calls.dart' show BrokerView;
import 'package:omniflow_app/ui/settings/mqtt_page.dart';
import 'package:omniflow_app/ui/settings/webhooks_page.dart';
import 'package:omniflow_app/ui/shell/links.dart';

import 'automations_fixtures.dart' show tapKey;
import 'fake_engine.dart';
import 'screen_harness.dart';

const _broker = {
  'id': 'home_broker',
  'name': 'Home broker',
  'host': '192.168.1.20',
  'port': 1883,
  'tls': false,
  'hasPassword': false,
  'isDefault': true,
  'connected': true,
};

Map<String, Object?> _tree(List<Map<String, Object?>> topics) => {
  'ok': true,
  'broker': 'home_broker',
  'browsing': true,
  'connected': true,
  'topics': topics,
};

Map<String, Object?> _topic(
  String topic,
  String payload, {
  bool kept = false,
}) => {
  'topic': topic,
  'payload': payload,
  'retained': kept,
  'at': DateTime.utc(2026, 12, 2, 9, 5).toIso8601String(),
  'count': 3,
};

void main() {
  late FakeEngine engine;

  setUp(() => engine = FakeEngine());

  group('message brokers', () {
    testWidgets('no broker yet offers to add one, and the form saves it '
        'with its password', (tester) async {
      engine.answers['mqtt.broker.list'] = {'ok': true, 'brokers': []};
      engine.answers['mqtt.broker.save'] = {
        'ok': true,
        'broker': {..._broker, 'username': 'omni'},
      };
      await pumpScreen(tester, engine, const MqttBrokersPage());
      expect(find.byKey(const ValueKey('mqtt-empty')), findsOneWidget);
      await tapKey(tester, 'mqtt-empty-add');
      await tester.enterText(
        find.byKey(const ValueKey('mqtt-name')),
        'Home broker',
      );
      await tester.enterText(
        find.byKey(const ValueKey('mqtt-host')),
        '192.168.1.20',
      );
      await tester.enterText(find.byKey(const ValueKey('mqtt-user')), 'omni');
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('mqtt-password')),
        'secret',
      );
      await tester.pumpAndSettle();
      await tapKey(tester, 'form-done');
      final save = engine.calls.firstWhere((c) => c.$1 == 'mqtt.broker.save');
      expect(save.$2, {
        'name': 'Home broker',
        'host': '192.168.1.20',
        'username': 'omni',
        'tls': false,
      });
      final password = engine.calls.firstWhere(
        (c) => c.$1 == 'mqtt.broker.password',
      );
      expect(password.$2, {'id': 'home_broker', 'password': 'secret'});
    });

    testWidgets('a broker reads its address and whether it is connected', (
      tester,
    ) async {
      engine.answers['mqtt.broker.list'] = {
        'ok': true,
        'brokers': [_broker],
      };
      await pumpScreen(tester, engine, const MqttBrokersPage());
      expect(find.text('Home broker'), findsOneWidget);
      expect(find.textContaining('192.168.1.20, port 1883'), findsOneWidget);
      expect(find.textContaining('connected'), findsOneWidget);
    });
  });

  group('the topic browser', () {
    testWidgets('watches the broker while open, shows topics a level at a '
        'time, and stops when closed', (tester) async {
      engine.answers['mqtt.browse.start'] = {
        'ok': true,
        'broker': 'home_broker',
        'connected': true,
      };
      engine.answers['mqtt.browse.tree'] = _tree([
        _topic('home/hall/temp', '21.5'),
        _topic('home/hall/door', 'open', kept: true),
        _topic('away', 'on'),
      ]);
      await pumpScreen(
        tester,
        engine,
        const MqttBrowserPage(broker: BrokerView(_broker)),
      );
      expect(engine.calls.where((c) => c.$1 == 'mqtt.browse.start').single.$2, {
        'broker': 'home_broker',
      });
      expect(find.byKey(const ValueKey('mqtt-level-home')), findsOneWidget);
      expect(find.textContaining('2 topics inside'), findsOneWidget);
      await tapKey(tester, 'mqtt-level-home');
      await tapKey(tester, 'mqtt-level-home/hall');
      expect(find.textContaining('21.5'), findsOneWidget);
      expect(find.textContaining('open · kept'), findsOneWidget);
      await tapKey(tester, 'mqtt-up');
      expect(
        find.byKey(const ValueKey('mqtt-level-home/hall')),
        findsOneWidget,
      );
      // Leaving stops the watch.
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(engine.calls.where((c) => c.$1 == 'mqtt.browse.stop'), isNotEmpty);
    });

    testWidgets('a kept message can be cleared after a confirm', (
      tester,
    ) async {
      engine.answers['mqtt.browse.start'] = {'ok': true, 'connected': true};
      engine.answers['mqtt.browse.tree'] = _tree([
        _topic('door', '{"state":"open"}', kept: true),
      ]);
      await pumpScreen(
        tester,
        engine,
        const MqttBrowserPage(broker: BrokerView(_broker)),
      );
      await tapKey(tester, 'mqtt-level-door');
      // The whole message, laid out.
      expect(find.textContaining('"state": "open"'), findsOneWidget);
      await tester.tap(find.text('Clear the kept message'));
      await tester.pumpAndSettle();
      await tapKey(tester, 'confirm');
      expect(
        engine.calls.where((c) => c.$1 == 'mqtt.retained.clear').single.$2,
        {'broker': 'home_broker', 'topic': 'door'},
      );
    });

    testWidgets('sends a message with keep and delivery', (tester) async {
      engine.answers['mqtt.browse.start'] = {'ok': true, 'connected': true};
      engine.answers['mqtt.browse.tree'] = _tree([]);
      await pumpScreen(
        tester,
        engine,
        const MqttBrowserPage(broker: BrokerView(_broker)),
      );
      expect(find.byKey(const ValueKey('mqtt-no-topics')), findsOneWidget);
      await tapKey(tester, 'mqtt-send');
      await tester.enterText(
        find.byKey(const ValueKey('mqtt-send-topic')),
        'home/lamp/set',
      );
      await tester.enterText(
        find.byKey(const ValueKey('mqtt-send-message')),
        'on',
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('mqtt-send-retain')),
          matching: find.byType(Switch),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('At most once'));
      await tester.pumpAndSettle();
      await tapKey(tester, 'form-done');
      expect(engine.calls.lastWhere((c) => c.$1 == 'mqtt.publish').$2, {
        'broker': 'home_broker',
        'topic': 'home/lamp/set',
        'payload': 'on',
        'retain': true,
        'qos': 0,
      });
    });

    testWidgets('a broker that does not answer says so plainly', (
      tester,
    ) async {
      engine.answers['mqtt.browse.start'] = {
        'ok': true,
        'connected': false,
        'problem': 'Home broker did not answer at 192.168.1.20:1883.',
      };
      engine.answers['mqtt.browse.tree'] = {..._tree([]), 'connected': false};
      await pumpScreen(
        tester,
        engine,
        const MqttBrowserPage(broker: BrokerView(_broker)),
      );
      expect(find.byKey(const ValueKey('mqtt-problem')), findsOneWidget);
      expect(find.textContaining('did not answer'), findsOneWidget);
    });
  });

  group('webhooks', () {
    Map<String, Object?> listed(List<Map<String, Object?>> hooks) => {
      'ok': true,
      'webhooks': hooks,
      'listen': {
        'address': '127.0.0.1',
        'port': 38960,
        'running': true,
        'onlyThisComputer': true,
      },
    };

    testWidgets('making one shows its address and token once, with copy', (
      tester,
    ) async {
      engine.answers['webhook.list'] = listed([]);
      engine.answers['webhook.create'] = {
        'ok': true,
        'webhook': {'id': 'door_bell', 'name': 'Door bell'},
        'url': 'http://127.0.0.1:38960/hook/door_bell',
        'token': 'tok_abc',
      };
      await pumpScreen(tester, engine, const WebhooksPage());
      expect(find.byKey(const ValueKey('webhook-empty')), findsOneWidget);
      expect(find.textContaining('its own computer only'), findsOneWidget);
      await tapKey(tester, 'webhook-add');
      await tester.enterText(
        find.byKey(const ValueKey('webhook-name')),
        'Door bell',
      );
      await tester.pumpAndSettle();
      await tapKey(tester, 'form-done');
      expect(engine.calls.where((c) => c.$1 == 'webhook.create').single.$2, {
        'name': 'Door bell',
      });
      expect(find.text('Copy the token now'), findsOneWidget);
      expect(find.text('tok_abc'), findsOneWidget);
      expect(
        find.text('http://127.0.0.1:38960/hook/door_bell'),
        findsOneWidget,
      );
      await tapKey(tester, 'webhook-copy-token');
      expect(find.text('Token copied'), findsOneWidget);
      await tapKey(tester, 'webhook-token-done');
      expect(find.text('tok_abc'), findsNothing);
    });

    testWidgets('a new token asks first, and removing confirms', (
      tester,
    ) async {
      engine.answers['webhook.list'] = listed([
        {
          'id': 'door_bell',
          'name': 'Door bell',
          'url': 'http://127.0.0.1:38960/hook/door_bell',
        },
      ]);
      engine.answers['webhook.rotate'] = {
        'ok': true,
        'url': 'http://127.0.0.1:38960/hook/door_bell',
        'token': 'tok_new',
      };
      await pumpScreen(tester, engine, const WebhooksPage());
      expect(find.textContaining('not called yet'), findsOneWidget);
      await tapKey(tester, 'webhook-rotate-door_bell');
      await tapKey(tester, 'confirm');
      expect(find.text('tok_new'), findsOneWidget);
      await tapKey(tester, 'webhook-token-done');
      await tapKey(tester, 'webhook-remove-door_bell');
      await tapKey(tester, 'confirm');
      expect(engine.calls.where((c) => c.$1 == 'webhook.remove').single.$2, {
        'id': 'door_bell',
      });
    });

    testWidgets('a phone says webhooks are made on the hub', (tester) async {
      engine.answers['webhook.list'] = listed([]);
      engine.answers['webhook.create'] = {
        'ok': false,
        'error': {
          'type': 'invalid',
          'message':
              'Webhooks run on the hub. Connect this phone to your hub, then '
              'add one there',
        },
      };
      await pumpScreen(tester, engine, const WebhooksPage());
      await tapKey(tester, 'webhook-add');
      await tester.enterText(
        find.byKey(const ValueKey('webhook-name')),
        'Door bell',
      );
      await tester.pumpAndSettle();
      await tapKey(tester, 'form-done');
      expect(find.textContaining('run on the hub'), findsOneWidget);
    });
  });

  test('both pages open by link', () {
    expect(ShellLink.parse('/settings/mqtt'), const MqttLink());
    expect(
      ShellLink.parse('omniflow://open/settings/webhooks'),
      const WebhooksLink(),
    );
  });
}
