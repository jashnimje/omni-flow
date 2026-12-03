import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:omniflow_engine/src/net/net_platform.dart';
import 'package:omniflow_engine/src/net/speed_test.dart';
import 'package:omniflow_engine/src/net/wifi_channels.dart';

/// One made-up device on [FakeNet].
class FakeHost {
  FakeHost({
    this.mac,
    this.pings = true,
    this.open = const {},
    this.refuses = true,
    this.mdns,
    this.netbios,
    this.dns,
    this.pingMs = 3,
  });

  String? mac;

  /// Whether it answers a ping.
  bool pings;

  /// The ports that take a connection.
  Set<int> open;

  /// Whether closed ports answer with a refusal (a firewall stays silent).
  bool refuses;
  String? mdns;
  String? netbios;
  String? dns;
  double pingMs;
}

/// A home network of made-up hosts: no packet leaves the test.
class FakeNet implements NetPlatform {
  FakeNet({
    Map<String, FakeHost>? hosts,
    this.icmp = true,
    this.arp = true,
    this.self = '192.168.1.20',
    this.prefix = 24,
    this.wifi = const WifiScanResult([]),
  }) : hosts = hosts ?? {};

  final Map<String, FakeHost> hosts;
  bool icmp;
  bool arp;
  String self;
  int prefix;
  WifiScanResult wifi;

  final pinged = <String>[];
  final connects = <(String, int)>[];
  final wakes = <(Uint8List, InternetAddress?)>[];

  /// Ports that hang until the timeout, to test it.
  final hang = <int>{};

  @override
  Future<List<LocalNet>> networks() async => [
    LocalNet('wlan0', InternetAddress(self), prefix),
  ];

  @override
  Future<bool> canPing() async => icmp;

  @override
  Future<PingReply> ping(InternetAddress address, Duration timeout) async {
    pinged.add(address.address);
    final h = hosts[address.address];
    if (h == null || !h.pings) return (answered: false, ms: null);
    return (answered: true, ms: h.pingMs);
  }

  @override
  Future<PortState> connect(
    InternetAddress address,
    int port,
    Duration timeout,
  ) async {
    connects.add((address.address, port));
    if (hang.contains(port)) {
      await Future<void>.delayed(timeout);
      return PortState.silent;
    }
    final h = hosts[address.address];
    if (h == null) return PortState.silent;
    if (h.open.contains(port)) return PortState.open;
    return h.refuses ? PortState.refused : PortState.silent;
  }

  @override
  Future<Map<String, String>?> arpTable() async => arp
      ? {
          for (final e in hosts.entries)
            if (e.value.mac != null) e.key: e.value.mac!,
        }
      : null;

  @override
  String? get arpBlocked => arp ? null : 'Android does not let apps read it';

  @override
  Future<String?> reverseDns(InternetAddress a, Duration timeout) async =>
      hosts[a.address]?.dns;

  @override
  Future<String?> mdnsName(InternetAddress a, Duration timeout) async =>
      hosts[a.address]?.mdns;

  @override
  Future<String?> netbiosName(InternetAddress a, Duration timeout) async =>
      hosts[a.address]?.netbios;

  @override
  Future<void> wake(Uint8List packet, {InternetAddress? directed}) async =>
      wakes.add((packet, directed));

  @override
  Future<WifiScanResult> wifiScan() async => wifi;
}

/// A speed test server whose link runs at [downMbps] and [upMbps] with
/// [latency] each way, without a socket.
class FakeSpeedServer implements SpeedServer {
  FakeSpeedServer({
    this.downMbps = 100,
    this.upMbps = 20,
    this.latencies = const [20, 22, 20, 24, 20, 20, 22, 20, 20, 22],
    this.fail = false,
  });

  final double downMbps;
  final double upMbps;
  final List<double> latencies;
  final bool fail;
  var _ping = 0;
  final downloads = <int>[];
  final uploads = <int>[];
  var closed = false;

  Duration _at(int bytes, double mbps) =>
      Duration(microseconds: (bytes * 8 / (mbps * 1e6) * 1e6).round());

  @override
  Future<Duration> ping() async {
    if (fail) throw const SocketException('no route');
    final ms = latencies[_ping++ % latencies.length];
    return Duration(microseconds: (ms * 1000).round());
  }

  @override
  Future<SpeedSample> download(int bytes) async {
    downloads.add(bytes);
    return (bytes: bytes, took: _at(bytes, downMbps));
  }

  @override
  Future<SpeedSample> upload(int bytes) async {
    uploads.add(bytes);
    return (bytes: bytes, took: _at(bytes, upMbps));
  }

  @override
  Future<void> close() async => closed = true;
}
