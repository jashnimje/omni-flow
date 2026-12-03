import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

import 'api_error.dart';
import 'board_runtime.dart';
import 'command_args.dart';
import 'engine_core.dart';
import '../devices/board.dart';
import '../devices/device.dart';
import '../transports/udp_transport.dart';

/// A wireless firmware update for a board on Wi-Fi (ESP32, ESP8266, Pico W),
/// over the board's own command port. No new listener is opened on either
/// side.
///
/// 1. The engine checks the image against the SHA-256 it was given (the
///    release's `firmware.json`), and asks the board for a nonce.
/// 2. `ota.begin` carries the image's size and SHA-256, signed with
///    HMAC-SHA256 under the key `board.setup` gave the board over USB, so
///    only an engine that set the board up can update it, and a begin seen
///    on the network cannot be sent again.
/// 3. The image goes in 512-byte chunks, each acked. The board checks the
///    whole image's SHA-256 before it writes the last chunk, and switches
///    to it only when it matches.
/// 4. The board restarts, and the engine waits until describe reports the
///    SHA-256 of the image it now runs, then sets its pins up again.
///
/// Progress goes out as `board.updateProgress` events.
class BoardUpdate {
  BoardUpdate(this._core, this._boards, this._board);

  final EngineCore _core;
  final BoardRuntime _boards;
  final Future<Device> Function(String id) _board;

  static const chunkBytes = 512;
  static const maxBytes = 4 * 1024 * 1024;

  /// The boards that update over Wi-Fi, and the image each takes: the app
  /// image, never the merged ESP32 image with its bootloader.
  static const imageFor = {
    'esp32': 'the app image, omniflow_node.ino.bin (esp32-ota.bin)',
    'esp8266': 'omniflow_node.ino.bin (esp8266.bin)',
    'pico_w': 'omniflow_node.ino.bin (pico_w-ota.bin)',
  };

  Future<Map<String, Object?>> run(Map<String, Object?> args) async {
    final id = stringArg(args, 'id');
    final file = File(stringArg(args, 'file'));
    final expected = optStringArg(args, 'sha256')?.toLowerCase();
    final waitMs = optIntArg(args, 'waitMs') ?? 90000;
    await _board(id);
    if (!await file.exists()) {
      throw ApiError('not_found', 'no firmware file ${file.path}');
    }
    final image = await file.readAsBytes();
    if (image.isEmpty || image.length > maxBytes) {
      throw ApiError('invalid', 'the image is empty or larger than 4 MB');
    }
    final digest = _hex(SHA256Digest().process(image));
    if (expected != null && expected != digest) {
      throw ApiError(
        'invalid',
        'the file does not match the SHA-256 given: it is $digest',
      );
    }
    final describe = await _boards.describeBoard(id);
    final board = describe['board'];
    if (!describe.containsKey('key')) {
      throw ApiError(
        'invalid',
        imageFor.containsKey(board)
            ? 'this board\'s firmware cannot update over Wi-Fi: flash this '
                  'version over USB once'
            : 'a $board board updates over USB only',
      );
    }
    final node = '${describe['node']}';
    final key = await _core.secrets.read(boardKeySecret(node));
    if (describe['key'] != true || key == null) {
      throw ApiError(
        'needs_user',
        'this engine has no update key for $node: plug it in and run omni '
            'board setup on its port once',
      );
    }
    final watch = Stopwatch()..start();
    void progress(String stage, double done) => _core.emit({
      'event': 'board.updateProgress',
      'device': id,
      'stage': stage,
      'done': done,
    });
    try {
      final nonce = (await _send(id, const {'cmd': 'ota.nonce'}))['nonce'];
      if (nonce is! String) {
        throw ApiError('device_error', 'the board gave no nonce');
      }
      final mac = HMac(SHA256Digest(), 64)..init(KeyParameter(_bytes(key)));
      final signed = mac.process(
        Uint8List.fromList(
          utf8.encode('ota.begin:$nonce:${image.length}:$digest'),
        ),
      );
      await _send(id, {
        'cmd': 'ota.begin',
        'size': image.length,
        'sha256': digest,
        'sig': _hex(signed),
      });
      var shown = -1;
      for (var at = 0; at < image.length; at += chunkBytes) {
        final end = at + chunkBytes < image.length
            ? at + chunkBytes
            : image.length;
        await _send(id, {
          'cmd': 'ota.data',
          'at': at,
          'data': base64.encode(Uint8List.sublistView(image, at, end)),
        });
        final percent = end * 100 ~/ image.length;
        if (percent != shown) {
          shown = percent;
          progress('Writing', end / image.length);
        }
      }
      final ended = await _send(id, const {'cmd': 'ota.end'});
      if (ended['sha256'] != digest) {
        throw ApiError('device_error', 'the board checked another image');
      }
    } catch (e) {
      try {
        await _send(id, const {'cmd': 'ota.abort'});
      } catch (_) {
        // The board drops an update left idle on its own.
      }
      rethrow;
    }
    progress('Restarting', 1);
    final after = await _restarted(id, digest, Duration(milliseconds: waitMs));
    _boards.markNotSetUp(id);
    Object? setUp;
    try {
      setUp = (await _boards.provisionBoard(id))['pins'];
    } on ApiError catch (e) {
      setUp = e.message;
    }
    return {
      'id': id,
      'board': board,
      'bytes': image.length,
      'sha256': digest,
      'verified': true,
      'fw': after['fw'],
      'pins': setUp,
      'ms': watch.elapsedMilliseconds,
    };
  }

  /// Waits until the board answers describe with the image it now runs.
  Future<Map<String, Object?>> _restarted(
    String id,
    String digest,
    Duration limit,
  ) async {
    final deadline = DateTime.now().add(limit);
    // It restarts 300 ms after its ack.
    await Future<void>.delayed(const Duration(milliseconds: 500));
    Object? last;
    while (DateTime.now().isBefore(deadline)) {
      try {
        final describe = await _boards.describeBoard(id);
        last = describe['image'];
        if (last == digest) return describe;
        if (last != null) break;
      } on TransportTimeoutException {
        // Still restarting.
      }
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    throw ApiError(
      'device_error',
      last == null
          ? 'the board did not come back running the new image'
          : 'the board came back running another image ($last)',
    );
  }

  Future<Map<String, Object?>> _send(
    String id,
    Map<String, Object?> command,
  ) async => (await _core.devices.sendCommand(id, command)).json ?? const {};

  static String _hex(List<int> bytes) =>
      [for (final b in bytes) b.toRadixString(16).padLeft(2, '0')].join();

  static Uint8List _bytes(String hex) => Uint8List.fromList([
    for (var i = 0; i < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ]);
}
