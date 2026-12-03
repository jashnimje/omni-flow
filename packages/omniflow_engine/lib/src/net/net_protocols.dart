import 'dart:io';
import 'dart:typed_data';

import 'oui.dart';

/// The ports a scan checks on each device it finds, with what usually
/// answers there. Short on purpose: a scan asks each device a handful of
/// questions, not every port it has.
const commonPorts = <int, String>{
  21: 'File transfer (FTP)',
  22: 'Remote login (SSH)',
  23: 'Telnet',
  53: 'Name server (DNS)',
  80: 'Web page',
  139: 'Windows sharing (NetBIOS)',
  443: 'Secure web page',
  445: 'File sharing (SMB)',
  554: 'Camera stream (RTSP)',
  631: 'Printer (IPP)',
  1883: 'MQTT broker',
  3389: 'Remote desktop',
  5000: 'Web app or NAS',
  5555: 'Android debugging (ADB)',
  8008: 'Cast device',
  8009: 'Cast device',
  8080: 'Web page (other port)',
  8123: 'Home automation server',
  9100: 'Printer (raw)',
  62078: 'iPhone or iPad',
};

/// What a port is usually for, or null when it is not a common one.
String? serviceOfPort(int port) => commonPorts[port];

/// The ports tried to tell whether a host is there at all when it does not
/// answer a ping: a refused connection proves it as well as an open one.
const livenessPorts = [80, 443, 22, 445, 62078, 8008];

/// The knock where pings work too: only for a device that drops pings, which
/// is mostly a computer with a firewall or an iPhone.
const quickLivenessPorts = [80, 445, 62078];

/// An IPv4 address as a 32-bit number.
int ipv4Value(InternetAddress a) {
  final b = a.rawAddress;
  return (b[0] << 24) | (b[1] << 16) | (b[2] << 8) | b[3];
}

InternetAddress ipv4Of(int value) => InternetAddress.fromRawAddress(
  Uint8List.fromList([
    (value >> 24) & 0xFF,
    (value >> 16) & 0xFF,
    (value >> 8) & 0xFF,
    value & 0xFF,
  ]),
);

/// The most hosts one scan visits: a /22.
const scanHostLimit = 1022;

/// The host addresses of [address]/[prefix], without the network and
/// broadcast addresses. Throws when there are more than [scanHostLimit].
List<InternetAddress> subnetHosts(InternetAddress address, int prefix) {
  if (address.type != InternetAddressType.IPv4) {
    throw ArgumentError.value(address, 'address', 'must be IPv4');
  }
  if (prefix < 22 || prefix > 30) {
    throw RangeError.range(prefix, 22, 30, 'prefix');
  }
  final mask = (0xFFFFFFFF << (32 - prefix)) & 0xFFFFFFFF;
  final network = ipv4Value(address) & mask;
  final size = 1 << (32 - prefix);
  return [for (var i = 1; i < size - 1; i++) ipv4Of(network + i)];
}

/// `192.168.1.0/24` read as an address and a prefix, or null.
({InternetAddress address, int prefix})? parseSubnet(String text) {
  final m = RegExp(r'^(\d{1,3}(?:\.\d{1,3}){3})/(\d{1,2})$').firstMatch(text);
  if (m == null) return null;
  final address = InternetAddress.tryParse(m[1]!);
  final prefix = int.parse(m[2]!);
  if (address == null || address.type != InternetAddressType.IPv4) {
    return null;
  }
  return (address: address, prefix: prefix);
}

/// Sorts addresses as numbers, so .9 comes before .10.
int compareIpv4(String a, String b) {
  final x = InternetAddress.tryParse(a);
  final y = InternetAddress.tryParse(b);
  if (x == null || y == null || x.type != y.type) return a.compareTo(b);
  if (x.type != InternetAddressType.IPv4) return a.compareTo(b);
  return ipv4Value(x).compareTo(ipv4Value(y));
}

