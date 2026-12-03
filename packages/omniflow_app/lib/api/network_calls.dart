import 'engine_calls.dart' show Json;

/// Every call the network tools make, with the fields read back from each
/// result. Each follows the engine's handler of the same name in
/// `lib/src/net/net_commands.dart`.
abstract final class NetworkCalls {
  static const networks = 'net.networks';
  static const scan = 'net.scan';
  static const devices = 'net.devices';
  static const forget = 'net.forget';
  static const ping = 'net.ping';
  static const ports = 'net.ports';
  static const wake = 'net.wake';
  static const setMac = 'net.mac.set';
  static const watch = 'net.watch';
  static const settings = 'net.settings';
  static const setAlerts = 'net.alerts.set';
  static const speed = 'net.speed';
  static const speedHistory = 'net.speed.history';
  static const setSchedule = 'net.speed.schedule.set';
  static const wifi = 'net.wifi';

  /// Events: a scan's progress `{done, total}`, a device that joined
  /// `{device}`, and a speed test's stage `{stage}`.
  static const scanProgress = 'net.scanProgress';
  static const deviceJoined = 'net.deviceJoined';
  static const speedStage = 'net.speedStage';
}

/// One device the scanner found or remembers.
class NetDevice {
  NetDevice(this.json);

  final Json json;

  String get key => '${json['key']}';
  String get address => '${json['address']}';
  String? get mac => json['mac'] as String?;
  String? get maker => json['maker'] as String?;
  String? get name => json['name'] as String?;
  bool get privateMac => json['privateMac'] == true;
  bool get isSelf => json['self'] == true;
  bool get isNew => json['new'] == true;

  /// The saved thing at this address, when there is one.
  ({String id, String name})? get thing {
    final t = json['thing'];
    return t is Map ? (id: '${t['id']}', name: '${t['name']}') : null;
  }

  List<({int port, String? service})> get ports => [
    for (final p in (json['ports'] as List?) ?? const [])
      if (p is Map) (port: p['port'] as int, service: p['service'] as String?),
  ];

  Map<String, String> get names => {
    for (final e in ((json['names'] as Map?) ?? const {}).entries)
      '${e.key}': '${e.value}',
  };

  DateTime? get firstSeen => DateTime.tryParse('${json['firstSeen']}');
  DateTime? get lastSeen => DateTime.tryParse('${json['lastSeen']}');

  /// The name to show: its own, the thing's, its maker, or "A device".
  String get title => isSelf
      ? 'This phone or computer'
      : name ?? thing?.name ?? maker ?? 'A device';
}

/// One finished speed test.
class SpeedRun {
  SpeedRun(Json j)
    : at = DateTime.tryParse('${j['at']}')?.toLocal(),
      latencyMs = (j['latencyMs'] as num?)?.toDouble() ?? 0,
      jitterMs = (j['jitterMs'] as num?)?.toDouble() ?? 0,
      downloadMbps = (j['downloadMbps'] as num?)?.toDouble() ?? 0,
      uploadMbps = (j['uploadMbps'] as num?)?.toDouble() ?? 0,
      bytesDown = (j['bytesDown'] as num?)?.toInt() ?? 0,
      bytesUp = (j['bytesUp'] as num?)?.toInt() ?? 0;

  final DateTime? at;
  final double latencyMs;
  final double jitterMs;
  final double downloadMbps;
  final double uploadMbps;
  final int bytesDown;
  final int bytesUp;
}

/// A speed as a person reads it: "94 Mbps", "1.2 Gbps".
String speedWords(double mbps) {
  if (mbps >= 1000) return '${(mbps / 1000).toStringAsFixed(1)} Gbps';
  if (mbps >= 100) return '${mbps.round()} Mbps';
  return '${mbps.toStringAsFixed(1)} Mbps';
}

/// One saved thing the network tools can wake or watch.
class NetThing {
  NetThing(Json j)
    : id = '${j['id']}',
      name = '${j['name']}',
      host = '${j['host']}',
      mac = j['mac'] as String?,
      watched = j['watched'] == true,
      reachable = j['reachable'] as bool?;

  final String id;
  final String name;
  final String host;
  final String? mac;
  final bool watched;
  final bool? reachable;
}
