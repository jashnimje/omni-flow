import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:omniflow_app/service/wifi_scan.dart';
import 'package:omniflow_app/state/providers.dart';
import 'package:omniflow_app/ui/design/design.dart';
import 'package:omniflow_app/ui/tools/network/network_providers.dart';
import 'package:omniflow_app/ui/tools/network/network_scanner_page.dart';
import 'package:omniflow_app/ui/tools/network/ping_page.dart';
import 'package:omniflow_app/ui/tools/network/speed_test_page.dart';
import 'package:omniflow_app/ui/tools/network/wake_page.dart';
import 'package:omniflow_app/ui/tools/network/wifi_channels_page.dart';
import 'package:omniflow_app/ui/tools/tool_providers.dart';
import 'package:omniflow_app/ui/make/make_screen.dart';

import '../fake_engine.dart';
import '../screen_harness.dart';
import '../section_helpers.dart';

class _Scanner implements WifiScanner {
  _Scanner(this.state, [this.networks = const []]);

  final WifiScanState state;
  final List<Map<String, Object?>> networks;
  var scans = 0;

  @override
  bool get scansInApp => true;

  @override
  Future<WifiScan> scan() async {
    scans++;
    return (state: state, networks: networks);
  }
}

Map<String, Object?> _device(
  String address, {
  String? mac,
  String? name,
  String? maker,
  List<int> ports = const [],
  Map<String, Object?>? thing,
  bool isNew = false,
  bool self = false,
}) => {
  'key': mac ?? 'ip:$address',
  'address': address,
  'mac': ?mac,
  'name': ?name,
  'maker': ?maker,
  'firstSeen': '2026-12-01T09:00:00Z',
  'lastSeen': '2026-12-03T09:00:00Z',
  'ports': [
    for (final p in ports)
      {'port': p, 'service': p == 22 ? 'Remote login (SSH)' : null},
  ],
  'thing': ?thing,
  if (isNew) 'new': true,
  if (self) 'self': true,
  'via': 'icmp',
};

