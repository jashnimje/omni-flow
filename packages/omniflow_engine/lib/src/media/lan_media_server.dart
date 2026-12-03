import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

import 'media_backend.dart';
import 'media_commands.dart' show castMaxTtl;

/// How long a file is served when the caller names no time.
const lanMediaDefaultTtl = Duration(hours: 2);

/// Serves a file from this phone or computer to one TV or speaker while it
/// is cast, and nothing else.
///
/// The exposure it adds: while at least one file is served, one HTTP
/// listener on an ephemeral port of the one local IPv4 address that shares
/// a /24 with the device (never `0.0.0.0` or `::`, loopback only for a
/// loopback client). Each file has its own 32-byte random token in its
/// path, and is answered only to the one device address it was served to,
/// only for GET and HEAD, only until [revoke], [revokeFor] or its time to
/// live. Any other request, from any address, gets the same 404 after the
/// same work, so a probe learns nothing about which part failed. The
/// listener closes as soon as nothing is served. A device on the home
/// network that can spoof the TV's address and has seen the link can still
/// fetch that one file while it is served: the address check and the token
/// together are the only gate a TV or speaker can pass, since none of them
/// can sign a request.
class LanMediaServer implements MediaHost {
  LanMediaServer({
    Future<List<InternetAddress>> Function()? localAddresses,
    DateTime Function()? clock,
    this.idleTimeout = const Duration(seconds: 30),
    this.maxConnectionsPerClient = 8,
    Random? random,
  }) : _localAddresses = localAddresses ?? _interfaceAddresses,
       _clock = clock ?? DateTime.now,
       _random = random ?? Random.secure();

  final Future<List<InternetAddress>> Function() _localAddresses;
  final DateTime Function() _clock;
  final Random _random;

  /// A keep-alive connection that sends nothing for this long is closed.
  final Duration idleTimeout;

  /// More connections than this from one address at once are cut at once.
  final int maxConnectionsPerClient;

  /// One listener per bind address, opened on the first file served there.
  final _listeners = <String, _Listener>{};
  final _entries = <String, _Entry>{};

  /// Starting a listener is async, so two serves at once share one start.
  final _starting = <String, Future<_Listener>>{};
  var _closed = false;

  /// The addresses a listener is bound to now. Empty when nothing is
  /// served.
  List<InternetAddress> get listening => [
    for (final l in _listeners.values) l.server.address,
  ];

  /// How many files are served now.
  int get serving => _entries.length;

  @override
  Future<HostedMedia> serve({
    File? file,
    List<int>? bytes,
    required String mime,
    required InternetAddress client,
    Duration? ttl,
  }) async {
    if (_closed) throw StateError('the media server is closed');
    if ((file == null) == (bytes == null)) {
      throw ArgumentError('serve a file or bytes, not both');
    }
    if (!_mimePattern.hasMatch(mime)) {
      throw ArgumentError('$mime is not a media type');
    }
    final bind = bindAddressFor(client, await _locals(client));
    if (bind == null) {
      throw MediaFailedException(
        'this device has no address on the same network as ${client.address}, '
        'so it cannot serve the file there',
      );
    }
    final length = file != null ? await file.length() : bytes!.length;
    var life = ttl ?? lanMediaDefaultTtl;
    if (life > castMaxTtl) life = castMaxTtl;
    if (life <= Duration.zero) throw ArgumentError('ttl must be positive');
    final listener = await _listenerFor(bind);
    final token = base64Url
        .encode(List<int>.generate(32, (_) => _random.nextInt(256)))
        .replaceAll('=', '');
    final id = List<int>.generate(
      12,
      (_) => _random.nextInt(256),
    ).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final name = safeMediaName(file?.uri.pathSegments.last, mime);
    final expires = _clock().add(life);
    final entry = _Entry(
      id: id,
      tokenHash: _sha256(utf8.encode(token)),
      name: name,
      mime: mime,
      client: client,
      expires: expires,
      file: file,
      bytes: bytes == null ? null : Uint8List.fromList(bytes),
      length: length,
      listener: listener,
    );
    entry.timer = Timer(life, () => revoke(id));
    _entries[id] = entry;
    listener.entries.add(id);
    return HostedMedia(
      id: id,
      url: Uri(
        scheme: 'http',
        host: bind.address,
        port: listener.server.port,
        pathSegments: ['m', token, name],
      ),
      client: client,
      expires: expires,
    );
  }

