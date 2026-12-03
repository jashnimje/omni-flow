import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../../api/local_client.dart' show octalMode;
import '../../api/local_server.dart' show preparePrivateHome;

/// Unix socket paths are capped by `sun_path`: 104 bytes on macOS, 108 on
/// Linux and Android, each counting the closing NUL.
const _maxSocketPathBytes = 103;

/// How many random bytes a session token has. The decoder sends it as hex.
const mirrorTokenBytes = 32;

/// The length of the token a decoder sends first.
const mirrorTokenLength = mirrorTokenBytes * 2;

class MirrorSocketException implements Exception {
  MirrorSocketException(this.message);

  final String message;

  @override
  String toString() => 'MirrorSocketException: $message';
}

/// The folder mirror sockets live in: `<home>/mirror`, made 0700, and
/// refused when another user could write it.
Future<Directory> mirrorFolder(Directory home) async {
  final dir = Directory('${home.absolute.path}/mirror');
  await preparePrivateHome(dir);
  return dir;
}

/// Where one session hands its video to the decoder: a Unix domain socket
/// at mode 0600 with a random name, in a 0700 folder of the app's private
/// files. It has no network address, so nothing on the network can reach it,
/// and the folder keeps every other user and app out. The decoder sends the
/// session's random token first, and only the first client that sends it is
/// served. The socket file goes as soon as that client is in, so no second
/// one can connect.
class MirrorSocket {
  MirrorSocket._(this.path, this.token, this._server);

  /// Binds a new socket in [folder].
  static Future<MirrorSocket> bind(Directory folder, {Random? random}) async {
    final rng = random ?? Random.secure();
    String hex(int n) => [
      for (var i = 0; i < n; i++)
        rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
    final path = '${folder.absolute.path}/${hex(8)}.sock';
    if (utf8.encode(path).length > _maxSocketPathBytes) {
      throw MirrorSocketException(
        'the mirror socket path $path is longer than $_maxSocketPathBytes '
        'bytes, the limit for a Unix socket. Use a shorter home folder',
      );
    }
    final mode = (await folder.stat()).mode;
    if (mode & int.parse('077', radix: 8) != 0) {
      throw MirrorSocketException(
        '${folder.path} is open to other users (mode ${octalMode(mode)})',
      );
    }
    final ServerSocket server;
    try {
      server = await ServerSocket.bind(
        InternetAddress(path, type: InternetAddressType.unix),
        0,
      );
    } on SocketException catch (e) {
      throw MirrorSocketException(
        'cannot open the mirror socket: ${e.osError?.message ?? e.message}',
      );
    }
    final socket = MirrorSocket._(path, hex(mirrorTokenBytes), server);
    try {
      await _chmod600(path);
    } catch (_) {
      await socket.close();
      rethrow;
    }
    return socket;
  }

  final String path;

  /// The secret the decoder sends first, as [mirrorTokenLength] hex
  /// characters.
  final String token;
  final ServerSocket _server;
  StreamSubscription<Socket>? _accepting;
  var _closed = false;

  /// The first client that sends [token] within [tokenWait] of
  /// connecting, or null when none came in [timeout]. A client with a
  /// wrong token is closed and the socket keeps waiting.
  Future<MirrorClient?> accept({
    required Duration timeout,
    Duration tokenWait = const Duration(seconds: 3),
  }) async {
    final found = Completer<MirrorClient?>();
    final timer = Timer(timeout, () {
      if (!found.isCompleted) found.complete(null);
    });
    _accepting = _server.listen(
      (socket) => _check(socket, tokenWait).then((client) {
        if (client == null || found.isCompleted) {
          socket.destroy();
        } else {
          found.complete(client);
        }
      }),
      onDone: () {
        if (!found.isCompleted) found.complete(null);
      },
    );
    final client = await found.future;
    timer.cancel();
    await _stopListening();
    return client;
  }

  Future<MirrorClient?> _check(Socket socket, Duration wait) async {
    final got = BytesBuilder(copy: false);
    final verdict = Completer<bool>();
    final gone = Completer<void>();
    void left() {
      if (!verdict.isCompleted) verdict.complete(false);
      if (!gone.isCompleted) gone.complete();
    }

    final sub = socket.listen(
      (data) {
        // A decoder sends the token and then only reads, so anything after
        // the verdict is dropped.
        if (verdict.isCompleted) return;
        got.add(data);
        if (got.length >= mirrorTokenLength) {
          verdict.complete(_matches(got.toBytes()));
        }
      },
      onError: (Object _) => left(),
      onDone: left,
      cancelOnError: true,
    );
    final ok = await verdict.future.timeout(wait, onTimeout: () => false);
    if (!ok) {
      await sub.cancel();
      return null;
    }
    return MirrorClient._(socket, gone.future);
  }

  /// Compares in constant time, so the time a wrong token takes says
  /// nothing about how much of it was right. Anything past the token is a
  /// wrong token too.
  bool _matches(Uint8List sent) {
    final want = ascii.encode(token);
    if (sent.length != want.length) return false;
    var diff = 0;
    for (var i = 0; i < want.length; i++) {
      diff |= sent[i] ^ want[i];
    }
    return diff == 0;
  }

  Future<void> _stopListening() async {
    await _accepting?.cancel();
    _accepting = null;
    await close();
  }

  /// Stops accepting and removes the socket file.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _server.close();
    try {
      if (await FileSystemEntity.type(path, followLinks: false) ==
          FileSystemEntityType.unixDomainSock) {
        await File(path).delete();
      }
    } on FileSystemException {
      // Already gone: closing the server removes it on most platforms.
    }
  }
}

Future<void> _chmod600(String path) async {
  // Android keeps chmod in /system/bin.
  final chmod = File('/bin/chmod').existsSync()
      ? '/bin/chmod'
      : '/system/bin/chmod';
  final result = await Process.run(chmod, ['600', path]);
  if (result.exitCode != 0) {
    throw MirrorSocketException(
      'cannot set mode 600 on $path: ${result.stderr}'.trim(),
    );
  }
}

/// The decoder a session serves.
class MirrorClient {
  MirrorClient._(this.socket, this.gone);

  final Socket socket;

  /// Completes when the decoder closes its end.
  final Future<void> gone;
}
