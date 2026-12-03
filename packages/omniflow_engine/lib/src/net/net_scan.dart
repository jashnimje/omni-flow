import 'dart:async';
import 'dart:io';

import 'net_platform.dart';
import 'net_protocols.dart';
import 'oui.dart';

/// A device the scan found this time.
class FoundHost {
  FoundHost(
    this.address, {
    this.mac,
    this.via = 'tcp',
    this.ms,
    Set<int>? ports,
    Map<String, String>? names,
    this.self = false,
  }) : ports = ports ?? {},
       names = names ?? {};

  final String address;
  String? mac;

  /// How it was seen: `icmp`, `tcp` or `arp`.
  String via;
  double? ms;
  final Set<int> ports;

  /// Its names by where they came from: `mdns`, `netbios`, `dns`.
  final Map<String, String> names;

  /// This computer or phone itself.
  final bool self;

  /// The name to show: the one it gives itself first, then the router's.
  String? get name => names['mdns'] ?? names['netbios'] ?? names['dns'];
}

/// A device the scanner remembers from any scan.
class SeenDevice {
  SeenDevice({
    required this.address,
    required this.firstSeen,
    required this.lastSeen,
    this.mac,
    this.name,
    this.names = const {},
    this.ports = const [],
    this.via,
  });

  static SeenDevice? fromJson(Object? j) {
    if (j is! Map) return null;
    final first = DateTime.tryParse('${j['firstSeen']}');
    final last = DateTime.tryParse('${j['lastSeen']}');
    final address = j['address'];
    if (first == null || last == null || address is! String) return null;
    return SeenDevice(
      address: address,
      mac: normalizeMac(j['mac'] as String?),
      name: j['name'] as String?,
      names: {
        for (final e in ((j['names'] as Map?) ?? const {}).entries)
          '${e.key}': '${e.value}',
      },
      ports: [
        for (final p in (j['ports'] as List?) ?? const [])
          if (p is int) p,
      ],
      firstSeen: first,
      lastSeen: last,
    );
  }

  String address;
  String? mac;
  String? name;
  Map<String, String> names;
  List<int> ports;
  final DateTime firstSeen;
  DateTime lastSeen;

  /// How the last scan saw it, not kept.
  String? via;

  /// What it is known by: its MAC, or its address when the MAC cannot be
  /// read here (a phone).
  String get key => mac ?? 'ip:$address';

  Map<String, Object?> toJson() => {
    'key': key,
    'address': address,
    'mac': ?mac,
    'name': ?name,
    if (names.isNotEmpty) 'names': names,
    if (ports.isNotEmpty) 'ports': ports,
    'firstSeen': firstSeen.toUtc().toIso8601String(),
    'lastSeen': lastSeen.toUtc().toIso8601String(),
  };
}

/// [remembered] with [found] merged in at [now], and the devices seen for
/// the first time.
///
/// A device is the same one when its MAC matches, or, where the MAC cannot
/// be read, when its address does. A device first remembered by address
/// whose MAC is now known is the same device, not a new one. Two answers
/// with one MAC (a computer on Wi-Fi and Ethernet) are one device at the
/// address seen last. Nothing is new on the very first scan ([baseline]),
/// which only learns what is already there.
({List<SeenDevice> all, List<SeenDevice> joined}) mergeScan(
  List<SeenDevice> remembered,
  List<FoundHost> found,
  DateTime now, {
  bool baseline = false,
}) {
  final all = [...remembered];
  final joined = <SeenDevice>[];
  final byMac = {
    for (final d in all)
      if (d.mac != null) d.mac!: d,
  };
  final byAddress = {
    for (final d in all)
      if (d.mac == null) d.address: d,
  };
  // One answer per MAC, then per address without one.
  final hosts = <String, FoundHost>{};
  for (final h in found) {
    final k = h.mac ?? 'ip:${h.address}';
    final had = hosts[k];
    if (had == null) {
      hosts[k] = h;
    } else {
      had.ports.addAll(h.ports);
      had.names.addAll(h.names);
    }
  }
  for (final h in hosts.values) {
    final mac = h.mac;
    var d = mac == null ? null : byMac[mac];
    if (d == null) {
      final byIp = byAddress[h.address];
      // Known by address only: the same device once its MAC is known, as
      // long as nothing remembered had another MAC there.
      if (byIp != null) {
        d = byIp;
        if (mac != null) {
          byAddress.remove(h.address);
          d.mac = mac;
          byMac[mac] = d;
        }
      } else if (mac == null) {
        // No MAC here, but a device remembered with one sat at this
        // address last time: take it as the same.
        d = all
            .where((r) => r.mac != null && r.address == h.address)
            .fold<SeenDevice?>(
              null,
              (best, r) =>
                  best == null || r.lastSeen.isAfter(best.lastSeen) ? r : best,
            );
      }
    }
    if (d == null) {
      d = SeenDevice(
        address: h.address,
        mac: mac,
        firstSeen: now,
        lastSeen: now,
      );
      all.add(d);
      if (mac != null) {
        byMac[mac] = d;
      } else {
        byAddress[h.address] = d;
      }
      if (!baseline && !h.self) joined.add(d);
    }
    d
      ..address = h.address
      ..lastSeen = now
      ..via = h.via;
    if (h.name != null) d.name = h.name;
    if (h.names.isNotEmpty) d.names = {...d.names, ...h.names};
    if (h.ports.isNotEmpty || h.via != 'arp') {
      d.ports = h.ports.toList()..sort();
    }
  }
  return (all: all, joined: joined);
}

