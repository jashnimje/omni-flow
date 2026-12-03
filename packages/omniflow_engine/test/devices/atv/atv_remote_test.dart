@Timeout(Duration(seconds: 120))
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:omniflow_engine/src/codecs/proto_wire.dart';
import 'package:omniflow_engine/src/devices/adb/adb_key.dart';
import 'package:omniflow_engine/src/devices/atv/atv_channel.dart';
import 'package:omniflow_engine/src/devices/atv/atv_identity.dart';
import 'package:omniflow_engine/src/devices/atv/atv_link.dart';
import 'package:omniflow_engine/src/devices/atv/atv_messages.dart';
import 'package:omniflow_engine/src/devices/atv/atv_names.dart';
import 'package:omniflow_engine/src/devices/channels.dart';
import 'package:omniflow_engine/src/devices/device.dart';
import 'package:omniflow_engine/src/devices/tv/tv_socket.dart';
import 'package:omniflow_engine/src/manifest/driver_manifest.dart';
import 'package:omniflow_engine/src/storage/secret_store.dart';
import 'package:omniflow_engine/src/template/template_renderer.dart';
import 'package:test/test.dart';

import 'fake_atv.dart';

DriverManifest _manifest({int? pairingPort}) {
  final json = jsonDecode(
    File('../../drivers/android_tv_remote.omni_driver.json').readAsStringSync(),
  ) as Map<String, Object?>;
  if (pairingPort != null) {
    (json['transport'] as Map)['pairingPort'] = pairingPort;
  }
  return DriverManifest.parse(json);
}