/// The prefix length of each IPv4 address in `ifconfig` output (macOS):
/// `inet 192.168.1.20 netmask 0xffffff00`.
Map<String, int> parseIfconfigPrefixes(String text) {
  final out = <String, int>{};
  final row = RegExp(
    r'inet (\d{1,3}(?:\.\d{1,3}){3}) netmask 0x([0-9a-fA-F]{8})',
  );
  for (final m in row.allMatches(text)) {
    final mask = int.parse(m[2]!, radix: 16);
    out[m[1]!] = mask.toRadixString(2).replaceAll('0', '').length;
  }
  return out;
}

/// The prefix length of each IPv4 address in `ip -o -4 addr show` output
/// (Linux): `2: wlan0    inet 192.168.1.20/24 brd ...`.
Map<String, int> parseIpAddrPrefixes(String text) {
  final out = <String, int>{};
  final row = RegExp(r'inet (\d{1,3}(?:\.\d{1,3}){3})/(\d{1,2})');
  for (final m in row.allMatches(text)) {
    out[m[1]!] = int.parse(m[2]!);
  }
  return out;
}

/// The prefix a scan of a network with [prefix] uses: its own, kept to
/// what [subnetHosts] visits. A larger network (an office /16) is scanned
/// as the /24 around this address.
int scanPrefixOf(int? prefix) {
  if (prefix == null || prefix > 30) return 24;
  if (prefix < 22) return 24;
  return prefix;
}

// The ARP table: which MAC answers for each address the computer has
// spoken to lately.

/// `/proc/net/arp` on Linux: complete entries only (flags 0x2).
Map<String, String> parseProcArp(String text) {
  final out = <String, String>{};
  for (final line in text.split('\n').skip(1)) {
    final f = line.trim().split(RegExp(r'\s+'));
    if (f.length < 4) continue;
    final flags = int.tryParse(f[2].replaceFirst('0x', ''), radix: 16) ?? 0;
    final mac = normalizeMac(f[3]);
    if (flags & 0x2 == 0 || mac == null || isMulticastMac(mac)) continue;
    if (InternetAddress.tryParse(f[0]) == null) continue;
    out[f[0]] = mac;
  }
  return out;
}

/// `arp -an` on macOS and the BSDs: `? (192.168.1.1) at a0:b1:c2:d3:e4:f5
/// on en0 ifscope [ethernet]`.
Map<String, String> parseBsdArp(String text) {
  final out = <String, String>{};
  final row = RegExp(r'\((\d{1,3}(?:\.\d{1,3}){3})\) at ([0-9a-fA-F:]+)');
  for (final m in row.allMatches(text)) {
    final mac = normalizeMac(m[2]);
    if (mac == null || isMulticastMac(mac)) continue;
    out[m[1]!] = mac;
  }
  return out;
}

/// `arp -a` on Windows: `  192.168.1.1     a0-b1-c2-d3-e4-f5     dynamic`.
Map<String, String> parseWindowsArp(String text) {
  final out = <String, String>{};
  final row = RegExp(
    r'^\s*(\d{1,3}(?:\.\d{1,3}){3})\s+([0-9a-fA-F]{2}(?:-[0-9a-fA-F]{2}){5})',
    multiLine: true,
  );
  for (final m in row.allMatches(text)) {
    final mac = normalizeMac(m[2]);
    if (mac == null || isMulticastMac(mac)) continue;
    out[m[1]!] = mac;
  }
  return out;
}

/// The round trip in one `ping` reply line, in milliseconds: `time=1.23 ms`,
/// `time<1ms` (Windows) or `Zeit=4ms`. Null when the output has none.
double? parsePingMs(String output) {
  final m = RegExp(
    r'[=<]\s*([\d.]+)\s*ms',
    caseSensitive: false,
  ).firstMatch(output);
  if (m == null) return null;
  final ms = double.tryParse(m[1]!);
  if (ms == null) return null;
  return output.contains('<${m[1]}') ? ms / 2 : ms;
}

// Names. Each asks the device itself, from a socket that only sends the
// question and reads the reply to it.

/// A DNS name in the form a query carries it.
List<int> _qname(String name) => [
  for (final label in name.split('.'))
    if (label.isNotEmpty) ...[label.length, ...label.codeUnits],
  0,
];

