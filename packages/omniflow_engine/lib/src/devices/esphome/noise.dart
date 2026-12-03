import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

import 'x25519.dart';

/// The one Noise protocol ESPHome speaks.
const esphomeNoiseProtocol = 'Noise_NNpsk0_25519_ChaChaPoly_SHA256';

/// The prologue both sides mix in before the handshake (aioesphomeapi
/// `_frame_helper/noise.py`).
final esphomeNoisePrologue = Uint8List.fromList([
  ...ascii.encode('NoiseAPIInit'),
  0,
  0,
]);

/// A Noise message did not decrypt: a wrong key or a damaged frame.
class NoiseDecryptException implements Exception {
  NoiseDecryptException(this.message);

  final String message;

  @override
  String toString() => 'NoiseDecryptException: $message';
}

/// A Noise CipherState (Noise spec section 5.1) over ChaChaPoly: a key and
/// a 64-bit counter used as the nonce, little endian after four zero bytes.
class NoiseCipher {
  NoiseCipher(Uint8List key) : _key = Uint8List.fromList(key);

  final Uint8List _key;
  var _n = 0;

  Uint8List encrypt(List<int> plaintext, [List<int> ad = const []]) =>
      _run(true, plaintext, ad);

  Uint8List decrypt(List<int> ciphertext, [List<int> ad = const []]) =>
      _run(false, ciphertext, ad);

  Uint8List _run(bool forEncryption, List<int> data, List<int> ad) {
    final nonce = Uint8List(12);
    ByteData.sublistView(nonce).setUint64(4, _n, Endian.little);
    final cipher = ChaCha20Poly1305(ChaCha7539Engine(), Poly1305())
      ..init(
        forEncryption,
        AEADParameters(KeyParameter(_key), 128, nonce, Uint8List.fromList(ad)),
      );
    final Uint8List out;
    try {
      out = aeadProcess(cipher, data);
    } on InvalidCipherTextException {
      throw NoiseDecryptException('the message did not authenticate');
    } on ArgumentError {
      throw NoiseDecryptException('the message is too short');
    }
    _n++;
    return out;
  }
}

/// [data] through an initialised AEAD [cipher], with the tag added or
/// checked: pointycastle's own `process` leaves out `doFinal`.
Uint8List aeadProcess(AEADCipher cipher, List<int> data) {
  final input = Uint8List.fromList(data);
  final out = Uint8List(cipher.getOutputSize(input.length));
  var n = cipher.processBytes(input, 0, input.length, out, 0);
  n += cipher.doFinal(out, n);
  return Uint8List.sublistView(out, 0, n);
}

/// The NNpsk0 handshake (Noise spec sections 5.2 to 5.3 and 9): `-> psk, e`
/// then `<- e, ee`, both payloads empty. The initiator is OmniFlow, the
/// responder the device (or a test's fake). After [readMessage] of the
/// second message, [split] gives the two transport ciphers.
class NoiseHandshake {
  NoiseHandshake({
    required this.initiator,
    required List<int> psk,
    List<int>? prologue,
    Uint8List? ephemeralPrivate,
    Random? random,
  }) : _psk = Uint8List.fromList(psk) {
    if (_psk.length != 32) {
      throw ArgumentError('a Noise pre-shared key is 32 bytes');
    }
    final name = ascii.encode(esphomeNoiseProtocol);
    // A name longer than the hash is hashed, per the spec.
    _h = name.length <= 32 ? (Uint8List(32)..setAll(0, name)) : _hash(name);
    _ck = Uint8List.fromList(_h);
    _mixHash(prologue ?? esphomeNoisePrologue);
    _ePrivate = ephemeralPrivate ?? X25519.newPrivateKey(random);
    _ePublic = X25519.publicKey(_ePrivate);
  }

  final bool initiator;
  final Uint8List _psk;
  late Uint8List _h;
  late Uint8List _ck;
  Uint8List? _k;
  var _n = 0;
  late final Uint8List _ePrivate;
  late final Uint8List _ePublic;
  Uint8List? _re;

  /// This side's ephemeral public key, for tests.
  Uint8List get ephemeralPublic => _ePublic;

  /// The handshake hash, the same on both sides once done.
  Uint8List get handshakeHash => _h;

  /// The next handshake message this side sends: the first for the
  /// initiator, the second for the responder.
  Uint8List writeMessage() {
    final out = BytesBuilder();
    if (initiator) {
      _mixKeyAndHash(_psk);
      out.add(_ePublic);
      _mixHash(_ePublic);
      _mixKey(_ePublic);
    } else {
      out.add(_ePublic);
      _mixHash(_ePublic);
      _mixKey(_ePublic);
      _mixKey(X25519.scalarMult(_ePrivate, _re!));
    }
    out.add(_encryptAndHash(const []));
    return out.toBytes();
  }

  /// Reads the other side's handshake message.
  void readMessage(List<int> message) {
    if (message.length < 48) {
      throw NoiseDecryptException('a handshake message is cut short');
    }
    final re = Uint8List.fromList(message.sublist(0, 32));
    _re = re;
    if (!initiator) _mixKeyAndHash(_psk);
    _mixHash(re);
    _mixKey(re);
    if (initiator) _mixKey(X25519.scalarMult(_ePrivate, re));
    _decryptAndHash(message.sublist(32));
  }

  /// The transport ciphers: initiator to responder, then back.
  (NoiseCipher, NoiseCipher) split() {
    final keys = _hkdf(_ck, const [], 2);
    final send = NoiseCipher(keys[0]);
    final receive = NoiseCipher(keys[1]);
    return initiator ? (send, receive) : (receive, send);
  }

  Uint8List _encryptAndHash(List<int> plaintext) {
    final k = _k;
    final out = k == null
        ? Uint8List.fromList(plaintext)
        : _cipher(k, _n++).encrypt(plaintext, _h);
    _mixHash(out);
    return out;
  }

  void _decryptAndHash(List<int> ciphertext) {
    final k = _k;
    // ESPHome's handshake payloads are empty, so only the tag is checked.
    if (k != null) _cipher(k, _n++).decrypt(ciphertext, _h);
    _mixHash(ciphertext);
  }

  static NoiseCipher _cipher(Uint8List k, int n) => NoiseCipher(k).._n = n;

  void _mixHash(List<int> data) => _h = _hash([..._h, ...data]);

  void _mixKey(List<int> input) {
    final out = _hkdf(_ck, input, 2);
    _ck = out[0];
    _k = out[1];
    _n = 0;
  }

  void _mixKeyAndHash(List<int> input) {
    final out = _hkdf(_ck, input, 3);
    _ck = out[0];
    _mixHash(out[1]);
    _k = out[2];
    _n = 0;
  }

  static Uint8List _hash(List<int> data) =>
      SHA256Digest().process(Uint8List.fromList(data));

  static Uint8List _hmac(List<int> key, List<int> data) =>
      (HMac(SHA256Digest(), 64)..init(KeyParameter(Uint8List.fromList(key))))
          .process(Uint8List.fromList(data));

  /// Noise HKDF (section 4.3): HMAC-SHA256 chained [count] times.
  static List<Uint8List> _hkdf(List<int> ck, List<int> input, int count) {
    final temp = _hmac(ck, input);
    final out = <Uint8List>[];
    var previous = <int>[];
    for (var i = 1; i <= count; i++) {
      final next = _hmac(temp, [...previous, i]);
      out.add(next);
      previous = next;
    }
    return out;
  }
}
