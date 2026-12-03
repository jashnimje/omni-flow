import 'dart:convert';

import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:omniflow_engine/src/devices/tuya_cloud/tuya_cloud_client.dart';
import 'package:omniflow_engine/src/devices/tuya_cloud/tuya_cloud_commands.dart';
import 'package:test/test.dart';

import 'fake_tuya_cloud.dart';

void main() {
  late FakeTuyaCloud cloud;
  late InMemorySecretStore secrets;
  late InMemoryDeviceStore store;
  late TuyaCloudCommands tuya;
  late List<Map<String, Object?>> secretSets;

  setUp(() async {
    cloud = await FakeTuyaCloud.start();
    secrets = InMemorySecretStore();
    store = InMemoryDeviceStore();
    secretSets = [];
    tuya = TuyaCloudCommands(
      secrets: secrets,
      devices: store,
      registry: DriverRegistry.withBuiltIns(),
      setSecret: (args) async {
        // Stands in for secret.set: it stores the key and resets the
        // device's connection.
        secretSets.add({'deviceId': args['deviceId'], 'key': args['key']});
        await secrets.write(
          deviceSecretKey(args['deviceId'] as String, args['key'] as String),
          args['value'] as String,
        );
        return {'stored': 'device/${args['deviceId']}/${args['key']}'};
      },
      endpoint: (region) {
        expect(region, 'in');
        return cloud.base;
      },
    );
    await store.put(
      const Device(
        id: 'hall_plug',
        name: 'Hall plug',
        driverId: 'tuya_plug',
        host: '192.168.1.80',
        settings: {'devId': 'bf1234567890abcdef12'},
      ),
    );
    await store.put(
      const Device(
        id: 'bed_bulb',
        name: 'Bed bulb',
        driverId: 'tuya_light',
        host: '192.168.1.81',
        stableId: 'bf0987654321fedcba98',
      ),
    );
    await store.put(
      const Device(
        id: 'desk',
        name: 'Desk lamp',
        driverId: 'philips_wiz_udp',
        host: '192.168.1.82',
      ),
    );
  });

  tearDown(() => cloud.close());

  Future<void> signIn({bool keep = false}) => tuya.signIn({
    'region': 'in',
    'accessId': cloud.accessId,
    'accessSecret': cloud.accessSecret,
    'keep': keep,
  });

  test('the region endpoints are the Tuya OpenAPI hosts', () {
    expect(
      TuyaCloudClient.endpointFor('in').toString(),
      'https://openapi.tuyain.com',
    );
    expect(TuyaCloudClient.endpointFor('us').host, 'openapi.tuyaus.com');
    expect(TuyaCloudClient.endpointFor('eu').host, 'openapi.tuyaeu.com');
    expect(TuyaCloudClient.endpointFor('cn').host, 'openapi.tuyacn.com');
    expect(() => TuyaCloudClient.endpointFor('mars'), throwsArgumentError);
  });

  test('the string to sign sorts the query and hashes the body', () {
    expect(
      TuyaCloudClient.stringToSign(
        'get',
        '/v1.0/iot-01/associated-users/devices',
        query: {'size': '50', 'last_row_key': '2'},
      ),
      'GET\n'
      'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855\n\n'
      '/v1.0/iot-01/associated-users/devices?last_row_key=2&size=50',
    );
    // HMAC-SHA256 of the RFC 4231 test case 2 key and data, as upper hex.
    expect(
      TuyaCloudClient.sign(
        accessId: 'what do ya want ',
        accessSecret: 'Jefe',
        t: 'for nothing?',
        nonce: '',
        stringToSign: '',
      ),
      '5BDCC146BF60754E6A042426089575C75A003F089D2739839DEC58B964EC3843',
    );
  });

  test('status is signed out before a sign-in', () async {
    expect(await tuya.status({}), {'signedIn': false, 'keep': false});
    await expectLater(
      tuya.list({}),
      throwsA(isA<ApiError>().having((e) => e.type, 'type', 'needs_user')),
    );
  });

  test('a sign-in is checked with the cloud and kept in the secret store '
      'only', () async {
    final result = await tuya.signIn({
      'region': 'IN',
      'accessId': cloud.accessId,
      'accessSecret': cloud.accessSecret,
    });
    expect(result, {'signedIn': true, 'region': 'in', 'keep': false});
    expect(jsonEncode(result), isNot(contains(cloud.accessSecret)));
    expect(await secrets.read('tuya/cloud/accessId'), cloud.accessId);
    expect(await secrets.read('tuya/cloud/accessSecret'), cloud.accessSecret);
    expect(await secrets.read('tuya/cloud/region'), 'in');
    expect(cloud.badSigns, 0);
    final status = await tuya.status({});
    expect(status, {'signedIn': true, 'keep': false, 'region': 'in'});
    expect(jsonEncode(status), isNot(contains(cloud.accessSecret)));
  });

  test('a wrong secret is refused and nothing is stored', () async {
    await expectLater(
      tuya.signIn({
        'region': 'in',
        'accessId': cloud.accessId,
        'accessSecret': 'not-the-secret',
      }),
      throwsA(
        isA<ApiError>()
            .having((e) => e.type, 'type', 'invalid')
            .having((e) => e.message, 'message', isNot(contains('not-the'))),
      ),
    );
    expect(cloud.badSigns, 1);
    expect(await secrets.read('tuya/cloud/accessSecret'), isNull);
    await expectLater(
      tuya.signIn({'region': 'moon', 'accessId': 'a', 'accessSecret': 'b'}),
      throwsA(isA<ApiError>().having((e) => e.type, 'type', 'invalid')),
    );
  });

  test('devices lists every page, matches things by devId, and carries no '
      'key', () async {
    await signIn();
    final result = await tuya.list({});
    final devices = (result['devices'] as List).cast<Map>();
    expect(devices.map((d) => d['id']), [
      'bf1234567890abcdef12',
      'bf0987654321fedcba98',
      'bfaaaa0000bbbb1111cc',
    ]);
    expect(devices[0]['thing'], {'id': 'hall_plug', 'name': 'Hall plug'});
    expect(devices[0]['product'], 'Wipro Smart Plug');
    expect(devices[0]['ip'], '49.36.1.2');
    expect(devices[0]['online'], true);
    expect(devices[0]['hasKey'], false);
    expect(devices[1]['thing'], {'id': 'bed_bulb', 'name': 'Bed bulb'});
    expect(devices[2].containsKey('thing'), isFalse);
    expect(jsonEncode(result), isNot(contains('k3y!')));
    expect(jsonEncode(result), isNot(contains('local_key')));
    expect(
      cloud.requests.where((r) => r.contains('associated-users')).length,
      2,
    );
    expect(cloud.badSigns, 0);
  });

  test('an older project lists through the user id', () async {
    cloud.noAssociatedUsers = true;
    await signIn();
    final devices = (await tuya.list({}))['devices'] as List;
    expect(devices, hasLength(3));
    expect(cloud.requests.last, contains('/v1.0/users/bay1600000000000aaaa'));
  });

  test('fetch stores only the picked keys through secret.set and forgets '
      'the sign-in', () async {
    await signIn();
    final result = await tuya.fetch({
      'ids': ['hall_plug', 'desk', 'missing'],
    });
    expect(result['fetched'], ['hall_plug']);
    expect((result['failed'] as List).map((f) => (f as Map)['id']), [
      'desk',
      'missing',
    ]);
    expect(result['forgotten'], true);
    expect(jsonEncode(result), isNot(contains('k3y!')));
    expect(secretSets, [
      {'deviceId': 'hall_plug', 'key': 'localKey'},
    ]);
    expect(
      await secrets.read(deviceSecretKey('hall_plug', 'localKey')),
      'k3y!plugHALL0001',
    );
    expect(await secrets.read(deviceSecretKey('bed_bulb', 'localKey')), isNull);
    for (final key in [
      'tuya/cloud/region',
      'tuya/cloud/accessId',
      'tuya/cloud/accessSecret',
      'tuya/cloud/keep',
    ]) {
      expect(await secrets.read(key), isNull, reason: key);
    }
    expect(await tuya.status({}), {'signedIn': false, 'keep': false});
    expect(cloud.requests.where((r) => r.contains('/v1.0/devices/')).toList(), [
      '/v1.0/devices/bf1234567890abcdef12',
    ]);
  });

  test('a kept sign-in survives a fetch, and forget deletes it', () async {
    await signIn(keep: true);
    final result = await tuya.fetch({
      'ids': ['bed_bulb'],
    });
    expect(result['fetched'], ['bed_bulb']);
    expect(result['forgotten'], false);
    expect(await tuya.status({}), {
      'signedIn': true,
      'keep': true,
      'region': 'in',
    });
    final listed = (await tuya.list({}))['devices'] as List;
    expect((listed[1] as Map)['hasKey'], true);
    expect(await tuya.forget({}), {'forgotten': true});
    expect(await secrets.read('tuya/cloud/accessSecret'), isNull);
    expect(await tuya.status({}), {'signedIn': false, 'keep': false});
  });

  test('an expired token is renewed once', () async {
    await signIn(keep: true);
    cloud.expireOnce = true;
    final devices = (await tuya.list({}))['devices'] as List;
    expect(devices, hasLength(3));
    expect(cloud.tokensIssued, 2);
  });

  test('fetch needs a list of ids', () async {
    await signIn();
    await expectLater(
      tuya.fetch({'ids': 'hall_plug'}),
      throwsA(isA<ApiError>().having((e) => e.type, 'type', 'invalid')),
    );
  });
}
