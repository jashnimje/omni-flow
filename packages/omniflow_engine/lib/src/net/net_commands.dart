import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../api/api_error.dart';
import '../api/command_args.dart';
import '../api/device_history.dart' show reachableKey;
import '../api/engine_core.dart';
import '../devices/adb/wake_on_lan.dart' show wakeOnLanPacketFor;
import '../devices/device.dart';
import '../manifest/driver_manifest.dart';
import '../storage/database.dart' show DriftDeviceStore;
import '../transports/udp_transport.dart' show isLocalNetworkAddress;
import 'net_platform.dart';
import 'net_protocols.dart';
import 'net_scan.dart';
import 'oui.dart';
import 'speed_test.dart';
import 'wifi_channels.dart';

/// The thing the network tools are to automations: `{"on":
/// "network.new_device", "event": true}` starts a rule when a device joins
/// (its payload `{address, mac, name, maker, label}`), `{"do":
/// "network.wake", "params": {"device": "study_pc"}}` wakes a saved
/// computer, and `{"do": "network.speed_test"}` runs a speed test.
const networkThing = 'network';

final networkManifest = DriverManifest.parse({
  'schemaVersion': 1,
  'id': networkThing,
  'name': 'Network',
  'category': 'home',
  'icon': 'home',
  'transport': {'type': 'virtual'},
  'capabilities': [
    {
      'id': 'wake',
      'type': 'action',
      'label': 'Wake a computer',
      'params': {
        'device': {'type': 'string', 'pattern': '[a-z][a-z0-9_]{0,63}'},
      },
      'command': {'device': '{{device}}'},
    },
    {
      'id': 'speed_test',
      'type': 'action',
      'label': 'Run a speed test',
      'command': {'speedTest': true},
    },
    {'id': 'new_device', 'type': 'event', 'label': 'A new device joins'},
  ],
});

/// The automation ids the network tools save for the user: the new device
/// alert and the scheduled speed test.
const networkAlertRule = 'network_new_device';
const speedScheduleRule = 'network_speed_test';

/// What an automation on the network thing does, in words, or null.
String? networkTriggerWords(Map<Object?, Object?> t) =>
    t['on'] == '$networkThing.new_device'
    ? 'a new device joins the Wi-Fi'
    : null;

/// A step on the network thing in words, the computer by [name] when
/// given.
String? networkStepWords(
  Map<Object?, Object?> s, {
  String Function(String thing)? name,
}) {
  final params = s['params'] is Map ? s['params'] as Map : const {};
  final device = params['device'];
  return switch (s['do']) {
    '$networkThing.wake' =>
      device is String
          ? 'wake ${name?.call(device) ?? device}'
          : 'wake a computer',
    '$networkThing.speed_test' => 'run a speed test',
    _ => null,
  };
}

/// The network tools: the scanner and what it remembers, ping, port check,
/// Wake-on-LAN, watching a device answer, the speed test and its history,
/// and the Wi-Fi channel view. All of it only sends: nothing here listens.
///
/// What it remembers lives in `network.json` beside the database.
class NetworkTools {
  NetworkTools(
    this._core,
    Directory home, {
    NetPlatform? platform,
    SpeedServer Function(String base)? speedServer,
    required Future<Map<String, Object?>> Function(String, Map<String, Object?>)
    call,
  }) : platform = platform ?? SystemNetPlatform(),
       _file = File('${home.path}/network.json'),
       _speedServer = speedServer ?? HttpSpeedServer.new,
       _call = call; // ignore: prefer_initializing_formals

  final EngineCore _core;
  final NetPlatform platform;
  final File _file;
  final SpeedServer Function(String base) _speedServer;
  final Future<Map<String, Object?>> Function(String, Map<String, Object?>)
  _call;
  late final oui = OuiTable.builtIn;

  var _seen = <SeenDevice>[];
  DateTime? _scannedAt;
  final _macs = <String, String>{};
  final _watched = <String>{};
  final _speed = <SpeedResult>[];
  var _alerts = false;
  var _scanEveryMinutes = 60;
  var _speedServerUrl = defaultSpeedServer;

