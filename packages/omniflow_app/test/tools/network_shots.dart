// Screenshots of the network tools with made-up data, at a phone's size and
// with real fonts. Not part of the suite (no _test suffix). Run with:
//   flutter test test/tools/network_shots.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:omniflow_app/service/wifi_scan.dart';
import 'package:omniflow_app/state/providers.dart';
import 'package:omniflow_app/ui/theme.dart';
import 'package:omniflow_app/ui/tools/network/network_providers.dart';
import 'package:omniflow_app/ui/tools/network/network_scanner_page.dart';
import 'package:omniflow_app/ui/tools/network/ping_page.dart';
import 'package:omniflow_app/ui/tools/network/speed_test_page.dart';
import 'package:omniflow_app/ui/tools/network/wake_page.dart';
import 'package:omniflow_app/ui/tools/network/wifi_channels_page.dart';
import 'package:omniflow_app/api/network_calls.dart';

import '../fake_engine.dart';

final _dir = Directory('${Platform.environment['HOME']}/scratch/network_tools');
final _frame = GlobalKey();

Future<void> _fonts() async {
  final flutter = Platform.environment['FLUTTER_ROOT'];
  final material = '$flutter/bin/cache/artifacts/material_fonts';
  final fonts = <(String, String)>[
    for (final w in ['Regular', 'Medium', 'Bold'])
      ('Roboto', '$material/Roboto-$w.ttf'),
    for (final w in ['Regular', 'Medium', 'Bold'])
      ('FlutterTest', '$material/Roboto-$w.ttf'),
    ('MaterialIcons', '$material/MaterialIcons-Regular.otf'),
  ];
  final cache = Directory(
    '${Platform.environment['HOME']}/.pub-cache/hosted/pub.dev',
  );
  for (final d in cache.listSync().whereType<Directory>()) {
    if (d.path.contains('material_symbols_icons-')) {
      fonts.add((
        'packages/material_symbols_icons/MaterialSymbolsRounded',
        '${d.path}/lib/fonts/MaterialSymbolsRounded.ttf',
      ));
    }
  }
  final loaders = <String, FontLoader>{};
  for (final (family, path) in fonts) {
    final f = File(path);
    if (!f.existsSync()) continue;
    (loaders[family] ??= FontLoader(
      family,
    )).addFont(Future.value(ByteData.view(f.readAsBytesSync().buffer)));
  }
  for (final l in loaders.values) {
    await l.load();
  }
}