  @override
  Future<void> revoke(String id) async {
    final entry = _entries.remove(id);
    if (entry == null) return;
    entry.revoked = true;
    entry.timer?.cancel();
    final listener = entry.listener;
    listener.entries.remove(id);
    if (listener.entries.isEmpty) await _stop(listener);
  }

  @override
  Future<void> revokeFor(InternetAddress client) async {
    for (final e in [..._entries.values]) {
      if (e.client == client) await revoke(e.id);
    }
  }

  @override
  Future<void> close() async {
    _closed = true;
    for (final id in [..._entries.keys]) {
      await revoke(id);
    }
    for (final l in [..._listeners.values]) {
      await _stop(l);
    }
  }

  Future<List<InternetAddress>> _locals(InternetAddress client) async {
    if (client.isLoopback) return [InternetAddress.loopbackIPv4];
    try {
      return await _localAddresses();
    } on SocketException {
      return const [];
    }
  }

  Future<_Listener> _listenerFor(InternetAddress bind) async {
    final key = bind.address;
    final open = _listeners[key];
    if (open != null) return open;
    final starting = _starting[key] ??= _start(bind);
    try {
      return await starting;
    } finally {
      _starting.remove(key);
    }
  }

  Future<_Listener> _start(InternetAddress bind) async {
    final socket = await ServerSocket.bind(bind, 0);
    final perClient = <String, int>{};
    final gated = _GatedServerSocket(socket, (s) {
      final from = s.remoteAddress.address;
      final count = (perClient[from] ?? 0) + 1;
      if (count > maxConnectionsPerClient) return null;
      perClient[from] = count;
      return _CountedSocket(s, () {
        final left = (perClient[from] ?? 1) - 1;
        if (left <= 0) {
          perClient.remove(from);
        } else {
          perClient[from] = left;
        }
      });
    });
    final server = HttpServer.listenOn(gated)
      ..idleTimeout = idleTimeout
      ..autoCompress = false
      ..serverHeader = null;
    final listener = _Listener(server, socket);
    _listeners[bind.address] = listener;
    server.listen(
      (request) => _handle(request).catchError((Object _) {
        // A device that hangs up mid-file is normal (it seeks or stops).
      }),
      onError: (Object _) {},
    );
    return listener;
  }

  Future<void> _stop(_Listener listener) async {
    if (_listeners[listener.server.address.address] == listener) {
      _listeners.remove(listener.server.address.address);
    }
    // A server made with listenOn leaves its socket open when it closes.
    await listener.server.close(force: true);
    await listener.socket.close();
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    final segments = request.uri.pathSegments;
    final wellFormed =
        segments.length == 3 &&
        segments[0] == 'm' &&
        !request.uri.hasQuery &&
        (request.method == 'GET' || request.method == 'HEAD');
    // The hash and the full scan run for every request, so a wrong token,
    // a wrong address and a wrong path all take the same work.
    final hash = _sha256(utf8.encode(segments.length > 1 ? segments[1] : ''));
    _Entry? found;
    for (final e in _entries.values) {
      if (_sameBytes(e.tokenHash, hash)) found = e;
    }
    final from = request.connectionInfo?.remoteAddress;
    final entry = found;
    if (!wellFormed ||
        entry == null ||
        entry.revoked ||
        from == null ||
        from != entry.client ||
        segments[2] != entry.name ||
        !_clock().isBefore(entry.expires)) {
      return _notFound(response);
    }
    await _send(request, entry);
  }

  static Future<void> _notFound(HttpResponse response) async {
    response
      ..statusCode = HttpStatus.notFound
      ..headers.contentType = ContentType.text
      ..headers.set(HttpHeaders.cacheControlHeader, 'no-store')
      ..contentLength = _notFoundBody.length
      ..add(_notFoundBody);
    await response.close();
  }