  Future<ScanReport>? _scanning;
  Future<SpeedResult>? _testing;
  Timer? _watchTimer;
  Timer? _scanTimer;
  Future<void> _writing = Future.value();

  static const historyLimit = 200;
  static const seenLimit = 500;
  static const watchEvery = Duration(minutes: 1);

  /// Reads what it remembers.
  Future<void> open() async {
    Map<Object?, Object?> json = const {};
    try {
      final decoded = jsonDecode(await _file.readAsString());
      if (decoded is Map) json = decoded;
    } on FileSystemException {
      // Never written.
    } on FormatException {
      // Damaged: start again.
    }
    _seen = [
      for (final d in (json['seen'] as List?) ?? const [])
        ?SeenDevice.fromJson(d),
    ];
    _scannedAt = DateTime.tryParse('${json['scannedAt']}');
    final macs = json['macs'];
    if (macs is Map) {
      for (final e in macs.entries) {
        if (normalizeMac('${e.value}') case final m?) _macs['${e.key}'] = m;
      }
    }
    _watched.addAll([
      for (final w in (json['watched'] as List?) ?? const [])
        if (w is String) w,
    ]);
    _speed.addAll([
      for (final r in (json['speed'] as List?) ?? const [])
        ?SpeedResult.fromJson(r),
    ]);
    final settings = json['settings'];
    if (settings is Map) {
      _alerts = settings['newDeviceAlerts'] == true;
      _scanEveryMinutes = (settings['scanEveryMinutes'] as num?)?.toInt() ?? 60;
      _speedServerUrl =
          settings['speedServer'] as String? ?? defaultSpeedServer;
    }
    _core.builtInThings[networkThing] = invoke;
  }

  Future<void> _save() => _writing = _writing.then((_) async {
    final temp = File('${_file.path}.tmp');
    await temp.writeAsString(
      jsonEncode({
        'settings': {
          'newDeviceAlerts': _alerts,
          'scanEveryMinutes': _scanEveryMinutes,
          'speedServer': _speedServerUrl,
        },
        'scannedAt': _scannedAt?.toUtc().toIso8601String(),
        'seen': [for (final d in _seen) d.toJson()],
        'macs': _macs,
        'watched': _watched.toList()..sort(),
        'speed': [for (final r in _speed) r.toJson()],
      }),
      flush: true,
    );
    await temp.rename(_file.path);
  });

  /// Runs while the hub does: the watched devices every minute, and a scan
  /// for new devices as often as the user chose when alerts are on.
  void start() {
    _watchTimer ??= Timer.periodic(watchEvery, (_) {
      if (_watched.isNotEmpty) _core.track(checkWatched());
    });
    _armScan();
  }

  void _armScan() {
    _scanTimer?.cancel();
    _scanTimer = null;
    if (!_alerts || _watchTimer == null) return;
    _scanTimer = Timer.periodic(Duration(minutes: _scanEveryMinutes), (_) {
      _core.track(_scan(const {}).then((_) {}, onError: (Object _) {}));
    });
  }

  void stop() {
    _watchTimer?.cancel();
    _scanTimer?.cancel();
    _watchTimer = null;
    _scanTimer = null;
  }

  Future<void> close() async {
    stop();
    await _writing;
    await _scanning?.then((_) {}, onError: (Object _) {});
    await _testing?.then((_) {}, onError: (Object _) {});
  }

  late final Map<
    String,
    Future<Map<String, Object?>> Function(Map<String, Object?>)
  >
  commands = {
    'net.networks': _networks,
    'net.scan': (args) async => _reportJson(await _scan(args)),
    'net.devices': (_) async => {
      'devices': await _devicesJson(_seen),
      'scannedAt': ?_scannedAt?.toUtc().toIso8601String(),
    },
    'net.forget': _forget,
    'net.ping': _ping,
    'net.ports': _ports,
    'net.wake': _wake,
    'net.mac.set': _setMac,
    'net.watch': _watch,
    'net.watch.check': (_) async => {'checked': await checkWatched()},
    'net.settings': (_) => _settings(),
    'net.settings.set': _setSettings,
    'net.alerts.set': _setAlerts,
    'net.speed': (args) async => (await _speedTest(args)).toJson(),
    'net.speed.history': _speedHistory,
    'net.speed.schedule.set': _setSchedule,
    'net.wifi': _wifi,
  };

