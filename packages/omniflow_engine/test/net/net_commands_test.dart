import 'dart:async';
import 'dart:io';

import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:omniflow_engine/src/api/hub_phone_session.dart'
    show phoneCommandRefusal;
import 'package:omniflow_engine/src/net/wifi_channels.dart';
import 'package:test/test.dart';

import '../devices/fake_mdns.dart';
import '../support/fake_net.dart';

const _box = {
  'schemaVersion': 1,
  'id': 'test_box',
  'name': 'Test box',
  'category': 'computer',
  'transport': {'type': 'virtual'},
  'capabilities': [
    {
      'id': 'power',
      'type': 'toggle',
      'label': 'Power',
      'command': {'set': 'power', 'value': '{{value}}'},
      'stateJsonPath': r'$.power',
    },
  ],
};

void main() {
  late Directory home;
  late OmniEngine engine;
  late FakeNet net;
  late FakeSpeedServer speed;
  late List<Map<String, Object?>> events;
  late StreamSubscription<Map<String, Object?>> sub;

  Future<OmniEngine> open() => OmniEngine.open(
    home: home,
    secrets: InMemorySecretStore(),
    mdns: MdnsDiscovery(client: () => FakeMdns(const [])),
    net: net,
    speedServer: (_) => speed,
  );

  Future<Map<String, Object?>> ok(
    String command, [
    Map<String, Object?> args = const {},
  ]) async {
    final r = await engine.handle(command, args);
    expect(r['ok'], isTrue, reason: '$command: $r');
    return r;
  }

  Future<Map<String, Object?>> fails(
    String command,
    Map<String, Object?> args,
  ) async {
    final r = await engine.handle(command, args);
    expect(r['ok'], isFalse, reason: '$command: $r');
    return r['error'] as Map<String, Object?>;
  }

  setUp(() async {
    home = await Directory.systemTemp.createTemp('omni_net');
    net = FakeNet(
      hosts: {
        '192.168.1.1': FakeHost(
          mac: 'A0:B1:C2:D3:E4:F5',
          open: {53, 80},
          dns: 'router.lan',
        ),
        '192.168.1.40': FakeHost(
          mac: 'B8:27:EB:00:00:40',
          open: {22, 445},
          mdns: 'nas',
        ),
      },
    );
    speed = FakeSpeedServer();
    engine = await open();
    events = [];
    sub = engine.events.listen(events.add);
    await ok('driver.register', {'manifest': _box});
    await ok('device.add', {
      'id': 'nas',
      'name': 'The NAS',
      'driver': 'test_box',
      'host': '192.168.1.40',
    });
  });

  tearDown(() async {
    await sub.cancel();
    await engine.close();
    await home.delete(recursive: true);
  });

  group('the scanner', () {
    test('lists each device with its name, maker, ports and thing', () async {
      final r = await ok('net.scan');
      expect(r['method'], 'icmp');
      expect(r['macs'], isTrue);
      final devices = (r['devices'] as List).cast<Map>();
      final by = {for (final d in devices) d['address']: d};
      expect(by.keys, ['192.168.1.1', '192.168.1.20', '192.168.1.40']);
      final nas = by['192.168.1.40']!;
      expect(nas['name'], 'nas');
      expect(nas['maker'], 'Raspberry Pi Foundation');
      expect(nas['thing'], {'id': 'nas', 'name': 'The NAS'});
      expect((nas['ports'] as List).map((p) => (p as Map)['port']), [22, 445]);
      expect(by['192.168.1.1']!['thing'], isNull);
      expect(by['192.168.1.1']!['name'], 'router.lan');
      expect(by['192.168.1.20']!['self'], isTrue);
      // The first scan learns what is there and calls nothing new.
      expect(r['new'], 0);
      expect(events.where((e) => e['event'] == 'net.deviceJoined'), isEmpty);
      expect(events.where((e) => e['event'] == 'net.scanProgress'), isNotEmpty);
    });

    test('a device that joins later is an event a rule can start on', () async {
      await ok('net.scan', {'ports': false});
      await ok('net.alerts.set', {'on': true});
      final rule = await ok('automation.get', {'id': 'network_new_device'});
      expect('${rule['spec']}', contains('network.new_device'));
      net.hosts['192.168.1.77'] = FakeHost(
        mac: 'DA:A1:19:00:00:77',
        mdns: 'Asha-iPhone',
      );
      final r = await ok('net.scan', {'ports': false});
      expect(r['new'], 1);
      final joined = events.firstWhere((e) => e['event'] == 'net.deviceJoined');
      final device = joined['device'] as Map;
      expect(device['address'], '192.168.1.77');
      expect(device['privateMac'], isTrue);
      expect(device['maker'], isNull);
      final raised = events.firstWhere((e) => e['event'] == 'thing.event');
      expect(raised['thing'], 'network');
      expect(raised['key'], 'new_device');
      expect((raised['payload'] as Map)['label'], 'Asha-iPhone, 192.168.1.77');
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final log = await ok('automation.log', {'id': 'network_new_device'});
      expect(log['runs'] as List, isNotEmpty);
      // Seen again, it is not new.
      events.clear();
      expect((await ok('net.scan', {'ports': false}))['new'], 0);
      expect(events.where((e) => e['event'] == 'net.deviceJoined'), isEmpty);
    });

    test('it remembers devices across a restart, and forgets', () async {
      await ok('net.scan', {'ports': false});
      await sub.cancel();
      await engine.close();
      engine = await open();
      sub = engine.events.listen(events.add);
      final devices = (await ok('net.devices'))['devices'] as List;
      expect(devices, hasLength(3));
      await ok('net.forget', {'key': 'B8:27:EB:00:00:40'});
      expect((await ok('net.devices'))['devices'] as List, hasLength(2));
      expect((await fails('net.forget', {'key': 'nope'}))['type'], 'not_found');
      await ok('net.forget', {'all': true});
      expect((await ok('net.devices'))['devices'] as List, isEmpty);
    });

    test('a subnet must be a home network of a sane size', () async {
      expect(
        (await fails('net.scan', {'subnet': '8.8.8.0/24'}))['message'],
        contains('home network'),
      );
      expect(
        (await fails('net.scan', {'subnet': '10.0.0.0/16'}))['type'],
        'invalid',
      );
    });

    test('says when this platform cannot read MACs', () async {
      net.arp = false;
      final r = await ok('net.networks');
      expect(r['macs'], isFalse);
      expect(r['macsWhy'], contains('Android'));
    });
  });

  group('ping and port check', () {
    test('pings a thing by its address', () async {
      final r = await ok('net.ping', {'id': 'nas', 'count': 2});
      expect(r['method'], 'icmp');
      expect(r['answered'], 2);
      expect(r['averageMs'], 3);
    });

    test('without ICMP it times a TCP knock', () async {
      net.icmp = false;
      final r = await ok('net.ping', {'address': '192.168.1.40', 'count': 1});
      expect(r['method'], 'tcp');
      expect(r['answered'], 1);
      final none = await ok('net.ping', {
        'address': '192.168.1.99',
        'count': 1,
      });
      expect(none['answered'], 0);
      expect(none.containsKey('averageMs'), isFalse);
    });

    test('says open, closed and no answer, and keeps to its timeout', () async {
      net.hang.add(9999);
      final watch = Stopwatch()..start();
      final r = await ok('net.ports', {
        'id': 'nas',
        'ports': [22, 23, 9999],
        'timeoutMs': 150,
      });
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
      expect(r['timeoutMs'], 150);
      expect(
        [for (final p in r['ports'] as List) ((p as Map)['port'], p['state'])],
        [(22, 'open'), (23, 'closed'), (9999, 'no_answer')],
      );
    });

    test('checks devices on the home network only', () async {
      expect(
        (await fails('net.ports', {'address': '8.8.8.8'}))['message'],
        contains('own network'),
      );
      expect(
        (await fails('net.ports', {
          'address': '192.168.1.40',
          'ports': List.generate(65, (i) => i + 1),
        }))['type'],
        'invalid',
      );
    });
  });

  group('Wake-on-LAN', () {
    test('wakes a thing by the MAC the scan learned', () async {
      await ok('net.scan', {'ports': false});
      final r = await ok('net.wake', {'id': 'nas'});
      expect(r['mac'], 'B8:27:EB:00:00:40');
      final (packet, directed) = net.wakes.single;
      expect(packet, hasLength(102));
      expect(packet.sublist(0, 6), List.filled(6, 0xFF));
      expect(packet.sublist(6, 12), [0xB8, 0x27, 0xEB, 0, 0, 0x40]);
      expect(directed?.address, '192.168.1.255');
    });

    test('a thing with no MAC says how to give it one', () async {
      expect(
        (await fails('net.wake', {'id': 'nas'}))['message'],
        contains('no MAC address'),
      );
      await ok('net.mac.set', {'id': 'nas', 'mac': 'aa-bb-cc-dd-ee-ff'});
      expect((await ok('net.wake', {'id': 'nas'}))['mac'], 'AA:BB:CC:DD:EE:FF');
      expect(
        (await fails('net.mac.set', {'id': 'nas', 'mac': 'x'}))['type'],
        'invalid',
      );
      expect((await fails('net.wake', {'mac': 'nope'}))['type'], 'invalid');
    });

    test('an automation step wakes it', () async {
      await ok('net.mac.set', {'id': 'nas', 'mac': 'AA:BB:CC:DD:EE:FF'});
      await ok('automation.save', {
        'form': 'rule',
        'trusted': true,
        'spec': {
          'id': 'wake_nas',
          'name': 'Wake the NAS',
          'when': [
            {'time': '07:00'},
          ],
          'then': [
            {
              'do': 'network.wake',
              'params': {'device': 'nas'},
            },
          ],
        },
      });
      final list = await ok('automation.list');
      final row = (list['automations'] as List).cast<Map>().firstWhere(
        (a) => a['id'] == 'wake_nas',
      );
      expect('${row['sentence']}', contains('wake The NAS'));
      await ok('automation.run', {'id': 'wake_nas'});
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(net.wakes, hasLength(1));
    });
  });

  group('watching a device answer', () {
    test('writes reachable, which a rule can start on', () async {
      final r = await ok('net.watch', {'id': 'nas', 'on': true});
      expect(r['reachable'], isTrue);
      var nas = (await ok('device.get', {'id': 'nas'}))['device'] as Map;
      expect((nas['state'] as Map)['reachable'], isTrue);
      await ok('automation.save', {
        'form': 'rule',
        'trusted': true,
        'spec': {
          'id': 'nas_down',
          'name': 'NAS down',
          'when': [
            {
              'on': 'nas.reachable',
              'change': {'to': false},
            },
          ],
          'then': ['notify:The NAS stopped answering'],
        },
      });
      net.hosts.remove('192.168.1.40');
      expect((await ok('net.watch.check'))['checked'], 1);
      nas = (await ok('device.get', {'id': 'nas'}))['device'] as Map;
      expect((nas['state'] as Map)['reachable'], isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final history = await ok('device.history', {'id': 'nas'});
      expect('${history['entries'] ?? history}', contains('online'));
      final log = await ok('automation.log', {'id': 'nas_down'});
      expect(log['runs'] as List, isNotEmpty);
      final settings = await ok('net.settings');
      final thing = (settings['things'] as List).cast<Map>().firstWhere(
        (t) => t['id'] == 'nas',
      );
      expect(thing['watched'], isTrue);
      expect(thing['reachable'], isFalse);
      await ok('net.watch', {'id': 'nas', 'on': false});
    });
  });

  group('the speed test', () {
    test('runs, keeps a history and says each stage', () async {
      final r = await ok('net.speed');
      expect(r['downloadMbps'], 100);
      expect(r['uploadMbps'], 20);
      expect(r['latencyMs'], 20);
      expect(speed.closed, isTrue);
      expect(
        [
          for (final e in events)
            if (e['event'] == 'net.speedStage') e['stage'],
        ],
        ['latency', 'download', 'upload'],
      );
      await ok('net.speed');
      final h = await ok('net.speed.history');
      expect(h['results'] as List, hasLength(2));
      expect(h['server'], 'https://speed.cloudflare.com');
    });

    test('a server that does not answer says so plainly', () async {
      speed = FakeSpeedServer(fail: true);
      final e = await fails('net.speed', const {});
      expect(e['type'], 'unreachable');
      expect(e['message'], contains('internet'));
    });

    test('runs on a schedule the user sets, as an automation', () async {
      await ok('net.speed.schedule.set', {
        'at': '03:00',
        'days': ['mon', 'thu'],
      });
      var s = await ok('net.settings');
      expect(s['speedSchedule'], {
        'at': '03:00',
        'days': ['mon', 'thu'],
      });
      await ok('automation.run', {'id': 'network_speed_test'});
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect((await ok('net.speed.history'))['results'] as List, hasLength(1));
      await ok('net.speed.schedule.set', {});
      s = await ok('net.settings');
      expect(s.containsKey('speedSchedule'), isFalse);
    });

    test('the server can be another one, a web address only', () async {
      await ok('net.settings.set', {'speedServer': 'http://192.168.1.5:8080'});
      expect(
        (await ok('net.settings'))['speedServer'],
        'http://192.168.1.5:8080',
      );
      expect(
        (await fails('net.settings.set', {'speedServer': 'ftp://x'}))['type'],
        'invalid',
      );
      expect(
        (await fails('net.settings.set', {'scanEveryMinutes': 1}))['message'],
        contains('polite'),
      );
    });
  });

  group('Wi-Fi channels', () {
    test('advises on the networks the phone passes in', () async {
      final r = await ok('net.wifi', {
        'networks': [
          {'ssid': 'Home', 'frequency': 2437, 'level': -45, 'current': true},
          {'ssid': 'Next door', 'frequency': 2437, 'level': -60},
          {'ssid': 'Cafe', 'frequency': 2412, 'level': -55},
          {'ssid': 'Broken', 'frequency': 1},
        ],
      });
      expect(r['supported'], isTrue);
      expect(r['networks'] as List, hasLength(3));
      final band = (r['bands'] as List).single as Map;
      expect(band['band'], '2.4 GHz');
      expect(band['suggestion'], 11);
    });

    test('says plainly where the system does not allow a scan', () async {
      net.wifi = const WifiScanResult.unsupported(
        'iOS does not let apps list the Wi-Fi networks around it',
      );
      final r = await ok('net.wifi');
      expect(r['supported'], isFalse);
      expect(r['why'], contains('iOS'));
    });
  });

  group('agents', () {
    test('never see the scanner, and wake only at setup', () async {
      for (final command in [
        'net.scan',
        'net.devices',
        'net.ports',
        'net.ping',
        'net.wifi',
        'net.speed',
      ]) {
        final r = await engine.handle('agent.call', {
          'command': command,
          'args': const <String, Object?>{},
        });
        expect((r['error'] as Map)['type'], 'needs_user', reason: command);
        expect(
          '${(r['error'] as Map)['message']}',
          contains('for the user only'),
        );
      }
      expect(
        agentRefusal('net.wake', const {'id': 'nas'}, AgentAccess.read),
        contains('Set up everything'),
      );
      expect(
        agentRefusal('net.wake', const {'id': 'nas'}, AgentAccess.setup),
        isNull,
      );
      expect(
        agentRefusal('net.scan', const {}, AgentAccess.setup),
        contains('for the user only'),
      );
      // At read, a joined device's details are left out of what an agent
      // reads.
      final view = agentReadView({
        'key': 'new_device',
        'payload': {'mac': 'B8:27:EB:00:00:40'},
      }, AgentAccess.read);
      expect((view as Map)['payload'], isEmpty);
    });

    test('a phone on the hub may use them', () {
      expect(phoneCommandRefusal('net.scan'), isNull);
      expect(phoneCommandRefusal('net.wifi'), isNull);
      expect(phoneCommandRefusal('net.wake'), isNull);
    });
  });
}