  Future<void> _send(HttpRequest request, _Entry entry) async {
    final response = request.response;
    final size = entry.length;
    final headers = response.headers
      ..contentType = ContentType.parse(entry.mime)
      ..set(HttpHeaders.acceptRangesHeader, 'bytes')
      ..set(HttpHeaders.cacheControlHeader, 'no-store');
    // DLNA TVs ask whether the file can be streamed and seeked.
    if (request.headers.value('getcontentfeatures.dlna.org') == '1') {
      headers
        ..set(
          'transferMode.dlna.org',
          entry.isPhoto ? 'Interactive' : 'Streaming',
        )
        ..set(
          'contentFeatures.dlna.org',
          'DLNA.ORG_OP=01;DLNA.ORG_CI=0;'
              'DLNA.ORG_FLAGS=01700000000000000000000000000000',
        );
    }
    var start = 0;
    var end = size - 1;
    final range = parseByteRange(request.headers.value('range'), size);
    if (range == byteRangeUnsatisfiable) {
      response
        ..statusCode = HttpStatus.requestedRangeNotSatisfiable
        ..contentLength = 0;
      headers.set(HttpHeaders.contentRangeHeader, 'bytes */$size');
      await response.close();
      return;
    }
    if (range != null) {
      (start, end) = range;
      response.statusCode = HttpStatus.partialContent;
      headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$size');
    }
    response.contentLength = size == 0 ? 0 : end - start + 1;
    if (request.method == 'HEAD' || size == 0) {
      await response.close();
      return;
    }
    final Stream<List<int>> body = entry.bytes != null
        ? Stream.value(Uint8List.sublistView(entry.bytes!, start, end + 1))
        : entry.file!.openRead(start, end + 1);
    // A revoked file stops at the next chunk, cutting the connection.
    await response.addStream(body.takeWhile((_) => !entry.revoked));
    await response.close();
  }
}

/// [client]'s side of a local address: loopback for a loopback client,
/// otherwise the first IPv4 address in [locals] on the same /24. Never a
/// wildcard address, and null when none fits or [client] is not IPv4.
InternetAddress? bindAddressFor(
  InternetAddress client,
  List<InternetAddress> locals,
) {
  if (client.type != InternetAddressType.IPv4) return null;
  if (client.isLoopback) return InternetAddress.loopbackIPv4;
  final c = client.rawAddress;
  for (final a in locals) {
    if (a.type != InternetAddressType.IPv4 || a.isLoopback) continue;
    final b = a.rawAddress;
    if (b.every((x) => x == 0) || a == InternetAddress.anyIPv4) continue;
    if (b[0] == c[0] && b[1] == c[1] && b[2] == c[2] && b[3] != c[3]) {
      return a;
    }
  }
  return null;
}

/// What [parseByteRange] returns for a range past the end of the file.
const byteRangeUnsatisfiable = (-1, -1);

/// The one byte range a `Range` header asks for, inclusive, within [size];
/// null for no header, a header in another unit, or several ranges (the
/// whole file is sent then, as HTTP allows); [byteRangeUnsatisfiable] when
/// it starts past the end.
(int, int)? parseByteRange(String? header, int size) {
  if (header == null) return null;
  final m = RegExp(r'^\s*bytes\s*=\s*(\d*)\s*-\s*(\d*)\s*$').firstMatch(header);
  if (m == null) return null;
  final first = m[1]!;
  final last = m[2]!;
  if (first.isEmpty && last.isEmpty) return null;
  if (first.isEmpty) {
    final suffix = int.tryParse(last);
    if (suffix == null) return null;
    if (suffix == 0 || size == 0) return byteRangeUnsatisfiable;
    return (suffix >= size ? 0 : size - suffix, size - 1);
  }
  final start = int.tryParse(first);
  if (start == null) return null;
  if (start >= size) return byteRangeUnsatisfiable;
  var end = last.isEmpty ? size - 1 : int.tryParse(last) ?? size - 1;
  if (end < start) return null;
  if (end >= size) end = size - 1;
  return (start, end);
}

/// The last path segment of a served file, safe in a URL and short: the
/// file's own name with anything but letters, digits, `.`, `_` and `-`
/// replaced, or `media` with an extension from [mime].
String safeMediaName(String? name, String mime) {
  var safe = (name ?? '')
      .replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_')
      .replaceAll(RegExp(r'^[._]+'), '');
  if (safe.length > 64) safe = safe.substring(safe.length - 64);
  if (safe.isEmpty || !safe.contains('.')) {
    safe = '${safe.isEmpty ? 'media' : safe}.${_extensionFor(mime)}';
  }
  return safe;
}

String _extensionFor(String mime) => switch (mime.toLowerCase()) {
  'image/jpeg' => 'jpg',
  'image/png' => 'png',
  'image/gif' => 'gif',
  'image/webp' => 'webp',
  'video/mp4' => 'mp4',
  'video/webm' => 'webm',
  'video/quicktime' => 'mov',
  'video/x-matroska' => 'mkv',
  'audio/mpeg' => 'mp3',
  'audio/mp4' || 'audio/aac' => 'm4a',
  'audio/wav' || 'audio/x-wav' || 'audio/wave' => 'wav',
  'audio/flac' => 'flac',
  'audio/ogg' => 'ogg',
  _ => 'bin',
};