  // The built-in thing.

  Future<Map<String, Object?>?> invoke(
    String capability,
    Map<String, Object?> params, {
    String? by,
  }) async => switch (capability) {
    'wake' => await _wake({'id': params['device']}),
    'speed_test' => (await _speedTest(const {})).toJson(),
    _ => throw ApiError('invalid', 'the network cannot $capability'),
  };

  // Networks and the scan.

  Future<Map<String, Object?>> _networks(Map<String, Object?> _) async {
    final nets = await platform.networks();
    final arp = platform.arpBlocked;
    return {
      'networks': [for (final n in nets) n.toJson()],
      'icmp': await platform.canPing(),
      'macs': arp == null,
      'macsWhy': ?arp,
    };
  }

  Future<LocalNet> _network(Map<String, Object?> args) async {
    final subnet = optStringArg(args, 'subnet');
    final nets = await platform.networks();
    if (subnet == null) {
      if (nets.isEmpty) {
        throw ApiError(
          'unavailable',
          'This phone or computer is not on a home network. Join the Wi-Fi '
              'and try again',
        );
      }
      return nets.first;
    }
    final parsed = parseSubnet(subnet);
    if (parsed == null ||
        parsed.prefix < 22 ||
        parsed.prefix > 30 ||
        !isLocalNetworkAddress(parsed.address)) {
      throw ApiError(
        'invalid',
        'subnet must be a home network from /22 to /30, such as '
            '192.168.1.0/24',
      );
    }
    final mine = nets
        .where(
          (n) =>
              ipv4Value(n.address) >> (32 - parsed.prefix) ==
              ipv4Value(parsed.address) >> (32 - parsed.prefix),
        )
        .firstOrNull;
    return LocalNet(
      mine?.interface ?? 'other',
      mine?.address ?? parsed.address,
      parsed.prefix,
    );
  }

  /// One scan at a time: a second asks for the same answer.
  Future<ScanReport> _scan(Map<String, Object?> args) {
    if (_scanning case final running?) return running;
    final work = _runScan(args);
    _scanning = work;
    return work.whenComplete(() => _scanning = null);
  }

  Future<ScanReport> _runScan(Map<String, Object?> args) async {
    final net = await _network(args);
    final report = await NetScanner(platform).scan(
      net,
      ports: args['ports'] != false,
      onProgress: (done, total) => _core.emit({
        'event': 'net.scanProgress',
        'done': done,
        'total': total,
      }),
    );
    final now = DateTime.now().toUtc();
    final merged = mergeScan(
      _seen,
      report.hosts,
      now,
      baseline: _scannedAt == null && _seen.isEmpty,
    );
    merged.all.sort((a, b) => b.lastSeen.compareTo(a.lastSeen));
    _seen = merged.all.take(seenLimit).toList();
    _scannedAt = now;
    _joinedLast = {for (final d in merged.joined) d.key};
    await _save();
    final rows = await _devicesJson(merged.joined);
    for (final d in rows) {
      _core.emit({'event': 'net.deviceJoined', 'device': d});
      _core.raiseEvent(networkThing, 'new_device', {
        'address': d['address'],
        'mac': ?d['mac'],
        'name': ?d['name'],
        'maker': ?d['maker'],
        'label': d['label'],
      });
    }
    return report;
  }

  var _joinedLast = <String>{};

  Future<Map<String, Object?>> _reportJson(ScanReport r) async {
    final found = {for (final h in r.hosts) h.mac ?? 'ip:${h.address}'};
    final addresses = {for (final h in r.hosts) h.address};
    final now = [
      for (final d in _seen)
        if (found.contains(d.key) || addresses.contains(d.address)) d,
    ]..sort((a, b) => compareIpv4(a.address, b.address));
    return {
      'network': r.network.toJson(),
      'method': r.icmp ? 'icmp' : 'tcp',
      'macs': r.arp,
      'macsWhy': ?r.arpBlocked,
      'tookMs': r.took.inMilliseconds,
      'devices': await _devicesJson(
        now,
        self: {
          for (final h in r.hosts)
            if (h.self) h.address,
        },
      ),
      'new': _joinedLast.length,
    };
  }

