import 'dart:async';
import 'dart:io';

import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:omniflow_engine/src/api/hub_phone_session.dart'
    show phoneCommandRefusal;
import 'package:omniflow_engine/src/api/mqtt_brokers.dart'
    show mqttBrokerSecretKey;
import 'package:test/test.dart';

import '../devices/fake_mdns.dart';
import '../support/mini_broker.dart';

/// The home's brokers, the message trigger, the publish step and the topic
/// browser, against a broker on loopback.
void main() {
  late MiniBroker broker;
  late Directory home;
  late OmniEngine engine;
  late InMemorySecretStore secrets;
  final events = <Map<String, Object?>>[];
  final published = <(String, String)>[];

  Future<void> openEngine() async {
    engine = await OmniEngine.open(
      home: home,
      secrets: secrets,
      mdns: MdnsDiscovery(client: () => FakeMdns(const [])),
    );
    engine.events.listen(events.add);
  }

  setUp(() async {
    broker = await MiniBroker.start();
    broker.published.listen(published.add);
    events.clear();
    published.clear();
    secrets = InMemorySecretStore();
    home = await Directory.systemTemp.createTemp('omni_brokers');
    await openEngine();
  });

  tearDown(() async {
    await engine.close();
    await broker.close();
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

  Future<Map<String, Object?>> fails(
    String command, [
    Map<String, Object?> args = const {},
  ]) async {
    final r = await engine.handle(command, args);
    expect(r['ok'], isFalse, reason: '$command -> $r');
    return r['error'] as Map<String, Object?>;
  }

  Future<void> until(bool Function() done, {String? why}) async {
    for (var i = 0; i < 100 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    expect(done(), isTrue, reason: why);
  }

  Future<Object?> global(String name) async =>
      ((await ok('var.list'))['variables'] as Map)[name];

  Future<void> addBroker() => ok('mqtt.broker.save', {
    'name': 'Home broker',
    'host': '127.0.0.1',
    'port': broker.port,
  });

  test(
    'a broker is saved, listed with no password, and is the default',
    () async {
      await addBroker();
      final brokers = (await ok('mqtt.broker.list'))['brokers'] as List;
      expect(brokers.single, {
        'id': 'home_broker',
        'name': 'Home broker',
        'host': '127.0.0.1',
        'port': broker.port,
        'tls': false,
        'hasPassword': false,
        'isDefault': true,
        'connected': false,
      });
      await ok('mqtt.broker.password', {'id': 'home_broker', 'password': 'pw'});
      expect(await secrets.read(mqttBrokerSecretKey('home_broker')), 'pw');
      final again = (await ok('mqtt.broker.list'))['brokers'] as List;
      expect((again.single as Map)['hasPassword'], isTrue);
      // A second one gets its own id and is not the default.
      final second = await ok('mqtt.broker.save', {
        'name': 'Home broker',
        'host': 'broker.local',
      });
      expect((second['broker'] as Map)['id'], 'home_broker_2');
      expect((second['broker'] as Map)['isDefault'], isFalse);
      await ok('mqtt.broker.remove', {'id': 'home_broker'});
      expect(await secrets.read(mqttBrokerSecretKey('home_broker')), isNull);
      final left = (await ok('mqtt.broker.list'))['brokers'] as List;
      expect((left.single as Map)['isDefault'], isTrue);
      expect(
        (await fails('mqtt.broker.save', {
          'name': 'x',
          'host': 'a b',
        }))['message'],
        contains('address'),
      );
    },
  );

  test(
    'a message trigger starts its automation, and its publish step sends',
    () async {
      await addBroker();
      // Kept on the broker before the rule listens: a kept message is not
      // something happening, so it must not start the rule.
      broker.inject('home/hall/door', '{"state": "open"}', retain: true);
      await ok('automation.save', {
        'form': 'rule',
        'trusted': true,
        'spec': {
          'name': 'Door opened',
          'when': [
            {'mqtt': 'home/+/door', 'path': 'state', 'value': 'open'},
          ],
          'then': [
            {
              'set': {'var': r'$DoorTopic', 'value': '{{msg.topic}}'},
            },
            {
              'publish': {
                'topic': 'home/alarm',
                'payload': 'door {{msg.value}} on {{msg.topic}}',
                'retain': true,
              },
            },
          ],
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(await global('DoorTopic'), isNull);
      broker.inject('home/hall/door', '{"state": "closed"}');
      broker.inject('home/back/door', '{"state": "open"}');
      await until(
        () => published.contains(('home/alarm', 'door open on home/back/door')),
        why: 'the publish step reaches the broker',
      );
      expect(await global('DoorTopic'), 'home/back/door');
      final log = (await ok('automation.log', {'id': 'door_opened'}))['runs'];
      expect((log as List), hasLength(1));
      // The words come from the engine.
      final list = (await ok('automation.list'))['automations'] as List;
      final row = list.cast<Map>().firstWhere((a) => a['id'] == 'door_opened');
      expect(
        '${row['summary'] ?? row['sentence']}',
        contains('a message arrives on home/+/door'),
      );
    },
  );

  test(
    'a rule naming a broker that is not there is refused at its path',
    () async {
      final none = await fails('automation.save', {
        'form': 'rule',
        'spec': {
          'name': 'No broker',
          'when': [
            {'mqtt': 'a/b'},
          ],
          'then': ['wait:1s'],
        },
      });
      expect('${none['issues']}', contains('add a broker first'));
      await addBroker();
      final wrong = await fails('automation.save', {
        'form': 'rule',
        'spec': {
          'name': 'Wrong broker',
          'when': ['manual'],
          'then': [
            {
              'publish': {'topic': 'a', 'broker': 'nope'},
            },
          ],
        },
      });
      expect(wrong['issues'], [
        {
          'path': 'then[0].publish.broker',
          'message': 'there is no broker nope',
        },
      ]);
    },
  );

  test(
    'the browser shows topics, publishes and clears a kept message',
    () async {
      await addBroker();
      broker.inject('home/kept', 'on', retain: true);
      final started = await ok('mqtt.browse.start');
      expect(started['connected'], isTrue);
      broker.inject('home/live/temp', '21.5');
      Future<List<Map>> topics() async =>
          ((await ok('mqtt.browse.tree'))['topics'] as List).cast<Map>();
      await until(() => events.any((e) => e['event'] == 'mqtt.message'));
      await until(() => events.any((e) => e['topic'] == 'home/live/temp'));
      final tree = await topics();
      expect(
        tree.map((t) => t['topic']),
        containsAll(['home/kept', 'home/live/temp']),
      );
      expect(
        tree.firstWhere((t) => t['topic'] == 'home/kept')['retained'],
        isTrue,
      );
      await ok('mqtt.publish', {
        'topic': 'home/lamp/set',
        'payload': {'on': true},
      });
      await until(() => published.contains(('home/lamp/set', '{"on":true}')));
      await ok('mqtt.retained.clear', {'topic': 'home/kept'});
      await until(() => published.contains(('home/kept', '')));
      expect(
        (await topics()).map((t) => t['topic']),
        isNot(contains('home/kept')),
      );
      // Browsing again, the broker no longer keeps it.
      await ok('mqtt.browse.stop');
      expect(await topics(), isEmpty);
      await ok('mqtt.browse.start');
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(
        (await topics()).map((t) => t['topic']),
        isNot(contains('home/kept')),
      );
      expect(
        (await fails('mqtt.publish', {'topic': 'home/+'}))['message'],
        contains('no + or #'),
      );
    },
  );

  test(
    'a backup keeps the brokers, never a password, and its rules come back',
    () async {
      await addBroker();
      await ok('mqtt.broker.password', {'id': 'home_broker', 'password': 'pw'});
      await ok('automation.save', {
        'form': 'rule',
        'trusted': true,
        'spec': {
          'name': 'Relay',
          'when': [
            {'mqtt': 'in/topic'},
          ],
          'then': [
            {
              'publish': {'topic': 'out/topic', 'payload': 'seen'},
            },
          ],
        },
      });
      final backup = (await ok('config.export'))['backup'] as Map;
      expect(backup['mqtt'], {
        'brokers': [
          {
            'id': 'home_broker',
            'name': 'Home broker',
            'host': '127.0.0.1',
            'port': broker.port,
            'tls': false,
          },
        ],
        'default': 'home_broker',
      });
      final other = await Directory.systemTemp.createTemp('omni_brokers_b');
      final fresh = await OmniEngine.open(
        home: other,
        secrets: InMemorySecretStore(),
        mdns: MdnsDiscovery(client: () => FakeMdns(const [])),
      );
      try {
        final imported = await fresh.handle('config.import', {
          'backup': backup,
        });
        expect(imported['ok'], isTrue, reason: '$imported');
        final brokers =
            ((await fresh.handle('mqtt.broker.list', {}))['brokers'] as List)
                .cast<Map>();
        expect(brokers.single['id'], 'home_broker');
        expect(brokers.single['hasPassword'], isFalse);
        final rule = await fresh.handle('automation.get', {'id': 'relay'});
        expect(rule['ok'], isTrue, reason: '$rule');
      } finally {
        await fresh.close();
        await other.delete(recursive: true);
      }
    },
  );

  test('a broker that asks for a password uses the stored one', () async {
    final locked = await MiniBroker.start(username: 'omni', password: 'right');
    try {
      await ok('mqtt.broker.save', {
        'id': 'locked',
        'name': 'Locked',
        'host': '127.0.0.1',
        'port': locked.port,
        'username': 'omni',
      });
      await ok('mqtt.broker.password', {'id': 'locked', 'password': 'wrong'});
      final refused = await ok('mqtt.browse.start', {'broker': 'locked'});
      expect(refused['connected'], isFalse);
      expect('${refused['problem']}', contains('user name or password'));
      await ok('mqtt.broker.password', {'id': 'locked', 'password': 'right'});
      final open = await ok('mqtt.browse.start', {'broker': 'locked'});
      expect(open['connected'], isTrue);
    } finally {
      await locked.close();
    }
  });

  test('the brokers survive a restart, and agents and phones are kept to their part', () async {
    await addBroker();
    await engine.close();
    await openEngine();
    final brokers = (await ok('mqtt.broker.list'))['brokers'] as List;
    expect((brokers.single as Map)['id'], 'home_broker');
    expect(
      agentRefusal('mqtt.broker.password', const {}, AgentAccess.setup),
      contains('for the user only'),
    );
    expect(
      agentRefusal('mqtt.retained.clear', const {}, AgentAccess.setup),
      contains('for the user only'),
    );
    expect(
      agentRefusal('mqtt.broker.list', const {}, AgentAccess.read),
      isNull,
    );
    expect(
      agentRefusal('mqtt.browse.start', const {}, AgentAccess.read),
      contains('needs the user to allow'),
    );
    expect(agentRefusal('mqtt.publish', const {}, AgentAccess.setup), isNull);
    expect(phoneCommandRefusal('mqtt.broker.password'), isNull);
    expect(phoneCommandRefusal('mqtt.retained.clear'), isNull);
  });
}
