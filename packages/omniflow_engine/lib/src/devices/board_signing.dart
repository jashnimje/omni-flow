import 'dart:convert';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

import '../manifest/driver_manifest.dart';
import '../storage/secret_store.dart';
import 'board.dart';
import 'channels.dart';

/// Signs every Wi-Fi command to an OmniFlow board whose update key this
/// engine holds (`board/<node>/key`, set over USB by `board.setup`).
///
/// The command goes out as its JSON with a `ctr`, a counter higher than any
/// the board took before, then `,"mac":"<hex>"}`: HMAC-SHA256 under the key
/// of the line up to the mac with its closing brace. The board refuses an
/// unsigned line, a wrong mac and a counter it has passed, so a command seen
/// on the network cannot be sent again.
///
/// Counters start at the clock's milliseconds and go up by one per command,
/// so they keep rising across engine restarts without being stored. A
/// board that has passed them (its floor after a restart, a clock set back)
/// answers the counter it last took, and the command is signed above that
/// and sent once more. That reply moves the counter only up, so a forged
/// one can only make the engine skip numbers.
///
/// A device is signed for by its stable id (its node name), never by what a
/// reply says it is, so a signed command only goes to the address of the
/// board this engine knows by that name.
class BoardSigner implements CommandSigner {
  BoardSigner(this._secrets, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final SecretStore _secrets;
  final DateTime Function() _clock;
  final _counters = <String, int>{};

  @override
  Future<String?> sign(
    ChannelRequest request,
    Map<String, Object?> payload,
  ) async {
    if (request.manifest.transport.type != TransportType.omniflow) return null;
    final node = request.device.stableId;
    if (node == null) return null;
    final key = await _secrets.read(boardKeySecret(node));
    if (key == null || !RegExp(r'^[0-9a-f]{64}$').hasMatch(key)) return null;
    final body = jsonEncode({...payload, 'ctr': _next(node)});
    return signBoardLine(key, body);
  }

  @override
  bool refused(ChannelRequest request, Map<String, Object?> reply) {
    final node = request.device.stableId?.toLowerCase();
    final passed = reply['counter'];
    if (node == null || passed is! int) return false;
    if ((_counters[node] ?? 0) < passed) _counters[node] = passed;
    return true;
  }

  int _next(String node) {
    final name = node.toLowerCase();
    final now = _clock().millisecondsSinceEpoch;
    final last = _counters[name] ?? 0;
    final next = last >= now ? last + 1 : now;
    _counters[name] = next;
    return next;
  }
}

/// [body], a JSON object, with its HMAC-SHA256 under [keyHex] as a last
/// `mac` field, as a board checks it.
String signBoardLine(String keyHex, String body) {
  final key = Uint8List.fromList([
    for (var i = 0; i < keyHex.length; i += 2)
      int.parse(keyHex.substring(i, i + 2), radix: 16),
  ]);
  final mac = (HMac(
    SHA256Digest(),
    64,
  )..init(KeyParameter(key))).process(Uint8List.fromList(utf8.encode(body)));
  final hex = [for (final b in mac) b.toRadixString(16).padLeft(2, '0')].join();
  return '${body.substring(0, body.length - 1)},"mac":"$hex"}';
}
