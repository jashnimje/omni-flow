import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:omniflow_engine/src/codecs/proto_wire.dart';
import 'package:omniflow_engine/src/devices/esphome/esphome_frames.dart';
import 'package:omniflow_engine/src/devices/esphome/noise.dart';

/// A loopback ESPHome device running the device side of the native API,
/// in the message shapes of aioesphomeapi `api.proto` and the framing of
/// its `_frame_helper/` (plaintext, or Noise as the responder of
/// Noise_NNpsk0_25519_ChaChaPoly_SHA256 with the `NoiseAPIInit\0\0`
/// prologue).
class FakeEsphome {
  FakeEsphome._(this._server, {this.psk, this.password = ''}) {
    _server.listen(_client);
  }

  static Future<FakeEsphome> start({
    Uint8List? psk,
    String password = '',
  }) async => FakeEsphome._(
    await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
    psk: psk,
    password: password,
  );

  final ServerSocket _server;
  final Uint8List? psk;
  final String password;
  final name = 'kitchen-node';
  final mac = 'A4:CF:12:01:02:03';

  int get port => _server.port;

  /// Every message type a client sent, in order.
  final received = <int>[];

  /// Commands a client sent, decoded, newest last.
  final commands = <Map<String, Object?>>[];
  var connections = 0;
  var pingsAnswered = 0;
  var timeAsked = 0;
  final _sessions = <_Session>[];

  /// Entity keys, as fixed32.
  static const relay = 0x1001, light = 0x1002, temperature = 0x1003;
  static const door = 0x1004, status = 0x1005, restart = 0x1006;
  static const fanSpeed = 0x1007, mode = 0x1008;

  var relayOn = false;
  var lightOn = true;
  var brightness = 0.5;
  var rgb = (1.0, 0.5, 0.0);
  var mireds = 370.0;
  var temp = 21.4;
  var doorOpen = true;
  var number = 40.0;
  var option = 'auto';

  /// Sends a state change to every client, as the device does when a
  /// sensor reads a new value.
  void pushTemperature(double value) {
    temp = value;
    for (final s in _sessions) {
      s.send(25, _sensorState(temperature, value));
    }
  }

  /// The device asks the client for a ping and the time, as ESPHome does.
  void askPingAndTime() {
    for (final s in _sessions) {
      s.send(7, Uint8List(0));
      s.send(36, Uint8List(0));
    }
  }

  /// Drops every client, as a device that restarts does.
  void dropAll() {
    for (final s in [..._sessions]) {
      s.socket.destroy();
    }
    _sessions.clear();
  }

  void _client(Socket socket) {
    connections++;
    final session = _Session(this, socket);
    _sessions.add(session);
    socket.done.whenComplete(() => _sessions.remove(session)).ignore();
  }

  void _onMessage(_Session s, int type, Uint8List data) {
    received.add(type);
    final m = ProtoMessage.decode(data);
    switch (type) {
      case 1:
        s.send(
          2,
          (ProtoWriter()
                ..varint(1, 1)
                ..varint(2, 10)
                ..string(3, 'kitchen-node (esphome v2025.6.0)')
                ..string(4, name))
              .toBytes(),
        );
      case 3:
        s.send(
          4,
          (ProtoWriter()
                ..boolean(1, password.isNotEmpty && m.string(1) != password))
              .toBytes(),
        );
      case 5:
        s.send(6, Uint8List(0));
        s.socket.destroy();
      case 7:
        s.send(8, Uint8List(0));
      case 8:
        pingsAnswered++;
      case 37:
        timeAsked++;
      case 9:
        s.send(
          10,
          (ProtoWriter()
                ..boolean(1, password.isNotEmpty)
                ..string(2, name)
                ..string(3, mac)
                ..string(4, '2025.6.0')
                ..string(5, 'Jun 1 2025, 10:00:00')
                ..string(6, 'esp32dev')
                ..string(12, 'Espressif')
                ..string(13, 'Kitchen node'))
              .toBytes(),
        );
      case 11:
        _listEntities(s);
      case 20:
        _sendStates(s);
      case 33:
        relayOn = m.boolean(2) ?? false;
        commands.add({'switch': m.integer(1), 'state': relayOn});
        s.send(
          26,
          (ProtoWriter()
                ..fixed32(1, relay)
                ..boolean(2, relayOn))
              .toBytes(),
        );
      case 32:
        final c = <String, Object?>{'light': m.integer(1)};
        if (m.boolean(2) == true) {
          lightOn = m.boolean(3) ?? false;
          c['state'] = lightOn;
        }
        if (m.boolean(4) == true) {
          brightness = m.float32(5)!;
          c['brightness'] = brightness;
        }
        if (m.boolean(6) == true) {
          rgb = (m.float32(7)!, m.float32(8)!, m.float32(9)!);
          c['rgb'] = [rgb.$1, rgb.$2, rgb.$3];
        }
        if (m.boolean(12) == true) {
          mireds = m.float32(13)!;
          c['mireds'] = mireds;
        }
        commands.add(c);
        s.send(24, _lightState());
      case 62:
        commands.add({'button': m.integer(1)});
      case 51:
        number = m.float32(2)!;
        commands.add({'number': m.integer(1), 'state': number});
        s.send(
          50,
          (ProtoWriter()
                ..fixed32(1, fanSpeed)
                ..float32(2, number))
              .toBytes(),
        );
      case 54:
        option = m.string(2)!;
        commands.add({'select': m.integer(1), 'state': option});
        s.send(
          53,
          (ProtoWriter()
                ..fixed32(1, mode)
                ..string(2, option))
              .toBytes(),
        );
    }
  }