void main() {
  late AdbHostKey clientKey;
  late AdbHostKey tvKey;
  setUpAll(() {
    clientKey = AdbHostKey.generateSync();
    tvKey = AdbHostKey.generateSync();
  });

  group('wire format', () {
    test('varints, strings and nested messages round trip', () {
      final w = ProtoWriter()
        ..varint(1, 300)
        ..string(2, 'हिन्दी text')
        ..message(3, ProtoWriter()..varint(1, -5))
        ..boolean(4, true);
      final m = ProtoMessage.decode(w.toBytes());
      expect(m.integer(1), 300);
      expect(m.string(2), 'हिन्दी text');
      expect(m.message(3)!.int32(1), -5);
      expect(m.boolean(4), isTrue);
    });

    test('framing splits messages cut anywhere', () {
      final a = VarintFramer.frame(List.filled(200, 1));
      final b = VarintFramer.frame([9, 9]);
      final all = [...a, ...b];
      final framer = VarintFramer();
      final out = <Uint8List>[];
      for (final byte in all) {
        out.addAll(framer.add([byte]));
      }
      expect(out.map((m) => m.length), [200, 2]);
    });

    test('a frame that claims too much fails', () {
      expect(
        () => VarintFramer(maxMessage: 10).add(encodeVarint(11)),
        throwsA(isA<ProtoFormatException>()),
      );
    });

    test('the pairing request is OuterMessage version 2, status 200', () {
      final m = ProtoMessage.decode(atvPairingRequest('Phone'));
      expect(m.integer(1), 2);
      expect(m.integer(2), 200);
      expect(m.message(10)!.string(1), 'atvremote');
      expect(m.message(10)!.string(2), 'Phone');
    });

    test('text is a batch edit with the cursor after it', () {
      final m = ProtoMessage.decode(
        atvText('héllo', imeCounter: 4, fieldCounter: 9),
      );
      final edit = m.message(21)!;
      expect(edit.integer(1), 4);
      expect(edit.integer(2), 9);
      final info = edit.messages(3).single;
      expect(info.integer(1), 1);
      final field = info.message(2)!;
      expect(field.integer(1), 5);
      expect(field.integer(2), 5);
      expect(field.string(3), 'héllo');
    });

    test('a code whose check byte is wrong gives no secret', () {
      Uint8List hash(List<int> _) => Uint8List.fromList([0xAB, 1, 2]);
      final args = (
        clientModulus: BigInt.from(77),
        clientExponent: BigInt.from(65537),
        serverModulus: BigInt.from(99),
        serverExponent: BigInt.from(65537),
      );
      expect(
        atvPairingSecretFor(
          code: 'AB1234',
          clientModulus: args.clientModulus,
          clientExponent: args.clientExponent,
          serverModulus: args.serverModulus,
          serverExponent: args.serverExponent,
          sha256: hash,
        ),
        isNotNull,
      );
      expect(
        atvPairingSecretFor(
          code: 'AC1234',
          clientModulus: args.clientModulus,
          clientExponent: args.clientExponent,
          serverModulus: args.serverModulus,
          serverExponent: args.serverExponent,
          sha256: hash,
        ),
        isNull,
      );
      expect(
        atvPairingSecretFor(
          code: '12345',
          clientModulus: args.clientModulus,
          clientExponent: args.clientExponent,
          serverModulus: args.serverModulus,
          serverExponent: args.serverExponent,
          sha256: hash,
        ),
        isNull,
      );
    });
  });

  group('identity', () {
    test('made once and kept in the secret store', () async {
      final secrets = InMemorySecretStore();
      var made = 0;
      Future<AdbHostKey> generate() async {
        made++;
        return clientKey;
      }

      final a = await loadOrCreateAtvIdentity(secrets, generate: generate);
      final b = await loadOrCreateAtvIdentity(secrets, generate: generate);
      expect(made, 1);
      expect(b.certificatePem, a.certificatePem);
      expect(await secrets.read(atvClientKeySecret), contains('RSA PRIVATE'));
      expect(await secrets.read(atvClientCertSecret), contains('CERTIFICATE'));
    });
  });

  group('pairing and the remote against a fake TV', () {
    late InMemorySecretStore secrets;
    late AtvIdentity identity;
    late FakeAndroidTv tv;
    late AtvRemoteChannel channel;
    late Device device;
    late DriverManifest manifest;

    setUp(() async {
      secrets = InMemorySecretStore();
      identity = await loadOrCreateAtvIdentity(
        secrets,
        generate: () async => clientKey,
      );
      tv = await FakeAndroidTv.start(
        key: tvKey,
        clientCertificatePem: identity.certificatePem,
      );
      manifest = _manifest(pairingPort: tv.pairingPort);
      device = Device(
        id: 'lounge_tv',
        name: 'Lounge TV',
        driverId: 'android_tv_remote',
        host: '127.0.0.1',
        port: tv.remotePort,
        settings: const {'mac': 'aa:bb:cc:dd:ee:ff'},
      );
      channel = AtvRemoteChannel(secrets, clientName: 'Test phone');
    });

    tearDown(() async {
      await channel.close();
      await tv.close();
    });

    Future<void> pair() async {
      await channel.pairStart(device, manifest);
      final code = await tv.codeShown.future;
      await channel.pairFinish(device, manifest, code);
    }

    ChannelRequest request(Map<String, Object?> command) => ChannelRequest(
      device: device,
      manifest: manifest,
      command: command,
      context: TemplateContext(),
    );

    test('the manifest parses', () {
      expect(manifest.transport.type, TransportType.atvremote);
      expect(manifest.pairingSpec!.method, PairingMethod.code);
    });

    test('pairs with the code on screen and pins the TV', () async {
      await pair();
      expect(tv.pairingSteps, [10, 20, 30, 40]);
      expect(tv.pairingVersion, 2);
      expect(tv.clientName, 'Test phone');
      expect(tv.trusted, hasLength(1));
      final pin = await secrets.read(
        deviceSecretKey('lounge_tv', atvPairedSecret),
      );
      expect(pin, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(await channel.isPaired(device, manifest), isTrue);
    });

    test('a mistyped code is refused before it is sent, then the right one '
        'pairs', () async {
      await channel.pairStart(device, manifest);
      final code = await tv.codeShown.future;
      final wrongCheck =
          '${((int.parse(code.substring(0, 2), radix: 16) + 1) % 256).toRadixString(16).padLeft(2, '0')}${code.substring(2)}';
      await expectLater(
        channel.pairFinish(device, manifest, wrongCheck),
        throwsA(
          isA<AtvPairingException>().having((e) => e.wrongCode, 'wrong', true),
        ),
      );
      expect(tv.pairingSteps, [10, 20, 30]);
      expect(channel.pairingWaits('lounge_tv'), isTrue);
      await channel.pairFinish(device, manifest, code.toLowerCase());
      expect(tv.trusted, hasLength(1));
    });

    test('finishing with no pairing waiting fails plainly', () async {
      await expectLater(
        channel.pairFinish(device, manifest, 'AB1234'),
        throwsA(isA<AtvPairingException>()),
      );
    });

    test('never connects before pairing, so nothing reaches the TV', () async {
      await expectLater(
        channel.send(request({'op': 'key', 'key': 'home'})),
        throwsA(isA<PairingRequiredException>()),
      );
      expect(tv.remoteSockets, isEmpty);
    });

    test('runs the configure exchange and reads the state', () async {
      await pair();
      final reply = await channel.send(request({'op': 'state'}));
      expect(tv.configuredFeatures, AtvFeature.wanted);
      expect(tv.activeFeatures, AtvFeature.wanted);
      expect(reply.json, containsPair('power', 'on'));
      expect(reply.json, containsPair('app', 'com.example.player'));
      expect(reply.json, containsPair('volume', 53));
      expect(reply.json, containsPair('muted', false));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(tv.pongs, [41]);
    });

    test('keys, long presses, text in any script and app links', () async {
      await pair();
      await channel.send(request({'op': 'key', 'key': 'up'}));
      await channel.send(
        request({'op': 'key', 'key': 'home', 'longPress': true}),
      );
      await channel.send(request({'op': 'key', 'key': 26}));
      await channel.send(request({'op': 'text', 'text': 'नमस्ते, こんにちは'}));
      await channel.send(
        request({'op': 'link', 'link': 'https://example.com/watch?v=1'}),
      );
      await channel.send(
        request({'op': 'launch', 'package': 'com.example.player'}),
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(tv.keys, [(19, 3), (3, 1), (3, 2), (26, 3)]);
      expect(tv.texts, [('नमस्ते, こんにちは', 7, 3)]);
      expect(tv.links, [
        'https://example.com/watch?v=1',
        'market://launch?id=com.example.player',
      ]);
      expect(tv.remoteSockets, hasLength(1), reason: 'one connection kept');
    });

    test('refuses bad commands before connecting', () async {
      await pair();
      for (final bad in [
        {'op': 'key', 'key': 'not_a_key'},
        {'op': 'key', 'key': 1000},
        {'op': 'text', 'text': ''},
        {'op': 'link', 'link': 'file:///etc/passwd'},
        {'op': 'launch', 'package': 'not a package'},
        {'op': 'shell'},
        {'op': 'key', 'key': 'up', 'extra': 1},
      ]) {
        await expectLater(
          channel.send(request(bad)),
          throwsArgumentError,
          reason: '$bad',
        );
      }
      expect(tv.remoteSockets, isEmpty);
    });

    test('pushes state the TV reports', () async {
      await pair();
      final pushes = <Map<String, Object?>>[];
      channel.pushes.listen((p) => pushes.add(p.body));
      await channel.send(request({'op': 'state'}));
      tv.report(app: 'com.example.music', volume: 3, on: false);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(pushes.last, containsPair('app', 'com.example.music'));
      expect(pushes.last, containsPair('volume', 20));
      expect(pushes.last, containsPair('power', 'off'));
    });

    test('a TV with another key is refused before anything is sent', () async {
      await pair();
      await secrets.write(
        deviceSecretKey('lounge_tv', atvPairedSecret),
        'ff' * 32,
      );
      channel.forget('lounge_tv');
      await expectLater(
        channel.send(request({'op': 'key', 'key': 'up'})),
        throwsA(isA<TvCertificateMismatchException>()),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(tv.keys, isEmpty);
    });

    test('a TV that forgot the pairing says to pair again', () async {
      await pair();
      tv.trusted.clear();
      await expectLater(
        channel.send(request({'op': 'key', 'key': 'up'})),
        throwsA(isA<CommandFailedException>()),
      );
    });

    test('wake on LAN sends the magic packet without connecting', () async {
      final sent = <Uint8List>[];
      final waking = AtvRemoteChannel(secrets, wake: (p) async => sent.add(p));
      await waking.send(request({'op': 'wake_on_lan'}));
      expect(sent.single, hasLength(102));
      expect(tv.remoteSockets, isEmpty);
      await waking.close();
    });

    test('an ADB TV keeps its remote pin under its own name', () {
      final adb = DriverManifest.parse(
        jsonDecode(
          File('../../drivers/android_tv_adb.omni_driver.json')
              .readAsStringSync(),
        ),
      );
      expect(AtvRemoteChannel.pinSecretFor(adb), atvRemotePinOnAdb);
      expect(AtvRemoteChannel.pinSecretFor(manifest), atvPairedSecret);
    });
  });
}
