import 'dart:convert';
import 'dart:typed_data';

import 'package:omniflow_engine/src/devices/esphome/noise.dart';
import 'package:omniflow_engine/src/devices/esphome/x25519.dart';
import 'package:pointycastle/export.dart';
import 'package:test/test.dart';

Uint8List hex(String s) => Uint8List.fromList([
  for (var i = 0; i < s.length; i += 2)
    int.parse(s.substring(i, i + 2), radix: 16),
]);

String toHex(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

void main() {
  group('X25519 against RFC 7748', () {
    test('section 5.2, the first scalar and u-coordinate', () {
      expect(
        toHex(
          X25519.scalarMult(
            hex(
              'a546e36bf0527c9d3b16154b82465edd62144c0ac1fc5a18506a2244ba449ac4',
            ),
            hex(
              'e6db6867583030db3594c1a424b15f7c726624ec26b3353b10a903a6d0ab1c4c',
            ),
          ),
        ),
        'c3da55379de9c6908e94ea4df28d084f32eccf03491c71f754b4075577a28552',
      );
    });

    test('section 5.2, iterated from 9: once and 1000 times', () {
      var k = Uint8List.fromList(X25519.basePoint);
      var u = Uint8List.fromList(X25519.basePoint);
      for (var i = 1; i <= 1000; i++) {
        final next = X25519.scalarMult(k, u);
        u = k;
        k = next;
        if (i == 1) {
          expect(
            toHex(k),
            '422c8e7a6227d7bca1350b3e2bb7279f7897b87bb6854b783c60e80311ae3079',
          );
        }
      }
      expect(
        toHex(k),
        '684cf59ba83309552800ef566f2f4d3c1c3887c49360e3875f2eb94d99532c51',
      );
    });

    test('section 6.1, Diffie-Hellman', () {
      final alice = hex(
        '77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a',
      );
      final bob = hex(
        '5dab087e624a8a4b79e17f8b83800ee66f3bb1292618b6fd1c2f8b27ff88e0eb',
      );
      expect(
        toHex(X25519.publicKey(alice)),
        '8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a',
      );
      expect(
        toHex(X25519.publicKey(bob)),
        'de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f',
      );
      const shared =
          '4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742';
      expect(toHex(X25519.scalarMult(alice, X25519.publicKey(bob))), shared);
      expect(toHex(X25519.scalarMult(bob, X25519.publicKey(alice))), shared);
    });
  });

  test('pointycastle ChaCha20-Poly1305 matches RFC 8439 section 2.8.2', () {
    final cipher = ChaCha20Poly1305(ChaCha7539Engine(), Poly1305())
      ..init(
        true,
        AEADParameters(
          KeyParameter(
            hex(
              '808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f',
            ),
          ),
          128,
          hex('070000004041424344454647'),
          hex('50515253c0c1c2c3c4c5c6c7'),
        ),
      );
    final out = aeadProcess(
      cipher,
      Uint8List.fromList(
        ascii.encode(
          "Ladies and Gentlemen of the class of '99: If I could offer you "
          'only one tip for the future, sunscreen would be it.',
        ),
      ),
    );
    expect(toHex(out.sublist(0, 16)), 'd31a8d34648e60db7b86afbc53ef7ec2');
    expect(
      toHex(out.sublist(out.length - 16)),
      '1ae10b594f09e26a7e902ecbd0600691',
    );
  });

  group('Noise NNpsk0', () {
    final psk = Uint8List.fromList(List.generate(32, (i) => i * 7 & 0xff));

    test('initiator and responder agree and talk both ways', () {
      final client = NoiseHandshake(initiator: true, psk: psk);
      final device = NoiseHandshake(initiator: false, psk: psk);
      final m1 = client.writeMessage();
      expect(m1, hasLength(48));
      device.readMessage(m1);
      final m2 = device.writeMessage();
      expect(m2, hasLength(48));
      client.readMessage(m2);
      expect(client.handshakeHash, device.handshakeHash);
      final (cSend, cReceive) = client.split();
      final (dSend, dReceive) = device.split();
      for (var i = 0; i < 3; i++) {
        final sealed = cSend.encrypt(utf8.encode('hello $i'));
        expect(utf8.decode(dReceive.decrypt(sealed)), 'hello $i');
        final back = dSend.encrypt(utf8.encode('back $i'));
        expect(utf8.decode(cReceive.decrypt(back)), 'back $i');
      }
    });

    test('a wrong pre-shared key fails at the responder', () {
      final client = NoiseHandshake(initiator: true, psk: psk);
      final device = NoiseHandshake(
        initiator: false,
        psk: Uint8List(32)..[0] = 1,
      );
      expect(
        () => device.readMessage(client.writeMessage()),
        throwsA(isA<NoiseDecryptException>()),
      );
    });

    test('a damaged transport frame does not decrypt', () {
      final client = NoiseHandshake(initiator: true, psk: psk);
      final device = NoiseHandshake(initiator: false, psk: psk);
      device.readMessage(client.writeMessage());
      client.readMessage(device.writeMessage());
      final (cSend, _) = client.split();
      final (_, dReceive) = device.split();
      final sealed = cSend.encrypt([1, 2, 3])..[0] ^= 1;
      expect(
        () => dReceive.decrypt(sealed),
        throwsA(isA<NoiseDecryptException>()),
      );
    });

    test('the protocol name is hashed and the prologue is NoiseAPIInit', () {
      expect(esphomeNoiseProtocol.length, greaterThan(32));
      expect(esphomeNoisePrologue, [...ascii.encode('NoiseAPIInit'), 0, 0]);
    });
  });
}