/// The reverse name of [address]: `20.1.168.192.in-addr.arpa`.
String reverseName(InternetAddress address) =>
    '${address.address.split('.').reversed.join('.')}.in-addr.arpa';

/// A one-shot multicast DNS question asking [address] its name, sent
/// straight to it on port 5353 (a legacy unicast query, so it answers to
/// the asking socket).
Uint8List mdnsReverseQuery(InternetAddress address, {int id = 0x4f46}) {
  final b = BytesBuilder()
    ..add([id >> 8, id & 0xFF, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0])
    ..add(_qname(reverseName(address)))
    // PTR, class IN.
    ..add([0, 12, 0, 1]);
  return b.toBytes();
}

/// Reads a DNS name at [offset], following compression pointers.
/// Returns the name and the offset after it.
(String, int) _readName(Uint8List data, int offset) {
  final labels = <String>[];
  var at = offset;
  int? end;
  var jumps = 0;
  while (at < data.length) {
    final len = data[at];
    if (len == 0) {
      at++;
      break;
    }
    if (len & 0xC0 == 0xC0) {
      if (at + 1 >= data.length || ++jumps > 16) break;
      end ??= at + 2;
      at = ((len & 0x3F) << 8) | data[at + 1];
      continue;
    }
    if (at + 1 + len > data.length) break;
    labels.add(String.fromCharCodes(data.sublist(at + 1, at + 1 + len)));
    at += 1 + len;
  }
  return (labels.join('.'), end ?? at);
}

/// The host name in a reply to [mdnsReverseQuery], without `.local`, or
/// null when the reply holds no PTR answer.
String? parseMdnsReverseReply(Uint8List data) {
  if (data.length < 12) return null;
  final questions = (data[4] << 8) | data[5];
  final answers = (data[6] << 8) | data[7];
  var at = 12;
  for (var i = 0; i < questions; i++) {
    at = _readName(data, at).$2 + 4;
  }
  for (var i = 0; i < answers; i++) {
    if (at >= data.length) return null;
    at = _readName(data, at).$2;
    if (at + 10 > data.length) return null;
    final type = (data[at] << 8) | data[at + 1];
    final length = (data[at + 8] << 8) | data[at + 9];
    at += 10;
    if (type == 12) {
      final name = _readName(data, at).$1;
      final bare = name.endsWith('.local')
          ? name.substring(0, name.length - 6)
          : name;
      return bare.isEmpty ? null : bare;
    }
    at += length;
  }
  return null;
}

/// A NetBIOS node status question (UDP 137): the names a Windows computer,
/// a NAS or a printer goes by.
Uint8List netbiosStatusQuery({int id = 0x4f46}) {
  // "*" padded with NULs to 16 bytes, each byte as two letters 'A' + nibble.
  final raw = [0x2A, ...List.filled(15, 0)];
  final encoded = [
    for (final c in raw) ...[0x41 + (c >> 4), 0x41 + (c & 0x0F)],
  ];
  return Uint8List.fromList([
    id >> 8, id & 0xFF, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, //
    32, ...encoded, 0,
    // NBSTAT, class IN.
    0, 0x21, 0, 1,
  ]);
}

/// The computer's own name in a node status reply: its first unique name
/// with the workstation suffix, trimmed. Null when there is none.
String? parseNetbiosStatusReply(Uint8List data) {
  if (data.length < 12) return null;
  var at = 12;
  // The name is the question's, 34 bytes, or a pointer to it.
  at = data[at] & 0xC0 == 0xC0 ? at + 2 : _readName(data, at).$2;
  if (at + 11 > data.length) return null;
  final type = (data[at] << 8) | data[at + 1];
  if (type != 0x21) return null;
  at += 10;
  final count = data[at];
  at++;
  for (var i = 0; i < count; i++) {
    if (at + 18 > data.length) return null;
    final name = String.fromCharCodes(data.sublist(at, at + 15)).trim();
    final suffix = data[at + 15];
    final group = data[at + 16] & 0x80 != 0;
    at += 18;
    if (suffix == 0x00 && !group && name.isNotEmpty) return name;
  }
  return null;
}
