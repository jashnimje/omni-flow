import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../devices/adb/wake_on_lan.dart';
import '../transports/udp_transport.dart'
    show directedBroadcast, isLocalNetworkAddress;
import 'net_protocols.dart';
import 'wifi_channels.dart';

/// One network this computer or phone is on.
class LocalNet {
  const LocalNet(this.interface, this.address, this.prefix);

  final String interface;
  final InternetAddress address;

  /// The subnet's prefix length, as the system reports it on a computer.
  /// Android does not let the engine read it, so a /24 is assumed there,
  /// which nearly every home network is.
  final int prefix;

  Map<String, Object?> toJson() => {
    'interface': interface,
    'address': address.address,
    'prefix': prefix,
  };
}

/// What a TCP connection to a port found.
enum PortState {
  /// It took the connection.
  open,

  /// The device answered that nothing listens there, which still proves
  /// the device is there.
  refused,

  /// No answer in time: nothing there, or a firewall dropping it.
  silent,
}

/// A ping's answer: its round trip, or null when none came.
typedef PingReply = ({bool answered, double? ms});

/// Everything the network tools reach the network through. The engine
/// uses [SystemNetPlatform]. Tests pass a fake with made-up hosts.
///
/// Every method only sends: a question to one address and its reply. None
/// opens a port for others to reach.
abstract interface class NetPlatform {
  /// The private IPv4 networks this computer or phone is on.
  Future<List<LocalNet>> networks();

  /// Whether this platform can send an ICMP echo (a ping). iOS cannot.
  Future<bool> canPing();

  /// One ICMP echo to [address].
  Future<PingReply> ping(InternetAddress address, Duration timeout);

  /// A TCP connection to [port], closed as soon as it opens.
  Future<PortState> connect(
    InternetAddress address,
    int port,
    Duration timeout,
  );

  /// Each address's MAC from the ARP table, or null with [arpBlocked]
  /// saying why when this platform does not let apps read it.
  Future<Map<String, String>?> arpTable();

  /// Why [arpTable] is null here, in words, or null when it can be read.
  String? get arpBlocked;

  /// The name the network's DNS server has for [address].
  Future<String?> reverseDns(InternetAddress address, Duration timeout);

  /// The name [address] gives itself over multicast DNS.
  Future<String?> mdnsName(InternetAddress address, Duration timeout);

  /// The NetBIOS name of a Windows computer, NAS or printer at [address].
  Future<String?> netbiosName(InternetAddress address, Duration timeout);

  /// Sends a Wake-on-LAN [packet] to the whole network, and to
  /// [directed] (a subnet's broadcast address) when given.
  Future<void> wake(Uint8List packet, {InternetAddress? directed});

  /// The Wi-Fi networks in reach, as this computer's own tools list them.
  Future<WifiScanResult> wifiScan();
}

/// The real network.
class SystemNetPlatform implements NetPlatform {
  SystemNetPlatform({this.wakeSender = broadcastWakeOnLan});

  /// The engine's Wake-on-LAN broadcast, which the adb TVs use too.
  final WakeOnLanSender wakeSender;

  bool? _canPing;

  @override
  Future<List<LocalNet>> networks() async {
    final out = <LocalNet>[];
    final prefixes = await _prefixes();
    for (final i in await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    )) {
      for (final a in i.addresses) {
        if (a.isLoopback || a.isLinkLocal || !isLocalNetworkAddress(a)) {
          continue;
        }
        out.add(LocalNet(i.name, a, scanPrefixOf(prefixes[a.address])));
      }
    }
    // Wi-Fi and Ethernet first, VPN and virtual adapters last.
    int rank(LocalNet n) {
      final name = n.interface.toLowerCase();
      if (name.startsWith('wlan') || name.startsWith('en')) return 0;
      if (name.startsWith('eth') || name.startsWith('wi')) return 0;
      return 1;
    }