/// [text] with the token of any link this server made hidden, for a
/// player's `source` that echoes the link back: a token never leaves the
/// device it was served to.
String redactHostedLinks(String text) =>
    text.replaceAll(RegExp(r'/m/[A-Za-z0-9_-]{43}/'), '/m/<hidden>/');

final _mimePattern = RegExp(r'^[a-z]+/[A-Za-z0-9.+-]{1,64}$');
final _notFoundBody = utf8.encode('not found\n');

Uint8List _sha256(List<int> data) =>
    SHA256Digest().process(Uint8List.fromList(data));

/// Compares two hashes in time that does not depend on where they differ.
bool _sameBytes(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

Future<List<InternetAddress>> _interfaceAddresses() async => [
  for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4))
    ...i.addresses,
];

class _Entry {
  _Entry({
    required this.id,
    required this.tokenHash,
    required this.name,
    required this.mime,
    required this.client,
    required this.expires,
    required this.file,
    required this.bytes,
    required this.length,
    required this.listener,
  });

  final String id;
  final Uint8List tokenHash;
  final String name;
  final String mime;
  final InternetAddress client;
  final DateTime expires;
  final File? file;
  final Uint8List? bytes;
  final int length;
  final _Listener listener;
  Timer? timer;
  var revoked = false;

  bool get isPhoto => mime.startsWith('image/');
}

class _Listener {
  _Listener(this.server, this.socket);

  final HttpServer server;
  final ServerSocket socket;
  final entries = <String>{};
}

/// A [ServerSocket] that hands the HTTP server only the connections
/// [admit] lets in (as the socket it returns), destroying the rest at once.
class _GatedServerSocket extends Stream<Socket> implements ServerSocket {
  _GatedServerSocket(this._inner, this._admit);

  final ServerSocket _inner;
  final Socket? Function(Socket socket) _admit;

  @override
  StreamSubscription<Socket> listen(
    void Function(Socket event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _inner
      .map((s) {
        final admitted = _admit(s);
        if (admitted == null) s.destroy();
        return admitted;
      })
      .where((s) => s != null)
      .cast<Socket>()
      .listen(
        onData,
        onError: onError,
        onDone: onDone,
        cancelOnError: cancelOnError,
      );

  @override
  InternetAddress get address => _inner.address;

  @override
  int get port => _inner.port;

  @override
  Future<ServerSocket> close() async {
    await _inner.close();
    return this;
  }
}

/// A connection that calls [_release] once when it ends, however it ends:
/// [Socket.done] does not complete when the socket is destroyed.
class _CountedSocket extends StreamView<Uint8List> implements Socket {
  _CountedSocket(this._socket, this._release) : super(_socket);

  final Socket _socket;
  final void Function() _release;
  var _released = false;

  void _end() {
    if (_released) return;
    _released = true;
    _release();
  }

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _socket.listen(
    onData,
    onError: (Object e, StackTrace s) {
      _end();
      if (onError is void Function(Object, StackTrace)) {
        onError(e, s);
      } else if (onError is void Function(Object)) {
        onError(e);
      }
    },
    onDone: () {
      _end();
      onDone?.call();
    },
    cancelOnError: cancelOnError,
  );

  @override
  void destroy() {
    _end();
    _socket.destroy();
  }

  @override
  Future<void> close() {
    _end();
    return _socket.close();
  }

  @override
  Encoding get encoding => _socket.encoding;

  @override
  set encoding(Encoding value) => _socket.encoding = value;

  @override
  void add(List<int> data) => _socket.add(data);

  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      _socket.addError(error, stackTrace);

  @override
  Future<void> addStream(Stream<List<int>> stream) => _socket.addStream(stream);

  @override
  Future<void> get done => _socket.done;

  @override
  Future<void> flush() => _socket.flush();

  @override
  void write(Object? object) => _socket.write(object);

  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) =>
      _socket.writeAll(objects, separator);

  @override
  void writeCharCode(int charCode) => _socket.writeCharCode(charCode);

  @override
  void writeln([Object? object = '']) => _socket.writeln(object);

  @override
  InternetAddress get address => _socket.address;

  @override
  InternetAddress get remoteAddress => _socket.remoteAddress;

  @override
  int get port => _socket.port;

  @override
  int get remotePort => _socket.remotePort;

  @override
  bool setOption(SocketOption option, bool enabled) =>
      _socket.setOption(option, enabled);

  @override
  Uint8List getRawOption(RawSocketOption option) =>
      _socket.getRawOption(option);

  @override
  void setRawOption(RawSocketOption option) => _socket.setRawOption(option);
}
