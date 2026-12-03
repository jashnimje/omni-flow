import 'dart:convert';
import 'dart:io';

import '../manifest/driver_manifest.dart';
import '../template/template_renderer.dart';
import '../storage/secret_store.dart';
import '../transports/host_exec.dart';
import '../transports/ssh_executor.dart';
import '../transports/udp_transport.dart';
import 'device.dart';
import 'wiz_pilot.dart';

/// What a channel needs to deliver one rendered command.
class ChannelRequest {
  const ChannelRequest({
    required this.device,
    required this.manifest,
    required this.command,
    required this.context,
    this.allowPairing = true,
  });

  final Device device;
  final DriverManifest manifest;

  /// Whether the channel may start a pairing (a prompt on a TV) when the
  /// device does not know this engine yet. False for agents: pairing is the
  /// user's step, so the command fails with [PairingRequiredException].
  final bool allowPairing;

  /// The command template. Channels that send structured payloads receive it
  /// rendered. The exec channel renders it as argv itself.
  final Object? command;
  final TemplateContext context;
}

/// The reply a channel got back, as JSON when it has one.
class ChannelReply {
  const ChannelReply(this.json, {this.raw, this.sent});

  final Map<String, Object?>? json;
  final String? raw;

  /// The command as it went out, when the channel changed it on the way (a
  /// WiZ pilot fitted to the bulb), so the state written after it matches.
  final Map<String, Object?>? sent;
}

class CommandFailedException implements Exception {
  CommandFailedException(this.message);

  final String message;

  @override
  String toString() => 'CommandFailedException: $message';
}

/// The device is not paired with this engine, and the caller may not start
/// a pairing ([ChannelRequest.allowPairing] is false).
class PairingRequiredException extends CommandFailedException {
  /// Named by [name] when it has one: people know a TV by its name.
  PairingRequiredException(String deviceId, {String? name})
    : super(
        '${name == null || name.isEmpty ? deviceId : name} is not paired with '
        'OmniFlow yet. Pair it first: omni device pair $deviceId, or Pair in '
        'the device menu of the app',
      );
}

/// The device refuses commands until the user stores the secret setting
/// [secretKey] (a WiZ bulb whose firmware wants signed writes).
class SecretNeededException extends CommandFailedException {
  SecretNeededException(super.message, {required this.secretKey});

  /// The secret setting to store, never its value.
  final String secretKey;
}

/// Delivers a command over one transport type.
abstract interface class DriverChannel {
  Future<ChannelReply> send(ChannelRequest request);
}

/// JSON over UDP, expecting a reply from the device (WiZ, the OmniFlow MCU
/// protocol and similar).
///
/// With the transport option `"requestId": true` each command gets a fresh
/// `id` and only the reply carrying that id is accepted, so a late reply to
/// an earlier command is never mistaken for this one. For devices that echo
/// a fixed id (WiZ), `"matchMethod": true` accepts only a reply whose
/// `method` is the command's. A reply with an `error` field, or with
/// `"event": "error"`, fails the command.
///
/// With `"pilot": "wiz"` a write is fitted to what the bulb takes
/// ([fitWizPilot]) and, when the device has a `signingKey` secret, signed
/// as WiZ firmware that answers `"env": "pro"` wants. An error reply is
/// put in plain words and is never retried.
/// Signs a command just before it goes out, once its request id is in.
abstract interface class CommandSigner {
  /// The line to send for [payload], or null to send it unsigned.
  Future<String?> sign(ChannelRequest request, Map<String, Object?> payload);

  /// Told each error [reply] to a signed command. True when the command is
  /// worth signing again and sending once more (its counter was behind).
  bool refused(ChannelRequest request, Map<String, Object?> reply);
}

class UdpJsonChannel implements DriverChannel {
  UdpJsonChannel(
    this._udp, {
    this._renderer = const TemplateRenderer(),
    this._secrets,
    DateTime Function()? clock,
    this.onWarning,
    this.signer,
  }) : _clock = clock ?? DateTime.now;

  /// Signs the commands of the devices that want them signed (an OmniFlow
  /// board with a key).
  final CommandSigner? signer;

  final UdpTransport _udp;
  final TemplateRenderer _renderer;
  final SecretStore? _secrets;
  final DateTime Function() _clock;

  /// Told about something worth logging that does not fail the command
  /// (a signed reply whose hmac does not match).
  final void Function(String deviceId, String message)? onWarning;
  var _nextId = 0;

  /// Devices whose last reply said `"env": "pro"`, or did not.
  final _pro = <String, bool>{};

  @override
  Future<ChannelReply> send(ChannelRequest request) async {
    try {
      return await _send(request, again: true);
    } on _SignedAgain {
      return _send(request, again: false);
    }
  }