    out.sort((a, b) => rank(a).compareTo(rank(b)));
    return out;
  }

  /// Each address's prefix length, from the system's own tools where
  /// they can be run. Dart does not report the mask.
  static Future<Map<String, int>> _prefixes() async {
    try {
      if (Platform.isMacOS) {
        final r = await Process.run('ifconfig', const []);
        return parseIfconfigPrefixes('${r.stdout}');
      }
      if (Platform.isLinux) {
        final r = await Process.run('ip', const ['-o', '-4', 'addr', 'show']);
        return parseIpAddrPrefixes('${r.stdout}');
      }
    } on ProcessException {
      // No tool: a /24 is assumed.
    }
    return const {};
  }

  @override
  Future<bool> canPing() async {
    if (_canPing case final known?) return known;
    if (Platform.isIOS) return _canPing = false;
    try {
      // Pinging this machine itself proves the command runs here.
      final r = await Process.run('ping', _pingArgs('127.0.0.1', 1));
      return _canPing = r.exitCode == 0;
    } on ProcessException {
      return _canPing = false;
    }
  }

  /// One echo, waiting [seconds]. The address was parsed as an IPv4
  /// address, so nothing else reaches the command line.
  static List<String> _pingArgs(String address, int seconds) {
    if (Platform.isWindows) {
      return ['-n', '1', '-w', '${seconds * 1000}', address];
    }
    if (Platform.isMacOS) return ['-c', '1', '-t', '$seconds', address];
    return ['-c', '1', '-W', '$seconds', address];
  }

  @override
  Future<PingReply> ping(InternetAddress address, Duration timeout) async {
    final seconds = (timeout.inMilliseconds / 1000).ceil().clamp(1, 10);
    try {
      final r = await Process.run(
        'ping',
        _pingArgs(InternetAddress(address.address).address, seconds),
      ).timeout(timeout + const Duration(seconds: 2));
      final out = '${r.stdout}';
      // Windows says 0 for "Destination host unreachable" from the router.
      final answered =
          r.exitCode == 0 && (!Platform.isWindows || out.contains('TTL='));
      return (answered: answered, ms: answered ? parsePingMs(out) : null);
    } on ProcessException {
      return (answered: false, ms: null);
    } on TimeoutException {
      return (answered: false, ms: null);
    }
  }

  @override
  Future<PortState> connect(
    InternetAddress address,
    int port,
    Duration timeout,
  ) async {
    try {
      final s = await Socket.connect(address, port, timeout: timeout);
      s.destroy();
      return PortState.open;
    } on SocketException catch (e) {
      final code = e.osError?.errorCode;
      // ECONNREFUSED: 111 Linux and Android, 61 macOS, 10061 Windows.
      return code == 111 || code == 61 || code == 10061
          ? PortState.refused
          : PortState.silent;
    } on TimeoutException {
      return PortState.silent;
    }
  }

  @override
  String? get arpBlocked => Platform.isIOS
      ? 'iOS does not let apps read the MAC addresses of other devices'
      : Platform.isAndroid
      ? 'Android 10 and later do not let apps read the MAC addresses of '
            'other devices. Scan from the hub to see them'
      : null;

  @override
  Future<Map<String, String>?> arpTable() async {
    try {
      if (Platform.isLinux || Platform.isAndroid) {
        final f = File('/proc/net/arp');
        return parseProcArp(await f.readAsString());
      }
      if (Platform.isMacOS) {
        final r = await Process.run('arp', ['-an']);
        return r.exitCode == 0 ? parseBsdArp('${r.stdout}') : null;
      }
      if (Platform.isWindows) {
        final r = await Process.run('arp', ['-a']);
        return r.exitCode == 0 ? parseWindowsArp('${r.stdout}') : null;
      }
    } on FileSystemException {
      return null;
    } on ProcessException {
      return null;
    }
    return null;
  }

  @override
  Future<String?> reverseDns(InternetAddress address, Duration timeout) async {
    try {
      final r = await InternetAddress(address.address)
          .reverse()
          .timeout(timeout);
      final host = r.host;
      if (host.isEmpty || host == address.address) return null;
      return host;
    } on Object {
      return null;
    }
  }

  @override
  Future<String?> mdnsName(InternetAddress address, Duration timeout) async {
    final reply = await _ask(address, 5353, mdnsReverseQuery(address), timeout);
    return reply == null ? null : parseMdnsReverseReply(reply);
  }

  @override
  Future<String?> netbiosName(InternetAddress address, Duration timeout) async {
    final reply = await _ask(address, 137, netbiosStatusQuery(), timeout);
    return reply == null ? null : parseNetbiosStatusReply(reply);
  }

  /// Sends [query] to [address]:[port] from a fresh ephemeral port and
  /// reads the one reply that comes back from that address, then closes.
  static Future<Uint8List?> _ask(
    InternetAddress address,
    int port,
    Uint8List query,
    Duration timeout,
  ) async {
    RawDatagramSocket? socket;
    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      final reply = Completer<Uint8List?>();
      socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        final d = socket?.receive();
        if (d == null || d.address != address || reply.isCompleted) return;
        reply.complete(d.data);
      }, onError: (Object _) {});
      socket.send(query, address, port);
      return await reply.future.timeout(timeout, onTimeout: () => null);
    } on SocketException {
      return null;
    } finally {
      socket?.close();
    }
  }

  @override
  Future<void> wake(Uint8List packet, {InternetAddress? directed}) async {
    await wakeSender(packet);
    if (directed == null) return;
    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    try {
      socket.broadcastEnabled = true;
      socket.send(packet, directed, 9);
    } finally {
      socket.close();
    }
  }

  @override
  Future<WifiScanResult> wifiScan() async {
    if (Platform.isIOS) {
      return const WifiScanResult.unsupported(
        'iOS does not let apps list the Wi-Fi networks around it',
      );
    }
    if (Platform.isAndroid) {
      return const WifiScanResult.unsupported(
        'On Android the app lists the networks and passes them in',
      );
    }
    try {
      if (Platform.isMacOS) {
        final r = await Process.run('system_profiler', [
          '-json',
          'SPAirPortDataType',
        ]);
        return WifiScanResult(parseMacWifi('${r.stdout}'));
      }
      if (Platform.isLinux) {
        final r = await Process.run('nmcli', [
          '-t',
          '-f',
          'SSID,BSSID,CHAN,FREQ,SIGNAL,IN-USE',
          'dev',
          'wifi',
          'list',
        ]);
        if (r.exitCode != 0) {
          return const WifiScanResult.unsupported(
            'nmcli did not list the Wi-Fi networks. Is NetworkManager '
            'running?',
          );
        }
        return WifiScanResult(parseNmcliWifi('${r.stdout}'));
      }
      if (Platform.isWindows) {
        final r = await Process.run('netsh', [
          'wlan',
          'show',
          'networks',
          'mode=bssid',
        ]);
        return WifiScanResult(parseNetshWifi('${r.stdout}'));
      }
    } on ProcessException {
      return const WifiScanResult.unsupported(
        'This computer has no Wi-Fi tool OmniFlow can read',
      );
    }
    return const WifiScanResult.unsupported(
      'This system has no Wi-Fi scan OmniFlow can read',
    );
  }
}

/// The broadcast address of [net], where a wake packet for a computer on
/// it goes.
InternetAddress broadcastOf(LocalNet net) =>
    directedBroadcast(net.address, net.prefix);
