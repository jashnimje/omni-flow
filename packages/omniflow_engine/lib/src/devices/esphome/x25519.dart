import 'dart:math';
import 'dart:typed_data';

/// X25519 (RFC 7748 section 5): the Curve25519 Diffie-Hellman the ESPHome
/// Noise handshake uses. pointycastle has no X25519, so this is the RFC's
/// Montgomery ladder over BigInt. It is not constant time, which is fine for
/// an ephemeral key that lives for one handshake on the user's own LAN.
abstract final class X25519 {
  static final _p = (BigInt.one << 255) - BigInt.from(19);
  static final _a24 = BigInt.from(121665);
  static final _mask = (BigInt.one << 255) - BigInt.one;

  /// The u-coordinate of the base point, 9.
  static final Uint8List basePoint = Uint8List(32)..[0] = 9;

  /// [scalar] times the point with u-coordinate [u], both 32 bytes little
  /// endian, as 32 bytes.
  static Uint8List scalarMult(List<int> scalar, List<int> u) {
    if (scalar.length != 32 || u.length != 32) {
      throw ArgumentError('X25519 takes a 32-byte scalar and point');
    }
    final k = _decodeScalar(scalar);
    // The top bit of u is masked, as the RFC says.
    final x1 = _decode(u) & _mask;
    var x2 = BigInt.one;
    var z2 = BigInt.zero;
    var x3 = x1;
    var z3 = BigInt.one;
    var swap = 0;
    for (var t = 254; t >= 0; t--) {
      final kt = ((k >> t) & BigInt.one).toInt();
      swap ^= kt;
      if (swap == 1) {
        (x2, x3) = (x3, x2);
        (z2, z3) = (z3, z2);
      }
      swap = kt;
      final a = (x2 + z2) % _p;
      final aa = (a * a) % _p;
      final b = (x2 - z2) % _p;
      final bb = (b * b) % _p;
      final e = (aa - bb) % _p;
      final c = (x3 + z3) % _p;
      final d = (x3 - z3) % _p;
      final da = (d * a) % _p;
      final cb = (c * b) % _p;
      final s = (da + cb) % _p;
      x3 = (s * s) % _p;
      final m = (da - cb) % _p;
      z3 = (x1 * ((m * m) % _p)) % _p;
      x2 = (aa * bb) % _p;
      z2 = (e * ((aa + (_a24 * e) % _p) % _p)) % _p;
    }
    if (swap == 1) {
      (x2, x3) = (x3, x2);
      (z2, z3) = (z3, z2);
    }
    final result = (x2 * z2.modPow(_p - BigInt.two, _p)) % _p;
    return _encode(result);
  }

  /// The public key for a 32-byte private key.
  static Uint8List publicKey(List<int> privateKey) =>
      scalarMult(privateKey, basePoint);

  /// A fresh private key from [random].
  static Uint8List newPrivateKey([Random? random]) {
    final r = random ?? Random.secure();
    return Uint8List.fromList(List.generate(32, (_) => r.nextInt(256)));
  }

  static BigInt _decodeScalar(List<int> k) {
    final b = Uint8List.fromList(k);
    b[0] &= 248;
    b[31] &= 127;
    b[31] |= 64;
    return _decode(b);
  }

  static BigInt _decode(List<int> b) {
    var n = BigInt.zero;
    for (var i = b.length - 1; i >= 0; i--) {
      n = (n << 8) | BigInt.from(b[i]);
    }
    return n;
  }

  static Uint8List _encode(BigInt n) {
    final out = Uint8List(32);
    var v = n;
    for (var i = 0; i < 32; i++) {
      out[i] = (v & BigInt.from(0xff)).toInt();
      v >>= 8;
    }
    return out;
  }
}