Future<void> _pump(
  WidgetTester tester,
  FakeEngine engine,
  Widget page,
  List<Override> overrides,
) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.625;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        engineConnectionProvider.overrideWithValue(engine),
        ...overrides,
      ],
      child: RepaintBoundary(
        key: _frame,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: omniTheme(brightness: Brightness.light),
          home: page,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _shot(WidgetTester tester, String name) async {
  await tester.runAsync(() async {
    final b =
        _frame.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await b.toImage(pixelRatio: tester.view.devicePixelRatio);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    _dir.createSync(recursive: true);
    File('${_dir.path}/rendered-$name.png')
        .writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

class _Scanner implements WifiScanner {
  @override
  bool get scansInApp => true;

  @override
  Future<WifiScan> scan() async =>
      (state: WifiScanState.ok, networks: const <Map<String, Object?>>[]);
}

Map<String, Object?> _d(
  String address,
  String? name, {
  String? mac,
  String? maker,
  List<int> ports = const [],
  Map<String, Object?>? thing,
  bool isNew = false,
}) => {
  'key': mac ?? 'ip:$address',
  'address': address,
  'mac': ?mac,
  'name': ?name,
  'maker': ?maker,
  'firstSeen': '2026-11-20T09:00:00Z',
  'lastSeen': '2026-12-03T08:30:00Z',
  'ports': [
    for (final p in ports)
      {
        'port': p,
        'service': switch (p) {
          22 => 'Remote login (SSH)',
          53 => 'Name server (DNS)',
          80 => 'Web page',
          445 => 'File sharing (SMB)',
          8009 => 'Cast device',
          _ => null,
        },
      },
  ],
  'thing': ?thing,
  if (isNew) 'new': true,
  'via': 'icmp',
};

void main() {
  late FakeEngine engine;
  final overrides = <Override>[
    netSystemProvider.overrideWithValue(NetSystem.computer),
    wifiScannerProvider.overrideWithValue(const EngineWifiScanner()),
  ];

  setUpAll(_fonts);
  setUp(() {
    engine = FakeEngine();
    final devices = [
      _d(
        '192.168.1.1',
        'router.lan',
        mac: 'A0:B1:C2:D3:E4:F5',
        maker: 'TP-Link',
        ports: [53, 80],
      ),
      {..._d('192.168.1.20', null), 'self': true, 'selfName': 'This computer'},
      _d(
        '192.168.1.31',
        'Living-Room-TV',
        mac: 'F4:F5:D8:00:00:31',
        maker: 'Google',
        ports: [8009],
      ),
      _d(
        '192.168.1.40',
        'nas',
        mac: 'B8:27:EB:00:00:40',
        maker: 'Raspberry Pi Foundation',
        ports: [22, 80, 445],
        thing: {'id': 'nas', 'name': 'The NAS'},
      ),
      _d('192.168.1.77', 'Asha-iPhone', mac: 'DA:A1:19:00:00:77', isNew: true),
    ];
    engine.answers['net.devices'] = {'ok': true, 'devices': devices};
    engine.answers['net.scan'] = {
      'ok': true,
      'method': 'icmp',
      'macs': true,
      'tookMs': 18000,
      'new': 1,
      'devices': devices,
    };
    engine.answers['net.settings'] = {
      'ok': true,
      'newDeviceAlerts': true,
      'speedSchedule': {'at': '03:00'},
      'things': [
        {
          'id': 'nas',
          'name': 'The NAS',
          'host': '192.168.1.40',
          'mac': 'B8:27:EB:00:00:40',
          'watched': true,
          'reachable': true,
        },
        {
          'id': 'study_pc',
          'name': 'Study PC',
          'host': '192.168.1.30',
          'mac': 'AA:BB:CC:DD:EE:FF',
          'watched': true,
          'reachable': false,
        },
        {'id': 'desk_lamp', 'name': 'Desk lamp', 'host': '192.168.1.41'},
      ],
    };
    engine.answers['net.ping'] = {
      'ok': true,
      'method': 'icmp',
      'sent': 4,
      'answered': 4,
      'averageMs': 2.8,
    };
    engine.answers['net.ports'] = {
      'ok': true,
      'ports': [
        {'port': 22, 'service': 'Remote login (SSH)', 'state': 'open'},
        {'port': 80, 'service': 'Web page', 'state': 'open'},
        {'port': 443, 'service': 'Secure web page', 'state': 'closed'},
        {'port': 3389, 'service': 'Remote desktop', 'state': 'no_answer'},
      ],
    };
    engine.answers['net.speed.history'] = {
      'ok': true,
      'server': 'https://speed.cloudflare.com',
      'results': [
        for (final (i, (d, u, l)) in [
          (182.0, 41.0, 24.0),
          (205.6, 172.7, 33.0),
          (190.0, 160.0, 21.0),
          (140.0, 120.0, 40.0),
          (210.0, 175.0, 19.0),
          (198.0, 168.0, 22.0),
        ].indexed)
          {
            'at': DateTime.utc(
              2026,
              11,
              28 + i ~/ 2,
              3 + i % 2 * 12,
            ).toIso8601String(),
            'latencyMs': l,
            'jitterMs': 3,
            'downloadMbps': d,
            'uploadMbps': u,
          },
      ],
    };
    engine.answers['net.wifi'] = {
      'ok': true,
      'supported': true,
      'networks': [
        {
          'ssid': 'Home',
          'channel': 6,
          'band': '2.4 GHz',
          'signal': -42,
          'signalWords': 'Strong',
          'current': true,
        },
        {
          'ssid': 'Flat 2',
          'channel': 6,
          'band': '2.4 GHz',
          'signal': -61,
          'signalWords': 'Good',
        },
        {
          'ssid': 'Cafe',
          'channel': 1,
          'band': '2.4 GHz',
          'signal': -70,
          'signalWords': 'Weak',
        },
        {
          'ssid': 'Home',
          'channel': 36,
          'band': '5 GHz',
          'signal': -50,
          'signalWords': 'Strong',
        },
        {
          'ssid': '',
          'channel': 149,
          'band': '5 GHz',
          'signal': -80,
          'signalWords': 'Very weak',
        },
      ],
      'bands': [
        {
          'band': '2.4 GHz',
          'channels': {'1': 1, '6': 2},
          'suggestion': 11,
          'words': 'Channel 11 is free: no other network is near it.',
        },
        {
          'band': '5 GHz',
          'channels': {'36': 1, '149': 1},
          'suggestion': 40,
          'words': 'Channel 40 is the quietest: 1 other network near it.',
        },
      ],
    };
  });

  testWidgets('scanner', (tester) async {
    await _pump(tester, engine, const NetworkScannerPage(), overrides);
    await tester.tap(find.byKey(const ValueKey('net-scan')));
    await tester.pumpAndSettle();
    await _shot(tester, '05_scanner_hub');
    await tester.tap(
      find.byKey(const ValueKey('net-device-B8:27:EB:00:00:40')),
    );
    await tester.pumpAndSettle();
    await _shot(tester, '06_device_page');
  });

  testWidgets('ping', (tester) async {
    await _pump(
      tester,
      engine,
      const PingPage(initial: '192.168.1.40'),
      overrides,
    );
    await tester.tap(find.byKey(const ValueKey('net-ping')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('net-ports')));
    await tester.pumpAndSettle();
    await _shot(tester, '07_ping_ports');
  });

  testWidgets('wake', (tester) async {
    await _pump(tester, engine, const WakePage(), overrides);
    await _shot(tester, '08_wake_watch');
  });

  testWidgets('speed', (tester) async {
    await _pump(tester, engine, const SpeedTestPage(), overrides);
    await _shot(tester, '09_speed_test');
  });

  testWidgets('wifi', (tester) async {
    await _pump(tester, engine, const WifiChannelsPage(), overrides);
    await _shot(tester, '10_wifi_channels');
  });

  testWidgets('wifi on iOS', (tester) async {
    await _pump(tester, engine, const WifiChannelsPage(), [
      netSystemProvider.overrideWithValue(NetSystem.ios),
      wifiScannerProvider.overrideWithValue(_Scanner()),
    ]);
    await _shot(tester, '11_wifi_ios');
  });

  test('the calls stay named', () => expect(NetworkCalls.scan, 'net.scan'));
}