  Future<ChannelReply> _send(
    ChannelRequest request, {
    required bool again,
  }) async {
    var payload = _renderer.render(request.command, request.context);
    final wiz = isWizPilot(request.manifest) && payload is Map;
    final name = request.device.name.isEmpty
        ? request.device.id
        : request.device.name;
    final bulb = wiz ? WizBulb.of(request.device) : null;
    String? key;
    if (wiz) {
      payload = fitWizPilot(Map<String, Object?>.from(payload), bulb, name);
      final stored = await _secrets?.read(
        deviceSecretKey(request.device.id, wizSigningKey),
      );
      key = stored != null && wizKeyPattern.hasMatch(stored.trim())
          ? stored.trim()
          : null;
    }
    final sent = payload;
    final sign =
        key != null &&
        isWizWrite((payload as Map)['method']) &&
        _pro[request.device.id] != false;
    if (sign) {
      payload = signWizRequest(
        Map<String, Object?>.from(payload),
        key,
        timestamp: _clock().millisecondsSinceEpoch ~/ 1000,
      );
    }
    final port = request.device.port ?? request.manifest.transport.port;
    if (port == null) throw ArgumentError('no port for ${request.device.id}');
    final options = request.manifest.transport.options;
    int? id;
    if (options['requestId'] == true) {
      if (payload is! Map) {
        throw ArgumentError('a command with a request id renders to an object');
      }
      id = ++_nextId;
      payload = {...payload, 'id': id};
    }
    final method = options['matchMethod'] == true && payload is Map
        ? payload['method']
        : null;
    final reliability = request.manifest.reliability;
    final signed = payload is Map && signer != null
        ? await signer!.sign(request, Map<String, Object?>.from(payload))
        : null;
    final reply = await _udp.request(
      InternetAddress(request.device.host),
      port,
      utf8.encode(signed ?? (wiz ? wizJson(payload) : jsonEncode(payload))),
      timeout: Duration(milliseconds: reliability.timeoutMs),
      retries: reliability.retries,
      accept: id == null && method == null
          ? null
          : (d) {
              final json = _tryJson(d.text);
              // Some firmware leaves the method out of an error reply, and
              // waiting past it would turn a refusal into a timeout.
              return (id == null || json?['id'] == id) &&
                  (method == null ||
                      json?['method'] == method ||
                      (json?['error'] != null && json?['method'] == null));
            },
    );
    final decoded = _tryJson(reply.text);
    if (wiz && decoded != null) {
      // Older firmware answers without "env": "pro" and takes writes unsigned.
      if (isWizWrite((sent as Map)['method'])) {
        _pro[request.device.id] = decoded['env'] == 'pro';
      }
      if (key != null && wizReplyVerified(decoded, key) == false) {
        onWarning?.call(
          request.device.id,
          'the reply from $name is signed with another key',
        );
      }
      if (decoded['error'] != null) {
        throw wizErrorOf(
          decoded['error'],
          Map<String, Object?>.from(sent),
          bulb,
          name,
          signed: sign,
          pro: decoded['env'] == 'pro',
        );
      }
    }
    if (decoded != null && decoded['error'] != null) {
      throw CommandFailedException(
        '${request.device.id} replied with error ${jsonEncode(decoded['error'])}',
      );
    }
    if (decoded != null && decoded['event'] == 'error') {
      if (signed != null && signer!.refused(request, decoded) && again) {
        throw const _SignedAgain();
      }
      throw CommandFailedException(
        '${request.device.id}: ${decoded['message'] ?? 'error'}',
      );
    }
    return ChannelReply(
      decoded,
      raw: reply.text,
      sent: wiz ? Map<String, Object?>.from(sent as Map) : null,
    );
  }
}

/// A signed command was behind the device's counter: sign it and send it
/// once more.
class _SignedAgain implements Exception {
  const _SignedAgain();
}

/// Runs an argv on a host: this machine for `local`, SSH otherwise.
class ExecChannel implements DriverChannel {
  ExecChannel(this._executorFor, {this._renderer = const TemplateRenderer()});

  final HostExecutor Function(Device device) _executorFor;
  final TemplateRenderer _renderer;

  @override
  Future<ChannelReply> send(ChannelRequest request) async {
    final argv = renderArgv(
      request.command,
      request.context,
      renderer: _renderer,
    );
    final stdin = request.context.params['stdin'];
    final result = await _executorFor(request.device).run(
      argv,
      stdin: stdin is String ? stdin : null,
      timeout: Duration(milliseconds: request.manifest.reliability.timeoutMs),
    );
    if (!result.succeeded) {
      throw CommandFailedException(
        '${argv.first} exited ${result.exitCode}: ${result.stderr}',
      );
    }
    return ChannelReply({
      'exitCode': result.exitCode,
      'stdout': result.stdout,
      'stderr': result.stderr,
    }, raw: result.stdout);
  }
}

Map<String, Object?>? _tryJson(String text) {
  try {
    final decoded = jsonDecode(text);
    return decoded is Map ? Map<String, Object?>.from(decoded) : null;
  } on FormatException {
    return null;
  }
}

/// Picks how to run a command for [device]: on this machine when its host is
/// `local`, otherwise over SSH with the device's username and stored key.
HostExecutor Function(Device device) hostExecutors(SecretStore secrets) =>
    (device) {
      if (device.host == 'local') return const LocalExecutor();
      final username = device.settings['username'];
      if (username is! String || username.isEmpty) {
        throw ArgumentError('${device.id} has no username setting for SSH');
      }
      return SshExecutor(
        host: device.host,
        port: device.port ?? 22,
        username: username,
        privateKeySecret: deviceSecretKey(device.id, 'sshPrivateKey'),
        secrets: secrets,
      );
    };
