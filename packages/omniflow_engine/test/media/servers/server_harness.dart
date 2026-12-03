import 'dart:convert';
import 'dart:io';

import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:omniflow_engine/src/api/engine_core.dart';
import 'package:omniflow_engine/src/manifest/built_in_drivers.g.dart';
import 'package:omniflow_engine/src/media/media_backend.dart';
import 'package:omniflow_engine/src/media/media_commands.dart';
import 'package:omniflow_engine/src/media/servers/jellyfin_backend.dart';
import 'package:omniflow_engine/src/media/servers/kodi_backend.dart';
import 'package:omniflow_engine/src/media/servers/plex_backend.dart';

/// One request a fake server saw.
class Seen {
  Seen(this.method, this.uri, this.headers, this.body);

  final String method;
  final Uri uri;
  final HttpHeaders headers;
  final String body;

  String get path => uri.path;
  Map<String, String> get query => uri.queryParameters;
  Object? get json => body.isEmpty ? null : jsonDecode(body);
  String? header(String name) => headers.value(name);
}

/// What a fake answers: a status and a body. A Map or List body goes as
/// JSON, a String as XML.
typedef Answer = (int, Object?);

/// A loopback HTTP server that answers each request with [route].
class FakeServer {
  FakeServer._(this._server, this.route) {
    _server.listen((req) async {
      final body = await utf8.decoder.bind(req).join();
      final seen = Seen(req.method, req.uri, req.headers, body);
      this.seen.add(seen);
      final (status, reply) = route(seen);
      req.response.statusCode = status;
      if (reply is String) {
        req.response.headers.contentType = ContentType(
          'text',
          'xml',
          charset: 'utf-8',
        );
        req.response.write(reply);
      } else if (reply != null) {
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode(reply));
      }
      await req.response.close();
    });
  }

  static Future<FakeServer> start(Answer Function(Seen) route) async =>
      FakeServer._(
        await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
        route,
      );

  final HttpServer _server;
  Answer Function(Seen) route;
  final seen = <Seen>[];

  int get port => _server.port;
  Uri get base => Uri.parse('http://127.0.0.1:$port');

  /// The requests to [path], in order.
  List<Seen> to(String path) => seen.where((s) => s.path == path).toList();

  Future<void> close() => _server.close(force: true);
}

/// The driver source in `drivers/`.
String driverSource(String id) =>
    File('../../drivers/$id.omni_driver.json').readAsStringSync();

DriverManifest driver(String id) => DriverManifest.parseJson(driverSource(id));

/// An engine core holding the built-in drivers plus the three media server
/// drivers, an in-memory database and secrets.
class ServerHarness {
  ServerHarness._(this.db, this.udp, this.secrets, this.core, this.media);

  static Future<ServerHarness> open() async {
    final db = OmniDatabase.memory();
    final udp = await UdpTransport.bind();
    final secrets = InMemorySecretStore();
    final registry = DriverRegistry.withBuiltIns(
      sources: {
        ...builtInDriverSources,
        for (final id in [plexDriverId, jellyfinDriverId, kodiDriverId])
          '$id.omni_driver.json': driverSource(id),
      },
    );
    final serial = SerialChannel();
    final core = EngineCore(
      db: db,
      registry: registry,
      devices: DeviceService(
        registry: registry,
        store: DriftDeviceStore(db),
        channels: {TransportType.http: HttpChannel(secrets: secrets)},
      ),
      secrets: secrets,
      discovery: DeviceDiscovery(udp: UdpDiscovery(udp)),
      tap: null,
      serial: serial,
      mqtt: MqttChannel(secrets),
      boardChannel: BoardChannel(udp: UdpJsonChannel(udp), serial: serial),
      http: HttpChannel(secrets: secrets),
      tv: TvWebSocketChannel(secrets),
      adb: AdbChannel(secrets),
    );
    final media = MediaCommands(core, [
      PlexBackend(timeout: const Duration(seconds: 2)),
      JellyfinBackend(timeout: const Duration(seconds: 2)),
      KodiBackend(timeout: const Duration(seconds: 2)),
    ]);
    return ServerHarness._(db, udp, secrets, core, media);
  }

  final OmniDatabase db;
  final UdpTransport udp;
  final InMemorySecretStore secrets;
  final EngineCore core;
  final MediaCommands media;

  Future<void> add(
    String id,
    String driverId,
    FakeServer server, {
    Map<String, Object?> settings = const {},
  }) => DriftDeviceStore(db).put(
    Device(
      id: id,
      name: id,
      driverId: driverId,
      host: '127.0.0.1',
      port: server.port,
      settings: settings,
    ),
  );

  Future<void> secret(String id, String key, String value) =>
      secrets.write(deviceSecretKey(id, key), value);

  /// Runs a media command and gives its result, or the [ApiError] it threw.
  Future<Map<String, Object?>> call(
    String command,
    Map<String, Object?> args,
  ) => media.commands[command]!(args);

  MediaTarget target(Device device) =>
      MediaTarget(device, core.registry[device.driverId]!, secrets);

  Future<void> close() async {
    await media.close();
    udp.close();
    await db.close();
  }
}
