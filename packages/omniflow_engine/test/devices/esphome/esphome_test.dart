import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:omniflow_engine/src/devices/esphome/esphome_api.dart';
import 'package:omniflow_engine/src/devices/esphome/esphome_channel.dart';
import 'package:omniflow_engine/src/devices/esphome/esphome_commands.dart';
import 'package:omniflow_engine/src/devices/esphome/esphome_manifest.dart';
import 'package:omniflow_engine/src/manifest/built_in_drivers.g.dart';
import 'package:test/test.dart';

import '../fake_mdns.dart';
import 'fake_esphome.dart';

String driverSource(String file) =>
    File('../../drivers/$file').readAsStringSync();

DriverRegistry registry() => DriverRegistry.withBuiltIns(
  sources: {
    ...builtInDriverSources,
    'esphome_device.omni_driver.json': driverSource(
      'esphome_device.omni_driver.json',
    ),
  },
);

final psk = Uint8List.fromList(List.generate(32, (i) => (i * 11 + 3) & 0xff));

void main() {
  test('the esphome_device manifest parses', () {
    final m = DriverManifest.parseJson(
      driverSource('esphome_device.omni_driver.json'),
    );
    expect(m.id, esphomeDriverId);
    expect(m.transport.type, TransportType.esphome);
    expect(m.transport.port, 6053);
    expect(m.discovery.single.config['service'], '_esphomelib._tcp');
    expect(m.settings.where((s) => s.secret).map((s) => s.key), [
      'noiseKey',
      'password',
    ]);
    expect(m.settings.first.problemWith(base64.encode(psk)), isNull);
    expect(m.settings.first.problemWith('short'), isNotNull);
  });

  group('the native API', () {
    late FakeEsphome fake;
    late InMemorySecretStore secrets;
    late InMemoryDeviceStore store;
    late EsphomeChannel channel;
    late DeviceService service;
    late EsphomeCommands esphome;
    late List<StreamSubscription<Object?>> wiring;

    Future<void> setUpWith({Uint8List? devicePsk, String password = ''}) async {
      fake = await FakeEsphome.start(psk: devicePsk, password: password);
      secrets = InMemorySecretStore();
      store = InMemoryDeviceStore();
      channel = EsphomeChannel(
        secrets: secrets,
        timeout: const Duration(seconds: 2),
        initialStates: const Duration(milliseconds: 500),
      );
      service = DeviceService(
        registry: registry(),
        store: store,
        channels: {TransportType.esphome: channel},
      );
      esphome = EsphomeCommands(service);
      // What the integrator wires in omni_engine.dart.
      wiring = [
        channel.pushes.listen((p) => service.applyPush(p.deviceId, p.body)),
        channel.listings.listen(esphome.saveListing),
      ];
      await store.put(
        Device(
          id: 'node',
          name: 'Kitchen node',
          driverId: esphomeDriverId,
          host: InternetAddress.loopbackIPv4.address,
          port: fake.port,
        ),
      );
    }

    tearDown(() async {
      for (final s in wiring) {
        await s.cancel();
      }
      await channel.close();
      await fake.close();
    });

    Future<void> settle() =>
        Future<void>.delayed(const Duration(milliseconds: 100));

    for (final encrypted in [false, true]) {
      final how = encrypted ? 'Noise' : 'plaintext';

      group(how, () {
        setUp(() async {
          await setUpWith(devicePsk: encrypted ? psk : null);
          if (encrypted) {
            await secrets.write(
              deviceSecretKey('node', 'noiseKey'),
              base64.encode(psk),
            );
          }
        });

        test('a poll connects, lists entities and reads every state', () async {
          final d = await service.refreshState('node');
          expect(d.state['online'], true);
          expect(d.state['relay'], false);
          expect(d.state['desk_light'], true);
          expect(d.state['desk_light_brightness'], 50);
          expect(d.state['desk_light_rgb'], [255, 128, 0]);
          expect(d.state['desk_light_color_temp'], 2703);
          expect(d.state['temperature'], 21.4);
          expect(d.state['door'], true);
          expect(d.state['status'], 'ok');
          expect(d.state['fan_speed'], 40);
          expect(d.state['mode'], 'auto');
          expect(fake.received.take(4), [1, 3, 9, 11]);
          expect(fake.received, contains(20));
          await settle();
          final saved = (await service.device('node'))!;
          expect(saved.stableId, 'a4cf12010203');
          final ids = manifestFor(
            registry(),
            saved,
          )!.capabilities.map((c) => '${c.id}:${c.type.wireName}');
          expect(ids, [
            'online:sensor',
            'relay:toggle',
            'desk_light:toggle',
            'desk_light_brightness:level',
            'desk_light_rgb:color_rgb',
            'desk_light_color_temp:color_temp',
            'temperature:sensor',
            'door:sensor',
            'status:sensor',
            'restart:action',
            'fan_speed:level',
            'mode:action',
          ]);
        });

        test(
          'commands reach the device and its pushes reach the state',
          () async {
            await service.refreshState('node');
            await settle();
            await service.invoke('node', 'relay', {'value': true});
            await settle();
            expect(fake.commands.last, {
              'switch': FakeEsphome.relay,
              'state': true,
            });
            expect((await service.device('node'))!.state['relay'], true);

            await service.invoke('node', 'desk_light_brightness', {
              'value': 25,
            });
            await settle();
            expect(fake.commands.last['state'], true);
            expect(fake.commands.last['brightness'], closeTo(0.25, 1e-6));
            expect(
              (await service.device('node'))!.state['desk_light_brightness'],
              25,
            );

            await service.invoke('node', 'desk_light_brightness', {'value': 0});
            await settle();
            expect(fake.commands.last, {
              'light': FakeEsphome.light,
              'state': false,
            });

            await service.invoke('node', 'desk_light_rgb', {
              'r': 0,
              'g': 255,
              'b': 51,
            });
            await settle();
            final rgb = fake.commands.last['rgb'] as List;
            expect(rgb[1], closeTo(1, 1e-6));
            expect(rgb[2], closeTo(0.2, 1e-6));
            expect(fake.commands.last['state'], true);

            await service.invoke('node', 'desk_light_color_temp', {
              'value': 4000,
            });
            await settle();
            expect(fake.commands.last['mireds'], closeTo(250, 1e-3));

            await service.invoke('node', 'restart', {});
            await service.invoke('node', 'fan_speed', {'value': 70});
            await service.invoke('node', 'mode', {'value': 'manual'});
            await settle();
            expect(fake.commands.reversed.take(3).toList().reversed, [
              {'button': FakeEsphome.restart},
              {'number': FakeEsphome.fanSpeed, 'state': 70.0},
              {'select': FakeEsphome.mode, 'state': 'manual'},
            ]);
            final state = (await service.device('node'))!.state;
            expect(state['fan_speed'], 70);
            expect(state['mode'], 'manual');
            await expectLater(
              service.invoke('node', 'mode', {'value': 'turbo'}),
              throwsA(isA<ValidationException>()),
            );

            fake.pushTemperature(23.5);
            await settle();
            expect((await service.device('node'))!.state['temperature'], 23.5);
            expect(fake.connections, 1);
          },
        );

        test('it answers the device ping and time, and marks a drop '
            'offline', () async {
          await service.refreshState('node');
          fake.askPingAndTime();
          await settle();
          expect(fake.pingsAnswered, 1);
          expect(fake.timeAsked, 1);
          fake.dropAll();
          await settle();
          expect((await service.device('node'))!.state['online'], false);
          final again = await service.refreshState('node');
          expect(again.state['online'], true);
          expect(fake.connections, 2);
        });

        test('esphome.info names the device and its entities', () async {
          final info = await esphome.info({'id': 'node'});
          expect(info['name'], 'kitchen-node');
          expect(info['friendlyName'], 'Kitchen node');
          expect(info['esphomeVersion'], '2025.6.0');
          expect(info['model'], 'esp32dev');
          expect(info['encrypted'], encrypted);
          final entities = (info['entities'] as List).cast<Map>();
          expect(entities.map((e) => e['capability']), [
            'relay',
            'desk_light',
            'temperature',
            'door',
            'status',
            'restart',
            'fan_speed',
            'mode',
          ]);
          expect(entities[1]['rgb'], true);
          expect(entities[1]['colorTemperature'], true);
          expect(entities[7]['options'], ['auto', 'manual']);
          expect(entities[2]['unit'], '°C');
        });
      });
    }

    test('a wrong encryption key is refused as the noiseKey secret', () async {
      await setUpWith(devicePsk: psk);
      await secrets.write(
        deviceSecretKey('node', 'noiseKey'),
        base64.encode(Uint8List(32)..[5] = 9),
      );
      await expectLater(
        service.refreshState('node'),
        throwsA(
          isA<SecretRejectedException>().having(
            (e) => e.secretKey,
            'secretKey',
            'noiseKey',
          ),
        ),
      );
    });

    test('a device that encrypts asks for its key', () async {
      await setUpWith(devicePsk: psk);
      await expectLater(
        service.refreshState('node'),
        throwsA(
          isA<SecretNeededException>().having(
            (e) => e.secretKey,
            'secretKey',
            'noiseKey',
          ),
        ),
      );
    });

    test('a changed key opens a new connection', () async {
      await setUpWith(devicePsk: psk);
      await secrets.write(
        deviceSecretKey('node', 'noiseKey'),
        base64.encode(psk),
      );
      await service.refreshState('node');
      expect(fake.connections, 1);
      await service.refreshState('node');
      expect(fake.connections, 1);
      await secrets.write(
        deviceSecretKey('node', 'noiseKey'),
        base64.encode(Uint8List(32)),
      );
      await expectLater(
        service.refreshState('node'),
        throwsA(isA<SecretRejectedException>()),
      );
      expect(fake.connections, 2);
    });

    test('the legacy password', () async {
      await setUpWith(password: 'hunter2');
      await expectLater(
        service.refreshState('node'),
        throwsA(
          isA<SecretNeededException>().having(
            (e) => e.secretKey,
            'secretKey',
            'password',
          ),
        ),
      );
      await secrets.write(deviceSecretKey('node', 'password'), 'hunter2');
      final d = await service.refreshState('node');
      expect(d.state['online'], true);
    });

    test('a noiseKey that is not base64 fails before connecting', () async {
      await setUpWith(devicePsk: psk);
      await secrets.write(deviceSecretKey('node', 'noiseKey'), 'not*base64');
      await expectLater(
        service.refreshState('node'),
        throwsA(isA<CommandFailedException>()),
      );
      expect(fake.connections, 0);
    });

    test('a device nobody answers for is a transport timeout', () async {
      await setUpWith();
      await store.put(
        const Device(
          id: 'gone',
          name: 'Gone',
          driverId: esphomeDriverId,
          host: '127.0.0.1',
          port: 1,
        ),
      );
      await expectLater(
        service.refreshState('gone'),
        throwsA(isA<TransportTimeoutException>()),
      );
    });
  });

  test('ListEntities entities round-trip through the device setting', () {
    const e = EsphomeEntity(
      kind: EsphomeKind.number,
      objectId: '2nd-Fan',
      key: 77,
      name: 'Second fan',
      min: 0.5,
      max: 3,
      step: 0.5,
    );
    final back = EsphomeEntity.fromJson(jsonDecode(jsonEncode(e.toJson())))!;
    expect(back.toJson(), e.toJson());
    expect(esphomeCapabilityId(back), 'e_2nd_fan');
    final caps = esphomeCapabilities(back);
    expect(caps.single.type, CapabilityType.level);
    expect(caps.single.params['value']!.integer, isFalse);
    expect(caps.single.params['value']!.min, 0.5);
  });

  test('mDNS discovery finds an ESPHome device by its TXT mac', () async {
    final udp = await UdpTransport.bind();
    addTearDown(udp.close);
    final discovery = DeviceDiscovery(
      udp: UdpDiscovery(udp, targets: () async => const []),
      mdns: MdnsDiscovery(
        client: () => FakeMdns([
          ptr('_esphomelib._tcp', 'kitchen-node._esphomelib._tcp.local'),
          srv(
            'kitchen-node._esphomelib._tcp.local',
            'kitchen-node.local',
            6053,
          ),
          a('kitchen-node.local', '192.168.1.70'),
          txt('kitchen-node._esphomelib._tcp.local', [
            'friendly_name=Kitchen node',
            'version=2025.6.0',
            'mac=a4cf12010203',
            'api_encryption=Noise_NNpsk0_25519_ChaChaPoly_SHA256',
          ]),
        ]),
      ),
    );
    final hits = await discovery.discover(
      registry()[esphomeDriverId]!,
      window: const Duration(milliseconds: 100),
    );
    expect(hits.single.host, '192.168.1.70');
    expect(hits.single.stableId, 'a4cf12010203');
  });
}