  Future<List<Map<String, Object?>>> _devicesJson(
    List<SeenDevice> list, {
    Set<String> self = const {},
  }) async {
    final things = await DriftDeviceStore(_core.db).all();
    return [for (final d in list) _deviceJson(d, things, self)];
  }

  Map<String, Object?> _deviceJson(
    SeenDevice d,
    List<Device> things,
    Set<String> self,
  ) {
    final mac = d.mac;
    final thing = things
        .where(
          (t) => t.host == d.address || (mac != null && _macOfThing(t) == mac),
        )
        .firstOrNull;
    final maker = oui.makerOf(mac);
    final private = mac != null && isPrivateMac(mac);
    final isSelf = self.contains(d.address);
    final name = isSelf
        ? (Platform.isAndroid || Platform.isIOS
              ? 'This phone'
              : 'This computer')
        : d.name ?? thing?.name;
    return {
      ...d.toJson(),
      'maker': ?maker,
      if (private) 'privateMac': true,
      if (isSelf) ...{'self': true, 'selfName': name},
      'via': ?d.via,
      if (_joinedLast.contains(d.key)) 'new': true,
      'ports': [
        for (final p in d.ports) {'port': p, 'service': ?serviceOfPort(p)},
      ],
      'thing': ?(thing == null ? null : {'id': thing.id, 'name': thing.name}),
      'label':
          '${name ?? maker ?? 'A device'}'
          '${name != null && maker != null ? ' ($maker)' : ''}, ${d.address}',
    };
  }

  /// The MAC saved for [t]: its `mac` setting, a MAC stable id (WiZ), or
  /// one the user gave the network tools.
  String? _macOfThing(Device t) =>
      normalizeMac(t.settings['mac'] as String?) ??
      normalizeMac(t.stableId) ??
      _macs[t.id];

  Future<Map<String, Object?>> _forget(Map<String, Object?> args) async {
    if (args['all'] == true) {
      final n = _seen.length;
      _seen = [];
      _scannedAt = null;
      await _save();
      return {'forgotten': n};
    }
    final key = stringArg(args, 'key');
    final before = _seen.length;
    _seen.removeWhere((d) => d.key == key);
    if (_seen.length == before) {
      throw ApiError('not_found', 'the scanner remembers no device $key');
    }
    await _save();
    return {'forgotten': 1};
  }

  // Ping and port check.

  /// The address in [args]: `address`, or the host of the saved thing `id`.
  Future<({InternetAddress address, Device? thing})> _target(
    Map<String, Object?> args,
  ) async {
    Device? thing;
    var host = optStringArg(args, 'address');
    if (host == null) {
      thing = await _core.device(stringArg(args, 'id'));
      host = thing.host;
    }
    var address = InternetAddress.tryParse(host);
    if (address == null) {
      if (!RegExp(r'^[A-Za-z0-9]([A-Za-z0-9.-]{0,252})$').hasMatch(host)) {
        throw ApiError(
          'invalid',
          thing == null
              ? '$host is not an address'
              : '${thing.name} has no network address',
        );
      }
      try {
        address = (await InternetAddress.lookup(
          host,
          type: InternetAddressType.IPv4,
        ).timeout(const Duration(seconds: 3))).first;
      } on Object {
        throw ApiError('not_found', 'No address answers to the name $host');
      }
    }
    return (address: address, thing: thing);
  }

