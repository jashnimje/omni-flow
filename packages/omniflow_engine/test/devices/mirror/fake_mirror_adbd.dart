import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:omniflow_engine/src/devices/adb/adb_protocol.dart';
import 'package:omniflow_engine/src/devices/mirror/mirror_packets.dart';
import 'package:omniflow_engine/src/devices/mirror/scrcpy_server.dart';

/// The SPS and PPS a real scrcpy 5.0.1 server sent from the Android 17
/// emulator at `max_size=640` (Constrained Baseline, 286 by 640, coded as
/// 288 by 640 with a crop), with their Annex B start codes.
const emulatorSpsPps =
    '000000016742c0298d6812051eb9083008303c2211a8'
    '0000000168ce01a835c8';

/// A canned H.264 stream as the scrcpy encoder outputs it: one config
/// packet with SPS and PPS, an IDR picture, then [frames] - 1 P pictures,
/// each one slice with `first_mb_in_slice` 0. The slice bodies are filler
/// with no zero bytes, so no start code appears inside them.
List<MirrorPacket> cannedPackets({int frames = 30, int seed = 3}) {
  final rng = Random(seed);
  return [
    MirrorPacket(Uint8List.fromList(_hex(emulatorSpsPps)), config: true),
    for (var i = 0; i < frames; i++)
      MirrorPacket(
        Uint8List.fromList([
          0,
          0,
          0,
          1,
          i == 0 ? 0x65 : 0x41,
          i == 0 ? 0x88 : 0x9a,
          for (var j = 0; j < (i == 0 ? 9000 : 400 + rng.nextInt(3000)); j++)
            1 + rng.nextInt(255),
        ]),
        keyFrame: i == 0,
        ptsUs: i * 33333,
      ),
  ];
}

/// [cannedPackets] as plain Annex B, as `raw_stream=true` alone sends it.
Uint8List cannedH264({int frames = 30}) => Uint8List.fromList([
  for (final p in cannedPackets(frames: frames)) ...p.payload,
]);

/// [packets] with scrcpy's 12-byte frame header each, as the server writes
/// them with `send_frame_meta=true` (`Streamer.writeFrameMeta`: a u64 of
/// flags and PTS, bit 62 config and bit 61 key frame, then a u32 size).
Uint8List scrcpyFramed(List<MirrorPacket> packets) {
  final out = BytesBuilder();
  for (final p in packets) {
    final header = ByteData(12)
      ..setUint64(0, p.config ? 1 << 62 : p.ptsUs | (p.keyFrame ? 1 << 61 : 0))
      ..setUint32(8, p.payload.length);
    out
      ..add(header.buffer.asUint8List())
      ..add(p.payload);
  }
  return out.takeBytes();
}

List<int> _hex(String s) => [
  for (var i = 0; i < s.length; i += 2)
    int.parse(s.substring(i, i + 2), radix: 16),
];

/// A loopback adbd for the mirror, following the ADB transport protocol
/// (AOSP `packages/modules/adb/protocol.txt`): a CNXN answered at once, as
/// a device with `ro.adb.secure=0` does, then OPEN, OKAY, WRTE and CLSE.
///
/// It serves the sync service (STAT, SEND, QUIT, as `file_sync_service`
/// does), `shell:` for `sha256sum`, `true` and the guarded kill, and the
/// scrcpy server: `exec:` with the start line prints the pid line and
/// keeps running, the `localabstract:scrcpy_<scid>` socket is refused
/// until the server listens, as adbd refuses a socket nothing listens on,
/// and then sends [stream] and stays open. Closing the video socket ends
/// the server, as its next write fails.
class FakeMirrorAdbd {
  FakeMirrorAdbd._(this._server) {
    _server.listen(_serve);
  }

  static Future<FakeMirrorAdbd> start() async => FakeMirrorAdbd._(
    await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
  );

  final ServerSocket _server;
  final _sockets = <Socket>[];
  int get port => _server.port;

  /// Files on the TV, by path.
  final files = <String, Uint8List>{};

  /// Every service opened, in order (`sync:`, `shell:...`, `exec:...`).
  final opened = <String>[];