/// Runs [work] over [items] with at most [width] at a time, each started a
/// little after the last, so a scan never floods the network.
Future<void> pooled<T>(
  Iterable<T> items,
  int width,
  Future<void> Function(T item) work, {
  Duration gap = const Duration(milliseconds: 4),
}) async {
  final queue = items.toList();
  var next = 0;
  Future<void> worker() async {
    while (next < queue.length) {
      final item = queue[next++];
      await work(item);
      if (gap > Duration.zero) await Future<void>.delayed(gap);
    }
  }

  await Future.wait([
    for (var i = 0; i < width && i < queue.length; i++) worker(),
  ]);
}

/// How a scan went about it, for the page to say.
class ScanReport {
  ScanReport({
    required this.network,
    required this.hosts,
    required this.icmp,
    required this.arp,
    this.arpBlocked,
    required this.took,
  });

  final LocalNet network;
  final List<FoundHost> hosts;
  final bool icmp;
  final bool arp;
  final String? arpBlocked;
  final Duration took;
}

/// Finds what is on one network: a ping to each address where this
/// platform can send one, a TCP knock on a few ports for those that do not
/// answer pings, the ARP table where it can be read, then the names and
/// the common open ports of each device found.
class NetScanner {
  NetScanner(this.platform);

  final NetPlatform platform;

  /// How many addresses are asked at once.
  static const width = 24;
  static const pingTimeout = Duration(milliseconds: 900);
  static const knockTimeout = Duration(milliseconds: 300);
  static const nameTimeout = Duration(milliseconds: 1200);
  static const portTimeout = Duration(milliseconds: 500);

  Future<ScanReport> scan(
    LocalNet net, {
    bool ports = true,
    void Function(int done, int total)? onProgress,
  }) async {
    final watch = Stopwatch()..start();
    final hosts = subnetHosts(net.address, net.prefix);
    final icmp = await platform.canPing();
    final found = <String, FoundHost>{};
    var done = 0;
    onProgress?.call(0, hosts.length);
    await pooled(hosts, width, (a) async {
      final ip = a.address;
      if (ip == net.address.address) {
        found[ip] = FoundHost(ip, via: 'self', self: true);
      } else {
        if (icmp) {
          final r = await platform.ping(a, pingTimeout);
          if (r.answered) found[ip] = FoundHost(ip, via: 'icmp', ms: r.ms);
        }
        if (!found.containsKey(ip)) {
          for (final port in icmp ? quickLivenessPorts : livenessPorts) {
            final s = await platform.connect(a, port, knockTimeout);
            if (s == PortState.silent) continue;
            found[ip] = FoundHost(
              ip,
              via: 'tcp',
              ports: {if (s == PortState.open) port},
            );
            break;
          }
        }
      }
      done++;
      if (done % 8 == 0 || done == hosts.length) {
        onProgress?.call(done, hosts.length);
      }
    });
    // Asking every address fills the ARP table, so it is read after: a
    // device that answered nothing still answered ARP.
    final arp = await platform.arpTable();
    final first = ipv4Value(hosts.first);
    final last = ipv4Value(hosts.last);
    for (final e in (arp ?? const <String, String>{}).entries) {
      final a = InternetAddress.tryParse(e.key);
      if (a == null || a.type != InternetAddressType.IPv4) continue;
      final v = ipv4Value(a);
      if (v < first || v > last) continue;
      (found[e.key] ??= FoundHost(e.key, via: 'arp')).mac = e.value;
    }
    final list = found.values.toList()
      ..sort((a, b) => compareIpv4(a.address, b.address));
    await pooled(list, 16, (h) => _name(h));
    if (ports) {
      final pairs = [
        for (final h in list)
          if (!h.self)
            for (final p in commonPorts.keys)
              if (!h.ports.contains(p)) (h, p),
      ];
      await pooled(pairs, width, (pair) async {
        final (h, port) = pair;
        final s = await platform.connect(
          InternetAddress(h.address),
          port,
          portTimeout,
        );
        if (s == PortState.open) h.ports.add(port);
      });
    }
    return ScanReport(
      network: net,
      hosts: list,
      icmp: icmp,
      arp: arp != null,
      arpBlocked: arp == null ? platform.arpBlocked : null,
      took: watch.elapsed,
    );
  }

  Future<void> _name(FoundHost h) async {
    final a = InternetAddress(h.address);
    final results = await Future.wait([
      platform.mdnsName(a, nameTimeout),
      platform.netbiosName(a, nameTimeout),
      platform.reverseDns(a, nameTimeout),
    ]);
    for (final (i, source) in ['mdns', 'netbios', 'dns'].indexed) {
      final n = results[i]?.trim();
      if (n != null && n.isNotEmpty) h.names[source] = n;
    }
  }
}