  Future<Map<String, Object?>> _ping(Map<String, Object?> args) async {
    final (:address, :thing) = await _target(args);
    final count = (optIntArg(args, 'count') ?? 4).clamp(1, 10);
    final icmp = await platform.canPing();
    final times = <double>[];
    for (var i = 0; i < count; i++) {
      if (i > 0) await Future<void>.delayed(const Duration(milliseconds: 500));
      if (icmp) {
        final r = await platform.ping(address, const Duration(seconds: 1));
        if (r.answered) times.add(r.ms ?? 0);
      } else if (await _knock(address, thing?.port) case final ms?) {
        times.add(ms);
      }
    }
    final average = times.isEmpty
        ? null
        : times.reduce((a, b) => a + b) / times.length;
    return {
      'address': address.address,
      'method': icmp ? 'icmp' : 'tcp',
      'sent': count,
      'answered': times.length,
      'ms': [for (final t in times) double.parse(t.toStringAsFixed(1))],
      'averageMs': ?(average == null
          ? null
          : double.parse(average.toStringAsFixed(1))),
    };
  }

  /// The time a TCP knock took to be answered, open or refused, or null.
  Future<double?> _knock(InternetAddress a, int? port) async {
    for (final p in [?port, ...livenessPorts]) {
      final watch = Stopwatch()..start();
      final s = await platform.connect(a, p, const Duration(seconds: 1));
      if (s != PortState.silent) return watch.elapsedMicroseconds / 1000;
    }
    return null;
  }

  Future<Map<String, Object?>> _ports(Map<String, Object?> args) async {
    final (:address, :thing) = await _target(args);
    if (!isLocalNetworkAddress(address)) {
      throw ApiError(
        'invalid',
        'The port check is for devices on your own network',
      );
    }
    final asked = args['ports'];
    final ports = asked is List
        ? [
            for (final p in asked)
              if (p is int && p > 0 && p < 65536) p,
          ]
        : [?thing?.port, ...commonPorts.keys];
    if (ports.isEmpty || ports.length > 64) {
      throw ApiError('invalid', 'ports must be 1 to 64 port numbers');
    }
    final timeout = Duration(
      milliseconds: (optIntArg(args, 'timeoutMs') ?? 800).clamp(100, 5000),
    );
    final results = <int, PortState>{};
    await pooled(ports.toSet(), 8, (p) async {
      results[p] = await platform.connect(address, p, timeout);
    });
    return {
      'address': address.address,
      'timeoutMs': timeout.inMilliseconds,
      'ports': [
        for (final p in ports.toSet().toList()..sort())
          {
            'port': p,
            'service': ?serviceOfPort(p),
            'state': switch (results[p]!) {
              PortState.open => 'open',
              PortState.refused => 'closed',
              PortState.silent => 'no_answer',
            },
          },
      ],
    };
  }

  // Wake-on-LAN.

  Future<Map<String, Object?>> _wake(Map<String, Object?> args) async {
    String? mac = normalizeMac(optStringArg(args, 'mac'));
    Device? thing;
    if (optStringArg(args, 'mac') != null && mac == null) {
      throw ApiError('invalid', 'mac must look like AA:BB:CC:DD:EE:FF');
    }
    if (mac == null) {
      thing = await _core.device(stringArg(args, 'id'));
      mac =
          _macOfThing(thing) ??
          _seen
              .where((d) => d.address == thing!.host && d.mac != null)
              .firstOrNull
              ?.mac;
      if (mac == null) {
        throw ApiError(
          'invalid',
          '${thing.name} has no MAC address saved. Scan the network from a '
              'computer or the hub to learn it, or type it in',
        );
      }
    }
    final nets = await platform.networks();
    await platform.wake(
      wakeOnLanPacketFor(mac),
      directed: nets.isEmpty ? null : broadcastOf(nets.first),
    );
    return {'mac': mac, 'id': ?thing?.id, 'sent': true};
  }

  Future<Map<String, Object?>> _setMac(Map<String, Object?> args) async {
    final thing = await _core.device(stringArg(args, 'id'));
    final text = optStringArg(args, 'mac');
    if (text == null) {
      _macs.remove(thing.id);
    } else {
      final mac = normalizeMac(text);
      if (mac == null) {
        throw ApiError('invalid', 'mac must look like AA:BB:CC:DD:EE:FF');
      }
      _macs[thing.id] = mac;
    }
    await _save();
    return {'id': thing.id, 'mac': ?_macOfThing(thing)};
  }