void main() {
  late FakeEngine engine;

  setUp(() => engine = FakeEngine());

  List<Override> overrides({
    NetSystem system = NetSystem.android,
    WifiScanner? scanner,
  }) => [
    netSystemProvider.overrideWithValue(system),
    wifiScannerProvider.overrideWithValue(
      scanner ?? _Scanner(WifiScanState.ok),
    ),
    wifiNamePermissionProvider.overrideWithValue(() async => true),
    flashRouteProvider.overrideWithValue(FlashRoute.phone),
  ];

  testWidgets('Make has a Network tools section', (tester) async {
    await pumpScreen(
      tester,
      engine,
      const MakeScreen(),
      overrides: overrides(),
    );
    await openSectionKey(tester, 'make-network');
    for (final k in [
      'tools-net-scan',
      'tools-net-ping',
      'tools-net-wake',
      'tools-net-speed',
      'tools-net-wifi',
    ]) {
      expect(find.byKey(ValueKey(k)), findsOneWidget, reason: k);
    }
    await tester.tap(find.byKey(const ValueKey('tools-net-speed')));
    await tester.pumpAndSettle();
    expect(find.text('Speed test'), findsWidgets);
  });

  testWidgets('on an iPhone the Wi-Fi row says it cannot', (tester) async {
    await pumpScreen(
      tester,
      engine,
      const MakeScreen(),
      overrides: overrides(system: NetSystem.ios),
    );
    await openSectionKey(tester, 'make-network');
    expect(find.textContaining('iOS does not allow it'), findsOneWidget);
  });

  group('the scanner', () {
    setUp(() {
      engine.answers['net.devices'] = {
        'ok': true,
        'devices': [_device('192.168.1.9', name: 'Old printer')],
      };
      engine.answers['net.settings'] = {'ok': true, 'newDeviceAlerts': false};
      engine.answers['net.scan'] = {
        'ok': true,
        'method': 'tcp',
        'macs': false,
        'macsWhy':
            'Android 10 and later do not let apps read the MAC addresses of '
            'other devices. Scan from the hub to see them',
        'tookMs': 21000,
        'new': 1,
        'devices': [
          _device('192.168.1.1', name: 'router.lan', ports: [53, 80]),
          _device('192.168.1.20', self: true),
          _device(
            '192.168.1.40',
            mac: 'B8:27:EB:00:00:40',
            name: 'nas',
            maker: 'Raspberry Pi Foundation',
            ports: [22, 445],
            thing: {'id': 'nas', 'name': 'The NAS'},
          ),
          _device('192.168.1.77', name: 'Asha-iPhone', isNew: true),
        ],
      };
    });

    testWidgets('shows what it remembers, then scans', (tester) async {
      await pumpScreen(
        tester,
        engine,
        const NetworkScannerPage(),
        overrides: overrides(),
      );
      expect(find.text('Seen before'), findsOneWidget);
      expect(find.text('Old printer'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('net-scan')));
      await tester.pumpAndSettle();
      expect(engine.calls.where((c) => c.$1 == 'net.scan'), hasLength(1));
      expect(find.text('On the network'), findsOneWidget);
      expect(find.text('This phone'), findsOneWidget);
      expect(find.text('Asha-iPhone'), findsOneWidget);
      expect(find.text('New'), findsOneWidget);
      expect(find.textContaining('In OmniFlow'), findsOneWidget);
      expect(find.byKey(const ValueKey('net-macs-why')), findsOneWidget);
      expect(find.textContaining('cannot ping'), findsOneWidget);
      // The old printer was not seen this time.
      expect(find.text('Not seen this time'), findsOneWidget);
    });

    testWidgets('search narrows the list', (tester) async {
      await pumpScreen(
        tester,
        engine,
        const NetworkScannerPage(),
        overrides: overrides(),
      );
      await tester.tap(find.byKey(const ValueKey('net-scan')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('net-search')), 'rasp');
      await tester.pumpAndSettle();
      expect(find.text('nas'), findsOneWidget);
      expect(find.text('Asha-iPhone'), findsNothing);
    });

    testWidgets('a device page has its maker, ports, ping and wake', (
      tester,
    ) async {
      engine.answers['net.ping'] = {
        'ok': true,
        'method': 'icmp',
        'sent': 4,
        'answered': 4,
        'averageMs': 3.2,
      };
      await pumpScreen(
        tester,
        engine,
        const NetworkScannerPage(),
        overrides: overrides(),
      );
      await tester.tap(find.byKey(const ValueKey('net-scan')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('net-device-B8:27:EB:00:00:40')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Raspberry Pi Foundation'), findsWidgets);
      expect(find.text('Remote login (SSH)'), findsOneWidget);
      expect(find.text('In OmniFlow as The NAS'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('net-ping')));
      await tester.pumpAndSettle();
      expect(engine.calls.last.$2, {'address': '192.168.1.40'});
      expect(find.text('Answers in 3 ms'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('net-wake')));
      await tester.pumpAndSettle();
      final wake = engine.calls.lastWhere((c) => c.$1 == 'net.wake');
      expect(wake.$2, {'id': 'nas'});
    });

    testWidgets('a device not in OmniFlow offers to add it', (tester) async {
      await pumpScreen(
        tester,
        engine,
        const NetworkScannerPage(),
        overrides: overrides(),
      );
      await tester.tap(find.byKey(const ValueKey('net-scan')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('net-device-ip:192.168.1.77')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('net-add')), findsOneWidget);
      expect(find.textContaining('This phone cannot read it'), findsOneWidget);
      // No MAC here, so no Wake.
      expect(find.byKey(const ValueKey('net-wake')), findsNothing);
    });

    testWidgets('new device alerts turn on from Options', (tester) async {
      await pumpScreen(
        tester,
        engine,
        const NetworkScannerPage(),
        overrides: overrides(),
      );
      await tester.tap(find.text('Options'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('net-alerts')),
          matching: find.byType(Switch),
        ),
      );
      await tester.pumpAndSettle();
      final set = engine.calls.lastWhere((c) => c.$1 == 'net.alerts.set');
      expect(set.$2, {'on': true});
    });

    testWidgets('with nothing seen it says how to start', (tester) async {
      engine.answers['net.devices'] = {'ok': true, 'devices': <Object?>[]};
      await pumpScreen(
        tester,
        engine,
        const NetworkScannerPage(),
        overrides: overrides(),
      );
      expect(find.byKey(const ValueKey('net-empty')), findsOneWidget);
    });
  });

  testWidgets('ping and port check for any address', (tester) async {
    engine.answers['net.ping'] = {
      'ok': true,
      'method': 'icmp',
      'sent': 4,
      'answered': 0,
    };
    engine.answers['net.ports'] = {
      'ok': true,
      'ports': [
        {'port': 22, 'service': 'Remote login (SSH)', 'state': 'open'},
        {'port': 80, 'service': 'Web page', 'state': 'closed'},
        {'port': 8080, 'state': 'no_answer'},
      ],
    };
    await pumpScreen(tester, engine, const PingPage(), overrides: overrides());
    final ping = find.byKey(const ValueKey('net-ping'));
    expect(tester.widget<OmniButton>(ping).onPressed, isNull);
    await tester.enterText(
      find.byKey(const ValueKey('ping-address')),
      '192.168.1.5',
    );
    await tester.pumpAndSettle();
    await tester.tap(ping);
    await tester.pumpAndSettle();
    expect(find.text('Did not answer'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('net-ports')));
    await tester.pumpAndSettle();
    expect(engine.calls.last.$1, 'net.ports');
    expect(engine.calls.last.$2, {'address': '192.168.1.5'});
    expect(find.text('Open'), findsOneWidget);
    expect(find.text('Closed'), findsOneWidget);
    expect(find.text('No answer'), findsOneWidget);
    expect(find.text('Port 8080'), findsWidgets);
  });

  testWidgets('wake and watch a saved computer', (tester) async {
    engine.answers['net.settings'] = {
      'ok': true,
      'things': [
        {
          'id': 'study_pc',
          'name': 'Study PC',
          'host': '192.168.1.30',
          'mac': 'AA:BB:CC:DD:EE:FF',
          'watched': true,
          'reachable': false,
        },
        {'id': 'lamp', 'name': 'Desk lamp', 'host': '192.168.1.41'},
      ],
    };
    engine.answers['net.watch'] = {'ok': true, 'watched': false};
    await pumpScreen(tester, engine, const WakePage(), overrides: overrides());
    expect(find.textContaining('not answering'), findsOneWidget);
    expect(find.textContaining('No MAC address yet'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('wake-now-study_pc')));
    await tester.pumpAndSettle();
    expect(engine.calls.last.$1, 'net.wake');
    expect(engine.calls.last.$2, {'id': 'study_pc'});
    await tester.tap(find.byKey(const ValueKey('wake-lamp')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('wake-sheet-watch')),
        matching: find.byType(Switch),
      ),
    );
    await tester.pumpAndSettle();
    expect(engine.calls.last.$1, 'net.watch');
    expect(engine.calls.last.$2, {'id': 'lamp', 'on': true});
  });

  testWidgets('the speed test shows its history, runs and schedules', (
    tester,
  ) async {
    engine.answers['net.speed.history'] = {
      'ok': true,
      'server': 'https://speed.cloudflare.com',
      'results': [
        {
          'at': '2026-12-02T08:00:00Z',
          'latencyMs': 30,
          'jitterMs': 4,
          'downloadMbps': 180.2,
          'uploadMbps': 40.5,
        },
        {
          'at': '2026-12-03T08:00:00Z',
          'latencyMs': 18,
          'jitterMs': 2,
          'downloadMbps': 205.6,
          'uploadMbps': 172.7,
        },
      ],
    };
    engine.answers['net.settings'] = {'ok': true};
    await pumpScreen(
      tester,
      engine,
      const SpeedTestPage(),
      overrides: overrides(),
    );
    expect(find.text('206 Mbps'), findsOneWidget);
    expect(find.textContaining('latency 18 ms'), findsWidgets);
    expect(find.byKey(const ValueKey('plotter')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('speed-run')));
    await tester.pumpAndSettle();
    expect(engine.calls.where((c) => c.$1 == 'net.speed'), hasLength(1));
    await tester.tap(find.text('Options'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('speed-schedule')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('speed-schedule-03:00')));
    await tester.pumpAndSettle();
    expect(engine.calls.last.$1, 'net.speed.schedule.set');
    expect(engine.calls.last.$2, {'at': '03:00'});
  });

  group('Wi-Fi channels', () {
    final networks = [
      {'ssid': 'Home', 'frequency': 2437, 'level': -45, 'current': true},
      {'ssid': 'Cafe', 'frequency': 2412, 'level': -55},
    ];

    testWidgets('passes the phone scan in and shows the advice', (
      tester,
    ) async {
      final scanner = _Scanner(WifiScanState.ok, networks);
      engine.answers['net.wifi'] = {
        'ok': true,
        'supported': true,
        'networks': [
          {
            'ssid': 'Home',
            'channel': 6,
            'band': '2.4 GHz',
            'signal': -45,
            'signalWords': 'Strong',
            'current': true,
          },
          {
            'ssid': '',
            'channel': 1,
            'band': '2.4 GHz',
            'signal': -55,
            'signalWords': 'Strong',
          },
        ],
        'bands': [
          {
            'band': '2.4 GHz',
            'channels': {'1': 1, '6': 1},
            'suggestion': 11,
            'words': 'Channel 11 is free: no other network is near it.',
          },
        ],
      };
      await pumpScreen(
        tester,
        engine,
        const WifiChannelsPage(),
        overrides: overrides(scanner: scanner),
      );
      expect(scanner.scans, 1);
      expect(engine.calls.last.$2, {'networks': networks});
      expect(find.text('Channel 11'), findsOneWidget);
      expect(find.textContaining('is free'), findsOneWidget);
      expect(find.text('Hidden network'), findsOneWidget);
      expect(find.textContaining('you are on it'), findsOneWidget);
    });

    testWidgets('says to allow location when Android refuses', (tester) async {
      await pumpScreen(
        tester,
        engine,
        const WifiChannelsPage(),
        overrides: overrides(scanner: _Scanner(WifiScanState.denied)),
      );
      expect(find.textContaining('Allow location'), findsOneWidget);
      expect(engine.calls.where((c) => c.$1 == 'net.wifi'), isEmpty);
    });

    testWidgets('says plainly that iOS does not allow it', (tester) async {
      await pumpScreen(
        tester,
        engine,
        const WifiChannelsPage(),
        overrides: overrides(system: NetSystem.ios),
      );
      expect(find.text('Not on an iPhone'), findsOneWidget);
      expect(find.textContaining('iOS does not let apps'), findsOneWidget);
    });

    testWidgets('on a computer the engine scans', (tester) async {
      engine.answers['net.wifi'] = {
        'ok': true,
        'supported': true,
        'networks': <Object?>[],
        'bands': <Object?>[],
      };
      await pumpScreen(
        tester,
        engine,
        const WifiChannelsPage(),
        overrides: overrides(
          system: NetSystem.computer,
          scanner: const EngineWifiScanner(),
        ),
      );
      expect(engine.calls.last.$1, 'net.wifi');
      expect(engine.calls.last.$2, <String, Object?>{});
      expect(find.text('No network is in reach.'), findsOneWidget);
    });
  });
}