  /// Every sync request, as `SEND /path`.
  final syncRequests = <String>[];

  /// What `sha256sum` prints the hash as, by path: by default the real
  /// hash of the file.
  final sums = <String, String>{};

  /// The video the server sends, framed as scrcpy frames it.
  List<MirrorPacket> packets = cannedPackets();
  Uint8List get stream => scrcpyFramed(packets);

  /// How the video is cut into WRTE messages, to cross NAL boundaries.
  int chunk = 1500;

  /// How many refused opens of the video socket before the server listens.
  int refuseVideo = 2;

  /// The server prints this and exits instead of streaming.
  String? serverError;

  /// Drops the whole connection right after the video was sent.
  bool dropAfterVideo = false;

  static const pid = 4242;

  /// The server's session id, once it was started.
  String? scid;
  var serverRunning = false;
  var videoClosed = false;
  final kills = <String>[];

  int? _execLocal;
  int? _execRemote;
  void Function()? _endServer;

  void dropAll() {
    for (final s in [..._sockets]) {
      s.destroy();
    }
    _sockets.clear();
  }

  Future<void> close() async {
    dropAll();
    await _server.close();
  }

  void _serve(Socket socket) {
    _sockets.add(socket);
    socket.done.then<void>((_) {}, onError: (Object _) {});
    final reader = AdbMessageReader();
    var nextId = 500;
    final syncs = <int, _Sync>{};
    void send(int command, int a0, int a1, [List<int> data = const []]) {
      try {
        socket.add(
          AdbMessage(command, a0, a1, Uint8List.fromList(data)).encode(),
        );
      } on StateError {
        // The host closed it.
      }
    }

    void write(int remote, int local, List<int> data) {
      for (var i = 0; i < data.length; i += chunk) {
        send(
          AdbCommand.wrte,
          remote,
          local,
          data.sublist(i, min(i + chunk, data.length)),
        );
      }
    }

    int? videoRemote;
    int? videoLocal;
    void endServer() {
      if (!serverRunning) return;
      serverRunning = false;
      if (_execRemote != null) send(AdbCommand.clse, _execRemote!, _execLocal!);
      if (videoRemote != null && !videoClosed) {
        send(AdbCommand.clse, videoRemote!, videoLocal!);
      }
    }

    socket.listen(
      (bytes) {
        for (final m in reader.add(bytes)) {
          switch (m.command) {
            case AdbCommand.cnxn:
              send(
                AdbCommand.cnxn,
                adbVersion,
                256 * 1024,
                utf8.encode('device::ro.product.model=FakeTV;\x00'),
              );
            case AdbCommand.wrte:
              send(AdbCommand.okay, m.arg1, m.arg0);
              syncs[m.arg1]?.add(m.data);
            case AdbCommand.clse:
              syncs.remove(m.arg1);
              if (m.arg1 == videoRemote && !videoClosed) {
                videoClosed = true;
                endServer();
              }
            case AdbCommand.open:
              final name = utf8.decode(m.data).replaceAll('\x00', '');
              opened.add(name);
              final local = m.arg0;
              final remote = nextId++;
              if (name == 'sync:') {
                syncs[remote] = _Sync(
                  this,
                  (data) => write(remote, local, data),
                  () {
                    syncs.remove(remote);
                    send(AdbCommand.clse, remote, local);
                  },
                );
                send(AdbCommand.okay, remote, local);
              } else if (name.startsWith('shell:')) {
                send(AdbCommand.okay, remote, local);
                final out = _shell(name.substring(6), endServer);
                if (out.isNotEmpty) write(remote, local, utf8.encode(out));
                send(AdbCommand.clse, remote, local);
              } else if (name.startsWith('exec:')) {
                send(AdbCommand.okay, remote, local);
                final id = RegExp(r'scid=([0-9a-f]{8})').firstMatch(name);
                scid = id?.group(1);
                write(
                  remote,
                  local,
                  utf8.encode(
                    '$scrcpyPidMarker$pid\n'
                    '[server] INFO: Device: [Fake] FakeTV (Android 12)\n',
                  ),
                );
                if (serverError != null) {
                  write(remote, local, utf8.encode('$serverError\n'));
                  send(AdbCommand.clse, remote, local);
                  continue;
                }
                serverRunning = true;
                _execLocal = local;
                _execRemote = remote;
                _endServer = endServer;
              } else if (name.startsWith('localabstract:')) {
                if (!serverRunning ||
                    name != 'localabstract:scrcpy_$scid' ||
                    refuseVideo > 0) {
                  if (refuseVideo > 0) refuseVideo--;
                  send(AdbCommand.clse, 0, local);
                  continue;
                }
                videoRemote = remote;
                videoLocal = local;
                send(AdbCommand.okay, remote, local);
                write(remote, local, stream);
                if (dropAfterVideo) {
                  socket.flush().whenComplete(socket.destroy);
                }
              } else {
                send(AdbCommand.clse, 0, local);
              }
          }
        }
      },
      onError: (Object _) {},
      onDone: () {
        _sockets.remove(socket);
        serverRunning = false;
      },
    );
  }