  void _listEntities(_Session s) {
    ProtoWriter base(String objectId, int key, String name) => ProtoWriter()
      ..string(1, objectId)
      ..fixed32(2, key)
      ..string(3, name)
      ..string(4, 'kitchen-node$objectId');
    s.send(17, base('relay', relay, 'Relay').toBytes());
    // Colour modes RGB (35) and COLOR_TEMPERATURE (11), packed.
    s.send(
      15,
      (base('desk_light', light, 'Desk light')
            ..bytes(12, [35, 11])
            ..float32(9, 153)
            ..float32(10, 500))
          .toBytes(),
    );
    s.send(
      16,
      (base('temperature', temperature, 'Temperature')
            ..string(6, '°C')
            ..varint(7, 1))
          .toBytes(),
    );
    s.send(12, (base('door', door, 'Door')..string(5, 'door')).toBytes());
    s.send(18, base('status', status, 'Status').toBytes());
    s.send(61, base('restart', restart, 'Restart').toBytes());
    s.send(
      49,
      (base('fan_speed', fanSpeed, 'Fan speed')
            ..float32(6, 0)
            ..float32(7, 100)
            ..float32(8, 1)
            ..string(11, '%'))
          .toBytes(),
    );
    s.send(
      52,
      (base('mode', mode, 'Mode')
            ..string(6, 'auto')
            ..string(6, 'manual'))
          .toBytes(),
    );
    // A kind OmniFlow does not use (a camera) is skipped.
    s.send(43, base('cam', 0x2000, 'Camera').toBytes());
    s.send(19, Uint8List(0));
  }

  void _sendStates(_Session s) {
    s.send(
      26,
      (ProtoWriter()
            ..fixed32(1, relay)
            ..boolean(2, relayOn))
          .toBytes(),
    );
    s.send(24, _lightState());
    s.send(25, _sensorState(temperature, temp));
    s.send(
      21,
      (ProtoWriter()
            ..fixed32(1, door)
            ..boolean(2, doorOpen))
          .toBytes(),
    );
    s.send(
      27,
      (ProtoWriter()
            ..fixed32(1, status)
            ..string(2, 'ok'))
          .toBytes(),
    );
    s.send(
      50,
      (ProtoWriter()
            ..fixed32(1, fanSpeed)
            ..float32(2, number))
          .toBytes(),
    );
    s.send(
      53,
      (ProtoWriter()
            ..fixed32(1, mode)
            ..string(2, option))
          .toBytes(),
    );
  }

  Uint8List _lightState() =>
      (ProtoWriter()
            ..fixed32(1, light)
            ..boolean(2, lightOn)
            ..float32(3, brightness)
            ..float32(4, rgb.$1)
            ..float32(5, rgb.$2)
            ..float32(6, rgb.$3)
            ..float32(8, mireds)
            ..varint(11, 35))
          .toBytes();

  static Uint8List _sensorState(int key, double value) =>
      (ProtoWriter()
            ..fixed32(1, key)
            ..float32(2, value))
          .toBytes();

  Future<void> close() async {
    dropAll();
    await _server.close();
  }
}

class _Session {
  _Session(this.device, this.socket) {
    if (device.psk == null) {
      _framer = PlainFramer();
    } else {
      _frames = NoiseFrames();
    }
    socket.listen(_data, onError: (_) {}, onDone: () {});
  }

  final FakeEsphome device;
  final Socket socket;
  EsphomeFramer? _framer;
  NoiseFrames? _frames;
  var _sawHello = false;

  void send(int type, Uint8List data) {
    final framer = _framer;
    if (framer == null) return;
    try {
      socket.add(framer.encode(type, data));
    } on Object {
      // The client went away.
    }
  }

  void _data(Uint8List chunk) {
    try {
      final framer = _framer;
      if (framer != null) {
        for (final (type, data) in framer.add(chunk)) {
          device._onMessage(this, type, data);
        }
        return;
      }
      for (final frame in _frames!.add(chunk)) {
        _handshake(frame);
        if (_framer != null) return;
      }
    } on EsphomeFrameException {
      if (device.psk == null) {
        // A plaintext device drops a client speaking Noise.
        socket.destroy();
      } else {
        // An encrypted device tells a plaintext client, in a Noise frame.
        socket.add(
          NoiseFrames.frame([0x01, ...ascii.encode('Bad indicator byte')]),
        );
        socket.destroy();
      }
    }
  }

  void _handshake(Uint8List frame) {
    if (!_sawHello) {
      _sawHello = true;
      return;
    }
    final hello = NoiseFrames.frame([
      0x01,
      ...utf8.encode(device.name),
      0,
      ...ascii.encode(device.mac.replaceAll(':', '').toLowerCase()),
      0,
    ]);
    final hs = NoiseHandshake(initiator: false, psk: device.psk!);
    try {
      if (frame.isEmpty || frame[0] != 0x00) throw NoiseDecryptException('x');
      hs.readMessage(frame.sublist(1));
    } on NoiseDecryptException {
      socket.add(hello);
      socket.add(
        NoiseFrames.frame([0x01, ...ascii.encode('Handshake MAC failure')]),
      );
      socket.destroy();
      return;
    }
    final reply = hs.writeMessage();
    socket.add(hello);
    socket.add(NoiseFrames.frame([0x00, ...reply]));
    final (send, receive) = hs.split();
    _framer = NoiseFramer(send, receive, _frames);
  }
}