  /// Every saved thing with a MAC the tools know, which Wake can reach.
  Future<List<Map<String, Object?>>> _wakeable() async {
    final out = <Map<String, Object?>>[];
    for (final t in await DriftDeviceStore(_core.db).all()) {
      final mac =
          _macOfThing(t) ??
          _seen
              .where((d) => d.address == t.host && d.mac != null)
              .firstOrNull
              ?.mac;
      out.add({
        'id': t.id,
        'name': t.name,
        'host': t.host,
        'mac': ?mac,
        'watched': _watched.contains(t.id),
        if (t.state[reachableKey] case final bool r) 'reachable': r,
      });
    }
    return out;
  }

  // Watching a device answer.

  Future<Map<String, Object?>> _watch(Map<String, Object?> args) async {
    final thing = await _core.device(stringArg(args, 'id'));
    final on = args['on'] != false;
    if (on) {
      _watched.add(thing.id);
    } else {
      _watched.remove(thing.id);
    }
    await _save();
    bool? reachable;
    if (on) reachable = (await _check(thing.id));
    return {'id': thing.id, 'watched': on, 'reachable': ?reachable};
  }

  /// Checks each watched device once and writes whether it answered as its
  /// `reachable` state, so rules start on it ("when the NAS stops
  /// answering") and its Activity says when it stopped and came back.
  /// Returns how many were checked.
  Future<int> checkWatched() async {
    var n = 0;
    for (final id in _watched.toList()) {
      try {
        await _check(id);
        n++;
      } on ApiError {
        // Removed since: stop watching it.
        _watched.remove(id);
        await _save();
      }
    }
    return n;
  }

  Future<bool> _check(String id) async {
    final thing = await _core.device(id);
    bool answered;
    try {
      final (:address, thing: _) = await _target({'id': id});
      answered =
          (await platform.canPing() &&
              (await platform.ping(
                address,
                const Duration(seconds: 1),
              )).answered) ||
          await _knock(address, thing.port) != null;
    } on ApiError {
      answered = false;
    }
    if (thing.state[reachableKey] != answered) {
      await _core.devices.mergeState(id, {
        reachableKey: answered,
      }, seen: answered);
    }
    return answered;
  }

  // Settings.

  Future<Map<String, Object?>> _settings() async {
    final schedule = await _call('automation.get', {'id': speedScheduleRule});
    final alertRule = await _call('automation.get', {'id': networkAlertRule});
    return {
      'newDeviceAlerts': _alerts && alertRule['ok'] == true,
      'scanEveryMinutes': _scanEveryMinutes,
      'speedServer': _speedServerUrl,
      'speedSchedule': ?_scheduleOf(schedule),
      'things': await _wakeable(),
    };
  }

  static Map<String, Object?>? _scheduleOf(Map<String, Object?> r) {
    if (r['ok'] != true) return null;
    final spec = r['spec'];
    final when = spec is Map ? spec['when'] : null;
    final first = when is List && when.isNotEmpty ? when.first : null;
    if (first is! Map || first['time'] is! String) return null;
    return {'at': first['time'], 'days': ?first['days']};
  }

  Future<Map<String, Object?>> _setSettings(Map<String, Object?> args) async {
    if (optIntArg(args, 'scanEveryMinutes') case final minutes?) {
      if (minutes < 15 || minutes > 1440) {
        throw ApiError(
          'invalid',
          'scanEveryMinutes must be 15 to 1440, so scans stay polite',
        );
      }
      _scanEveryMinutes = minutes;
    }
    if (args.containsKey('speedServer')) {
      final url = optStringArg(args, 'speedServer') ?? defaultSpeedServer;
      final uri = Uri.tryParse(url);
      if (uri == null ||
          !(uri.isScheme('https') || uri.isScheme('http')) ||
          uri.host.isEmpty) {
        throw ApiError(
          'invalid',
          'speedServer must be a web address such as $defaultSpeedServer',
        );
      }
      _speedServerUrl = url;
    }
    await _save();
    _armScan();
    return _settings();
  }

