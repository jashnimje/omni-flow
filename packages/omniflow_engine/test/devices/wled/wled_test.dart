import 'dart:convert';
import 'dart:io';

import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:omniflow_engine/src/devices/wled/wled_commands.dart';
import 'package:omniflow_engine/src/manifest/built_in_drivers.g.dart';
import 'package:test/test.dart';

import '../fake_mdns.dart';
import 'fake_wled.dart';

String driverSource(String file) =>
    File('../../drivers/$file').readAsStringSync();

void main() {
  test('the wled manifest parses', () {
    final m = DriverManifest.parseJson(driverSource('wled.omni_driver.json'));
    expect(m.id, 'wled');
    expect(m.transport.type, TransportType.http);
    expect(httpTransportIssues(m), isEmpty);
    expect(m.capabilities.map((c) => c.id), [
      'power',
      'brightness',
      'rgb',
      'effect',
      'palette',
      'preset',
      'segment',
    ]);
    expect(m.discovery.single.config['service'], '_wled._tcp');
  });

  group('wled', () {
    late FakeWled fake;
    late InMemoryDeviceStore store;
    late DeviceService service;
    late WledCommands wled;

    setUp(() async {
      fake = await FakeWled.start();
      store = InMemoryDeviceStore();
      service = DeviceService(
        registry: DriverRegistry.withBuiltIns(
          sources: {
            ...builtInDriverSources,
            'wled.omni_driver.json': driverSource('wled.omni_driver.json'),
          },
        ),
        store: store,
        channels: {TransportType.http: HttpChannel(tap: PacketTap())},
      );
      wled = WledCommands(service);
      await store.put(
        Device(
          id: 'strip',
          name: 'Desk strip',
          driverId: 'wled',
          host: InternetAddress.loopbackIPv4.address,
          port: fake.port,
        ),
      );
    });

    tearDown(() => fake.close());

    test('a poll reads the state and lifts the first segment', () async {
      final d = await service.refreshState('strip');
      expect(d.state['on'], true);
      expect(d.state['bri'], 128);
      expect(d.state['fx'], 0);
      expect(d.state['pal'], 0);
      expect(d.state['sx'], 128);
      expect(d.state['col'], [
        [255, 160, 0],
        [0, 0, 0],
        [0, 0, 0],
      ]);
      expect(fake.gets, ['/json/state', '/json/state']);
    });

    test('power, brightness and zero brightness', () async {
      await service.invoke('strip', 'power', {'value': false});
      expect(fake.posts.last, {'on': false});
      expect(fake.state['on'], false);
      await service.invoke('strip', 'brightness', {'value': 200});
      expect(fake.posts.last, {'on': true, 'bri': 200});
      expect(fake.state['bri'], 200);
      await service.invoke('strip', 'brightness', {'value': 0});
      expect(fake.posts.last, {'on': false});
      final d = await service.device('strip');
      expect(d!.state['on'], false);
    });

    test('colour goes to segment 0 as an rgb triple', () async {
      await service.invoke('strip', 'rgb', {'r': 10, 'g': 20, 'b': 30});
      expect(fake.posts.last, {
        'on': true,
        'seg': [
          {
            'id': 0,
            'col': [
              [10, 20, 30],
            ],
          },
        ],
      });
      expect((fake.segment(0)['col'] as List).first, [10, 20, 30]);
      expect((fake.segment(0)['col'] as List)[1], [0, 0, 0]);
    });

    test('an effect keeps speed and intensity unless they are given', () async {
      await service.invoke('strip', 'effect', {'value': 4});
      expect(fake.segment(0)['fx'], 4);
      expect(fake.segment(0)['sx'], 128);
      expect(fake.segment(0)['ix'], 128);
      expect((fake.posts.last['seg'] as List).single, {
        'id': 0,
        'fx': 4,
        'sx': -1,
        'ix': -1,
      });
      await service.invoke('strip', 'effect', {
        'value': 2,
        'sx': 40,
        'ix': 220,
      });
      expect(fake.segment(0)['fx'], 2);
      expect(fake.segment(0)['sx'], 40);
      expect(fake.segment(0)['ix'], 220);
      expect((await service.device('strip'))!.state['fx'], 2);
    });

    test('palette and preset', () async {
      await service.invoke('strip', 'palette', {'value': 2});
      expect(fake.segment(0)['pal'], 2);
      await service.invoke('strip', 'preset', {'value': 1});
      expect(fake.posts.last, {'ps': 1});
      expect(fake.state['bri'], 90);
      await expectLater(
        service.invoke('strip', 'preset', {'value': 0}),
        throwsA(isA<ValidationException>()),
      );
    });

    test('a segment changes only what is given', () async {
      await service.invoke('strip', 'segment', {'id': 1, 'on': true});
      final shelf = fake.segment(1);
      expect(shelf['on'], true);
      expect(shelf['bri'], 200);
      expect(shelf['fx'], 9);
      expect((shelf['col'] as List).first, [0, 0, 255]);
      await service.invoke('strip', 'segment', {
        'id': 1,
        'color': 'FF8000',
        'bri': 50,
        'fx': 3,
      });
      expect(shelf['on'], true);
      expect(shelf['bri'], 50);
      expect(shelf['fx'], 3);
      expect((shelf['col'] as List).first, [255, 128, 0]);
      expect(fake.segment(0)['fx'], 0);
      await expectLater(
        service.invoke('strip', 'segment', {'id': 1, 'color': 'red'}),
        throwsA(isA<ValidationException>()),
      );
    });

    test('wled.info names effects, palettes, presets and segments', () async {
      final info = await wled.info({'id': 'strip'});
      expect(info['effects'], [
        {'id': 0, 'name': 'Solid'},
        {'id': 1, 'name': 'Blink'},
        {'id': 2, 'name': 'Breathe'},
        {'id': 4, 'name': 'Rainbow'},
      ]);
      expect((info['palettes'] as List).length, 3);
      expect(info['presets'], [
        {'id': 1, 'name': 'Evening'},
        {'id': 2, 'name': 'Movie'},
        {'id': 3, 'name': 'Preset 3'},
      ]);
      final segments = (info['segments'] as List).cast<Map>();
      expect(segments.map((s) => s['id']), [0, 1]);
      expect(segments[1]['name'], 'Shelf');
      expect(segments[1]['start'], 30);
      expect(segments[1]['stop'], 60);
      expect(segments[1]['pal'], 2);
      expect(info['version'], '0.14.4');
      expect(info['leds'], 60);
      expect(info['mac'], 'a4cf12fdaea9');
      expect((await service.device('strip'))!.stableId, 'a4cf12fdaea9');
      expect(jsonEncode(info), isNot(contains('RSVD')));
    });

    test('wled.info without presets.json still answers', () async {
      fake.presetsMissing = true;
      final info = await wled.info({'id': 'strip'});
      expect(info['presets'], isEmpty);
      expect((info['effects'] as List), isNotEmpty);
    });

    test('wled.info refuses a device of another driver', () async {
      await store.put(
        const Device(
          id: 'plug',
          name: 'Plug',
          driverId: 'shelly_plus_switch',
          host: '127.0.0.1',
        ),
      );
      await expectLater(
        wled.info({'id': 'plug'}),
        throwsA(isA<ApiError>().having((e) => e.type, 'type', 'invalid')),
      );
      await expectLater(
        wled.info({'id': 'nope'}),
        throwsA(isA<ApiError>().having((e) => e.type, 'type', 'not_found')),
      );
    });
  });

  test('mDNS discovery finds a WLED device by its TXT mac', () async {
    final registry = DriverRegistry.withBuiltIns(
      sources: {
        ...builtInDriverSources,
        'wled.omni_driver.json': driverSource('wled.omni_driver.json'),
      },
    );
    final udp = await UdpTransport.bind();
    addTearDown(udp.close);
    final mdns = FakeMdns([
      ptr('_wled._tcp', 'wled-desk._wled._tcp.local'),
      srv('wled-desk._wled._tcp.local', 'wled-desk.local', 80),
      a('wled-desk.local', '192.168.1.60'),
      txt('wled-desk._wled._tcp.local', ['mac=a4cf12fdaea9']),
    ]);
    final discovery = DeviceDiscovery(
      udp: UdpDiscovery(udp, targets: () async => const []),
      mdns: MdnsDiscovery(client: () => mdns),
    );
    final hits = await discovery.discover(
      registry['wled']!,
      window: const Duration(milliseconds: 100),
    );
    expect(hits.single.host, '192.168.1.60');
    expect(hits.single.stableId, 'a4cf12fdaea9');
  });
}