  /// Ends the server on the TV side, as a TV that turned off its screen
  /// capture does.
  void stopServer() => _endServer?.call();

  String _shell(String line, void Function() endServer) {
    if (line == 'true') return '';
    final sum = RegExp(r'^sha256sum (\S+)$').firstMatch(line);
    if (sum != null) {
      final path = sum.group(1)!;
      final file = files[path];
      if (file == null) return 'sha256sum: $path: No such file or directory\n';
      return '${sums[path] ?? sha256Hex(file)}  $path\n';
    }
    final kill = RegExp(
      r'^grep -q scid=([0-9a-f]{8}) /proc/(\d+)/cmdline 2>/dev/null && kill (\d+)$',
    ).firstMatch(line);
    if (kill != null) {
      kills.add(line);
      if (kill.group(1) == scid && kill.group(2) == '$pid') endServer();
      return '';
    }
    return '/system/bin/sh: unexpected line\n';
  }
}

/// The sync requests the mirror uses: STAT, SEND with DATA and DONE, QUIT.
class _Sync {
  _Sync(this._adbd, this._reply, this._close);

  final FakeMirrorAdbd _adbd;
  final void Function(List<int>) _reply;
  final void Function() _close;
  var _buffer = Uint8List(0);
  String? _sendPath;
  BytesBuilder? _data;

  static List<int> _le32(int v) => [
    v & 0xff,
    (v >> 8) & 0xff,
    (v >> 16) & 0xff,
    (v >> 24) & 0xff,
  ];

  void add(List<int> data) {
    _buffer = Uint8List.fromList([..._buffer, ...data]);
    while (_buffer.length >= 8) {
      final id = ascii.decode(_buffer.sublist(0, 4));
      final n = ByteData.sublistView(_buffer).getUint32(4, Endian.little);
      final length = id == 'DONE' ? 0 : n;
      if (_buffer.length < 8 + length) return;
      final payload = _buffer.sublist(8, 8 + length);
      _buffer = Uint8List.fromList(_buffer.sublist(8 + length));
      _handle(id, payload);
    }
  }

  void _handle(String id, Uint8List payload) {
    if (_sendPath != null) {
      if (id == 'DATA') {
        _data!.add(payload);
      } else if (id == 'DONE') {
        _adbd.files[_sendPath!] = _data!.takeBytes();
        _sendPath = null;
        _reply([...ascii.encode('OKAY'), ..._le32(0)]);
      }
      return;
    }
    final arg = utf8.decode(payload);
    _adbd.syncRequests.add('$id $arg');
    switch (id) {
      case 'STAT':
        final file = _adbd.files[arg];
        _reply([
          ...ascii.encode('STAT'),
          ..._le32(file == null ? 0 : 0x81a4),
          ..._le32(file?.length ?? 0),
          ..._le32(file == null ? 0 : 1700000000),
        ]);
      case 'SEND':
        _sendPath = arg.substring(0, arg.lastIndexOf(','));
        _data = BytesBuilder();
      case 'QUIT':
        _close();
    }
  }
}