  Future<Map<String, Object?>> _setAlerts(Map<String, Object?> args) async {
    final on = args['on'] != false;
    if (on) {
      final saved = await _call('automation.save', {
        'form': 'rule',
        'trusted': true,
        'id': networkAlertRule,
        'replace': true,
        'spec': {
          'id': networkAlertRule,
          'name': 'Tell me when a new device joins the Wi-Fi',
          'icon': 'bell',
          'color': '#94A3B8',
          'when': [
            {'on': '$networkThing.new_device', 'event': true},
          ],
          'then': [
            {
              'notify': {'title': 'New on the Wi-Fi: {{msg.payload.label}}'},
            },
          ],
        },
      });
      _failed(saved);
    } else {
      await _call('automation.remove', {'id': networkAlertRule});
    }
    _alerts = on;
    await _save();
    _armScan();
    return _settings();
  }

  static void _failed(Map<String, Object?> r) {
    if (r['ok'] == true) return;
    final e = r['error'];
    throw ApiError(
      e is Map ? '${e['type']}' : 'invalid',
      e is Map ? '${e['message']}' : 'it was not saved',
    );
  }

  // The speed test.

  Future<SpeedResult> _speedTest(Map<String, Object?> args) {
    if (_testing case final running?) return running;
    final work = _runSpeedTest(optStringArg(args, 'server') ?? _speedServerUrl);
    _testing = work;
    return work.whenComplete(() => _testing = null);
  }

  Future<SpeedResult> _runSpeedTest(String base) async {
    final server = _speedServer(base);
    try {
      final result = await SpeedTest(server, label: base).run(
        onStage: (stage) =>
            _core.emit({'event': 'net.speedStage', 'stage': stage}),
      );
      _speed.add(result);
      while (_speed.length > historyLimit) {
        _speed.removeAt(0);
      }
      await _save();
      _core.emit({'event': 'net.speedDone', 'result': result.toJson()});
      return result;
    } on ApiError {
      rethrow;
    } on Object {
      throw ApiError(
        'unreachable',
        'The speed test server did not answer. Is the internet working?',
      );
    } finally {
      await server.close();
    }
  }

  Future<Map<String, Object?>> _speedHistory(Map<String, Object?> args) async {
    final limit = (optIntArg(args, 'limit') ?? 50).clamp(1, historyLimit);
    final list = _speed.length > limit
        ? _speed.sublist(_speed.length - limit)
        : _speed;
    return {
      'results': [for (final r in list) r.toJson()],
      'server': _speedServerUrl,
      'running': _testing != null,
    };
  }

  Future<Map<String, Object?>> _setSchedule(Map<String, Object?> args) async {
    final at = optStringArg(args, 'at');
    if (at == null) {
      await _call('automation.remove', {'id': speedScheduleRule});
      return _settings();
    }
    final days = args['days'];
    final saved = await _call('automation.save', {
      'form': 'rule',
      'trusted': true,
      'id': speedScheduleRule,
      'replace': true,
      'spec': {
        'id': speedScheduleRule,
        'name': 'Speed test',
        'icon': 'bolt',
        'color': '#4D9DFF',
        'when': [
          {'time': at, 'days': ?days},
        ],
        'then': [
          {'do': '$networkThing.speed_test'},
        ],
      },
    });
    _failed(saved);
    return _settings();
  }

  // Wi-Fi channels.

  Future<Map<String, Object?>> _wifi(Map<String, Object?> args) async {
    final given = args['networks'];
    List<WifiNetwork> networks;
    if (given is List) {
      networks = [
        for (final n in given)
          if (n is Map) ?WifiNetwork.fromJson(n),
      ];
    } else {
      final scan = await platform.wifiScan();
      if (scan.unsupported case final why?) {
        return {'supported': false, 'why': why};
      }
      networks = scan.networks;
    }
    networks.sort((a, b) => (b.signal ?? -200).compareTo(a.signal ?? -200));
    return {
      'supported': true,
      'networks': [for (final n in networks) n.toJson()],
      'bands': [for (final a in adviseChannels(networks)) a.toJson()],
    };
  }
}
