import 'dart:convert';
import 'dart:io';

import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:omniflow_engine/src/media/servers/jellyfin_backend.dart';
import 'package:omniflow_engine/src/media/servers/kodi_backend.dart';
import 'package:omniflow_engine/src/media/servers/plex_backend.dart';
import 'package:test/test.dart';

import 'server_harness.dart';

void main() {
  final plex = driver('plex_server');
  final jellyfin = driver('jellyfin_server');
  final kodi = driver('kodi');

  test('each manifest parses, and its HTTP options are clean', () {
    for (final id in ['plex_server', 'jellyfin_server', 'kodi']) {
      final m = DriverManifest.parse(jsonDecode(driverSource(id)));
      expect(m.id, id);
      expect(m.transport.type, TransportType.http);
      expect(httpTransportIssues(m), isEmpty, reason: id);
      expect(m.isHighRisk, isFalse, reason: id);
    }
  });

  test('each backend serves its own driver only', () {
    final backends = [PlexBackend(), JellyfinBackend(), KodiBackend()];
    for (final (m, name) in [
      (plex, 'plex'),
      (jellyfin, 'jellyfin'),
      (kodi, 'kodi'),
    ]) {
      expect(
        [
          for (final b in backends)
            if (b.serves(m)) b.name,
        ],
        [name],
      );
    }
    final roku = DriverManifest.parseJson(
      File('../../drivers/roku_ecp.omni_driver.json').readAsStringSync(),
    );
    expect(backends.where((b) => b.serves(roku)), isEmpty);
  });

  test('the secrets are secret settings, set up first, and named nowhere '
      'else', () {
    expect(plex.settings.single.key, 'token');
    expect(plex.settings.single.secret, isTrue);
    expect(plex.setup.map((s) => s.wireName), ['secret:token']);
    expect(plex.transport.options['auth'], {
      'header': 'X-Plex-Token',
      'secret': 'token',
    });
    expect(jellyfin.settings.map((s) => (s.key, s.secret)), [
      ('apiKey', true),
      ('userId', false),
    ]);
    expect(jellyfin.setup.map((s) => s.wireName), [
      'secret:apiKey',
      'configure:userId?',
    ]);
    expect(jellyfin.settings.first.help, contains('Dashboard'));
    expect(jellyfin.settings.first.help, contains('API keys'));
    expect(kodi.settings.map((s) => (s.key, s.secret)), [
      ('username', false),
      ('password', true),
    ]);
    expect(kodi.setup.map((s) => s.wireName), [
      'configure:username?',
      'secret:password?',
    ]);
    for (final id in ['plex_server', 'jellyfin_server', 'kodi']) {
      final source = driverSource(id);
      expect(source, isNot(contains(':secret:')), reason: id);
    }
  });

  test('Plex and Jellyfin have only sensors: players are the media '
      'commands\' job', () {
    for (final m in [plex, jellyfin]) {
      expect(m.capabilities.map((c) => c.type).toSet(), {
        CapabilityType.sensor,
      }, reason: m.id);
      expect(m.statePoll, isNotNull);
    }
  });

  test('Kodi has the remote keys, play and pause, stop, volume, mute and '
      'typed text', () {
    expect(kodi.capabilities.map((c) => c.id), [
      'remote',
      'press_key',
      'home',
      'back',
      'play_pause',
      'stop',
      'volume',
      'volume_up',
      'volume_down',
      'mute',
      'type_text',
    ]);
    expect(kodi.capability('remote')!.type, CapabilityType.dpadRemote);
    expect(kodi.capability('remote')!.params['value']!.values, [
      'Up',
      'Down',
      'Left',
      'Right',
      'Select',
      'Back',
      'Home',
    ]);
    expect(kodi.capability('volume')!.params['value']!.max, 100);
  });

  test('discovery: Plex and Kodi by mDNS, Jellyfin by its UDP probe', () {
    expect(plex.discovery.single.method, 'mdns');
    expect(plex.discovery.single.config['service'], '_plexmediasvr._tcp');
    expect(kodi.discovery.single.config['service'], '_xbmc-jsonrpc-h._tcp');
    expect(kodi.discovery.single.config['idTxt'], 'uuid');
    final jf = jellyfin.discovery.single;
    expect(jf.method, 'udp_broadcast');
    expect(jf.config['port'], 7359);
  });

  test('a Jellyfin server answers the discovery probe and is found with its '
      'id', () async {
    // Jellyfin's UDP server (Emby.Server.Implementations/Udp/UdpServer.cs)
    // answers any datagram containing "who is JellyfinServer?" with its
    // address, id and name as JSON.
    final server = await RawDatagramSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    final heard = <String>[];
    server.listen((event) {
      if (event != RawSocketEvent.read) return;
      final d = server.receive();
      if (d == null) return;
      final text = utf8.decode(d.data);
      heard.add(text);
      if (!text.toLowerCase().contains('who is jellyfinserver?')) return;
      server.send(
        utf8.encode(
          jsonEncode({
            'Address': 'http://127.0.0.1:8096',
            'Id': 'f00dfeedcafe',
            'Name': 'Home Jellyfin',
            'EndpointAddress': null,
          }),
        ),
        d.address,
        d.port,
      );
    });
    final udp = await UdpTransport.bind();
    addTearDown(() {
      udp.close();
      server.close();
    });
    final found =
        await UdpDiscovery(
          udp,
          targets: () async => [InternetAddress.loopbackIPv4],
        ).discover(
          jellyfin,
          window: const Duration(milliseconds: 300),
          portOverride: server.port,
        );
    expect(heard, isNotEmpty);
    expect(found.single.host, '127.0.0.1');
    expect(found.single.stableId, 'f00dfeedcafe');
  });
}
