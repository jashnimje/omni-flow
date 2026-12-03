import 'dart:convert';
import 'dart:io';

import 'package:omniflow_engine/src/net/net_platform.dart';
import 'package:omniflow_engine/src/net/net_scan.dart';
import 'package:omniflow_engine/src/net/speed_test.dart';
import 'package:omniflow_engine/src/net/wifi_channels.dart';
import 'package:test/test.dart';

import '../support/fake_net.dart';

final _t0 = DateTime.utc(2026, 12, 1, 9);
final _t1 = DateTime.utc(2026, 12, 2, 9);

void main() {
  group('merging a scan', () {
    test('the first scan only learns what is there', () {
      final r = mergeScan(
        [],
        [
          FoundHost('192.168.1.1', mac: 'A0:B1:C2:D3:E4:F5'),
          FoundHost('192.168.1.40'),
        ],
        _t0,
        baseline: true,
      );
      expect(r.all, hasLength(2));
      expect(r.joined, isEmpty);
    });

    test('a device seen again is not new, and a new one is', () {
      final first = mergeScan(
        [],
        [FoundHost('192.168.1.1', mac: 'A0:B1:C2:D3:E4:F5')],
        _t0,
        baseline: true,
      );
      final r = mergeScan(first.all, [
        FoundHost('192.168.1.1', mac: 'A0:B1:C2:D3:E4:F5'),
        FoundHost('192.168.1.77', mac: 'B8:27:EB:00:00:77'),
      ], _t1);
      expect(r.all, hasLength(2));
      expect(r.joined.single.mac, 'B8:27:EB:00:00:77');
      final router = r.all.firstWhere((d) => d.mac == 'A0:B1:C2:D3:E4:F5');
      expect(router.firstSeen, _t0);
      expect(router.lastSeen, _t1);
    });

    test('a device that moved address is the same device', () {
      final first = mergeScan(
        [],
        [FoundHost('192.168.1.50', mac: 'B8:27:EB:00:00:01')],
        _t0,
        baseline: true,
      );
      final r = mergeScan(first.all, [
        FoundHost('192.168.1.51', mac: 'B8:27:EB:00:00:01'),
      ], _t1);
      expect(r.all.single.address, '192.168.1.51');
      expect(r.joined, isEmpty);
    });

    test('one MAC answering twice is one device', () {
      final r = mergeScan([], [
        FoundHost('192.168.1.60', mac: 'B8:27:EB:00:00:60', ports: {22}),
        FoundHost('192.168.1.61', mac: 'B8:27:EB:00:00:60', ports: {80}),
      ], _t0);
      expect(r.all, hasLength(1));
      expect(r.all.single.ports, [22, 80]);
      expect(r.joined, hasLength(1));
    });

    test('known by address, then its MAC: still one device', () {
      final phone = mergeScan([], [FoundHost('192.168.1.40')], _t0);
      expect(phone.all.single.key, 'ip:192.168.1.40');
      final hub = mergeScan(phone.all, [
        FoundHost('192.168.1.40', mac: 'B8:27:EB:00:00:40'),
      ], _t1);
      expect(hub.all, hasLength(1));
      expect(hub.all.single.key, 'B8:27:EB:00:00:40');
      expect(hub.joined, isEmpty);
    });

    test('a phone with no MAC finds the device the hub saw there', () {
      final hub = mergeScan([], [
        FoundHost('192.168.1.40', mac: 'B8:27:EB:00:00:40'),
      ], _t0);
      final phone = mergeScan(hub.all, [FoundHost('192.168.1.40')], _t1);
      expect(phone.all, hasLength(1));
      expect(phone.joined, isEmpty);
      expect(phone.all.single.lastSeen, _t1);
    });

    test('names and ports are kept, this device is never new', () {
      final r = mergeScan([], [
        FoundHost(
          '192.168.1.30',
          names: {'dns': 'printer.lan', 'mdns': 'Office-Printer'},
          ports: {631, 9100},
        ),
        FoundHost('192.168.1.20', self: true),
      ], _t0);
      final printer = r.all.firstWhere((d) => d.address == '192.168.1.30');
      expect(printer.name, 'Office-Printer');
      expect(printer.ports, [631, 9100]);
      expect(r.joined.map((d) => d.address), ['192.168.1.30']);
    });

    test('what it remembers reads back', () {
      final d = SeenDevice(
        address: '192.168.1.5',
        mac: 'B8:27:EB:00:00:05',
        name: 'pi',
        names: {'mdns': 'pi'},
        ports: [22],
        firstSeen: _t0,
        lastSeen: _t1,
      );
      final back = SeenDevice.fromJson(jsonDecode(jsonEncode(d.toJson())))!;
      expect(back.key, d.key);
      expect(back.ports, [22]);
      expect(back.lastSeen, _t1);
      expect(SeenDevice.fromJson({'address': 3}), isNull);
    });
  });

  group('the scanner', () {
    test('finds devices by ping, by a refused knock and by ARP', () async {
      final net = FakeNet(
        hosts: {
          '192.168.1.1': FakeHost(mac: 'A0:B1:C2:D3:E4:F5', open: {80, 53}),
          // Drops pings, refuses connections.
          '192.168.1.40': FakeHost(pings: false, mdns: 'Study-PC'),
          // Answers nothing but ARP.
          '192.168.1.77': FakeHost(
            mac: 'B8:27:EB:00:00:77',
            pings: false,
            refuses: false,
          ),
        },
      );
      final report = await NetScanner(net)
          .scan(LocalNet('wlan0', InternetAddress('192.168.1.20'), 24));
      final by = {for (final h in report.hosts) h.address: h};
      expect(by.keys, [
        '192.168.1.1',
        '192.168.1.20',
        '192.168.1.40',
        '192.168.1.77',
      ]);
      expect(by['192.168.1.1']!.via, 'icmp');
      expect(by['192.168.1.1']!.ports, containsAll([53, 80]));
      expect(by['192.168.1.40']!.via, 'tcp');
      expect(by['192.168.1.40']!.name, 'Study-PC');
      expect(by['192.168.1.77']!.via, 'arp');
      expect(by['192.168.1.20']!.self, isTrue);
      expect(report.icmp, isTrue);
      expect(report.arp, isTrue);
      // The address the scan runs on is never knocked on.
      expect(net.connects.where((c) => c.$1 == '192.168.1.20'), isEmpty);
    });

    test('without ICMP or ARP (a phone) it knocks and says why', () async {
      final net = FakeNet(
        icmp: false,
        arp: false,
        hosts: {
          '192.168.1.9': FakeHost(open: {62078}),
        },
      );
      final report = await NetScanner(net).scan(
        LocalNet('wlan0', InternetAddress('192.168.1.20'), 24),
        ports: false,
      );
      expect(net.pinged, isEmpty);
      expect(report.hosts.map((h) => h.address), [
        '192.168.1.9',
        '192.168.1.20',
      ]);
      expect(report.arpBlocked, contains('Android'));
      expect(report.hosts.first.mac, isNull);
    });

    test('a pool never runs more than its width at once', () async {
      var running = 0;
      var most = 0;
      await pooled(List.generate(50, (i) => i), 5, (_) async {
        running++;
        if (running > most) most = running;
        await Future<void>.delayed(const Duration(milliseconds: 2));
        running--;
      }, gap: Duration.zero);
      expect(most, 5);
    });
  });

  group('speed test maths', () {
    test('percentile, median and jitter', () {
      expect(
        percentile([1, 2, 3, 4, 5, 6, 7, 8, 9, 10], 0.9),
        closeTo(9.1, 1e-9),
      );
      expect(median([5, 1, 3]), 3);
      expect(jitterOf([20, 22, 20, 24]), closeTo((2 + 2 + 4) / 3, 1e-9));
      expect(jitterOf([20]), 0);
      expect(percentile([], 0.5), 0);
      expect(mbpsOf(12500000, const Duration(seconds: 1)), 100);
    });

    test('a 100 down, 20 up link reads as that', () async {
      final server = FakeSpeedServer();
      final r = await SpeedTest(server).run();
      expect(r.downloadMbps, closeTo(100, 0.01));
      expect(r.uploadMbps, closeTo(20, 0.01));
      expect(r.latencyMs, 20);
      expect(r.jitterMs, closeTo(2, 0.01));
      expect(server.downloads.last, 25000000);
      expect(r.bytesDown, 3 * 100000 + 3 * 1000000 + 2 * 10000000 + 25000000);
    });

    test('a slow link is not kept busy with the big sizes', () async {
      // 1 Mbps: a 1 MB download takes 8 s, so the 10 MB one is skipped.
      final server = FakeSpeedServer(downMbps: 1, upMbps: 1);
      final r = await SpeedTest(server).run();
      expect(server.downloads, isNot(contains(10000000)));
      expect(server.uploads, isNot(contains(10000000)));
      expect(r.downloadMbps, closeTo(1, 0.01));
    });

    test('a result reads back from what is kept', () {
      final r = SpeedResult(
        at: _t0,
        server: defaultSpeedServer,
        latencyMs: 12.34,
        jitterMs: 1.06,
        downloadMbps: 512.25,
        uploadMbps: 40.04,
        bytesDown: 10,
        bytesUp: 5,
      );
      final back = SpeedResult.fromJson(jsonDecode(jsonEncode(r.toJson())))!;
      expect(back.downloadMbps, 512.3);
      expect(back.latencyMs, 12.3);
      expect(back.at, _t0);
    });

    test('the real client against a loopback server', () async {
      // A test-only server on loopback, for the HTTP side of the client.
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final seen = <String>[];
      server.listen((req) async {
        seen.add('${req.method} ${req.uri}');
        if (req.uri.path == '/__down') {
          final n = int.parse(req.uri.queryParameters['bytes']!);
          req.response.add(List.filled(n, 0));
        } else {
          await req.drain<void>();
        }
        await req.response.close();
      });
      addTearDown(() => server.close(force: true));
      final client = HttpSpeedServer('http://127.0.0.1:${server.port}');
      final ping = await client.ping();
      expect(ping, greaterThan(Duration.zero));
      final down = await client.download(50000);
      expect(down.bytes, 50000);
      final up = await client.upload(20000);
      expect(up.bytes, 20000);
      await client.close();
      expect(seen, [
        'GET /__down?bytes=0',
        'GET /__down?bytes=50000',
        'POST /__up',
      ]);
    });
  });

  group('Wi-Fi channels', () {
    test('channels and frequencies', () {
      expect(channelOfFrequency(2412), 1);
      expect(channelOfFrequency(2437), 6);
      expect(channelOfFrequency(2484), 14);
      expect(channelOfFrequency(5180), 36);
      expect(channelOfFrequency(5745), 149);
      expect(channelOfFrequency(5975), 5);
      expect(frequencyOfChannel(11), 2462);
      expect(percentToDbm(100), -50);
      expect(percentToDbm(0), -100);
    });

    test('overlap on 2.4 GHz spreads four channels each side', () {
      expect(overlapOf(WifiBand.ghz24, 1, 1), 1);
      expect(overlapOf(WifiBand.ghz24, 1, 6), 0);
      expect(overlapOf(WifiBand.ghz24, 1, 3), closeTo(0.6, 1e-9));
      expect(overlapOf(WifiBand.ghz5, 36, 40), 0.5);
      expect(overlapOf(WifiBand.ghz5, 36, 149), 0);
    });

    WifiNetwork n(
      String ssid,
      int channel,
      int signal, {
      bool current = false,
    }) => WifiNetwork(
      ssid: ssid,
      channel: channel,
      frequency: frequencyOfChannel(channel),
      signal: signal,
      current: current,
    );

    test('suggests the least busy channel, leaving out your own', () {
      final advice = adviseChannels([
        n('Home', 6, -45, current: true),
        n('Next door', 6, -60),
        n('Flat 2', 6, -70),
        n('Cafe', 1, -55),
        n('Far away', 11, -88),
        n('Home', 36, -50),
        n('Office', 36, -60),
      ]);
      final g24 = advice.firstWhere((a) => a.band == WifiBand.ghz24);
      expect(g24.channel, 11);
      expect(g24.counts, {1: 1, 6: 3, 11: 1});
      expect(g24.words, 'Channel 11 is the quietest: 1 other network near it.');
      final g5 = advice.firstWhere((a) => a.band == WifiBand.ghz5);
      expect(g5.channel, 44);
      expect(g5.words, contains('free'));
    });

    test('says when your network is already on the quietest', () {
      final advice = adviseChannels([
        n('Home', 1, -40, current: true),
        n('Next door', 6, -50),
        n('Other', 11, -50),
      ]);
      expect(advice.single.channel, 1);
      expect(advice.single.words, contains('already on channel 1'));
    });

    test('a network the phone passes in', () {
      final w = WifiNetwork.fromJson({
        'ssid': 'Home',
        'bssid': 'aa:bb:cc:dd:ee:ff',
        'frequency': 5180,
        'level': -61,
      })!;
      expect(w.channel, 36);
      expect(w.band, WifiBand.ghz5);
      expect(w.toJson()['signalWords'], 'Good');
      expect(WifiNetwork.fromJson({'ssid': 'x', 'frequency': 900}), isNull);
    });

    test('reads the macOS scan, where neighbours have no signal', () {
      final json = jsonEncode({
        'SPAirPortDataType': [
          {
            'spairport_airport_interfaces': [
              {
                '_name': 'en0',
                'spairport_current_network_information': {
                  '_name': 'Home',
                  'spairport_network_channel': '124 (5GHz, 20MHz)',
                  'spairport_signal_noise': '-59 dBm / -95 dBm',
                },
                'spairport_airport_other_local_wireless_networks': [
                  {
                    '_name': 'Cafe',
                    'spairport_network_channel': '6 (2GHz, 20MHz)',
                  },
                  {
                    '_name': 'Six',
                    'spairport_network_channel': '37 (6GHz, 160MHz)',
                  },
                ],
              },
            ],
          },
        ],
      });
      final list = parseMacWifi(json);
      expect(list, hasLength(3));
      expect(list[0].current, isTrue);
      expect(list[0].signal, -59);
      expect(list[1].channel, 6);
      expect(list[1].signal, isNull);
      expect(list[2].band, WifiBand.ghz6);
      expect(parseMacWifi('not json'), isEmpty);
    });

    test('reads nmcli and netsh', () {
      final linux = parseNmcliWifi(
        r'Home:AA\:BB\:CC\:DD\:EE\:FF:6:2437 MHz:80:*'
        '\n'
        r'Cafe:11\:22\:33\:44\:55\:66:36:5180 MHz:40: '
        '\n',
      );
      expect(linux[0].bssid, 'AA:BB:CC:DD:EE:FF');
      expect(linux[0].current, isTrue);
      expect(linux[0].signal, -60);
      expect(linux[1].channel, 36);
      final windows = parseNetshWifi('''
SSID 1 : Home
    Network type            : Infrastructure
    BSSID 1                 : aa:bb:cc:dd:ee:ff
         Signal             : 90%
         Radio type         : 802.11ax
         Channel            : 11
         Channel Utilization: 12 (4 %)
SSID 2 : Cafe
    BSSID 1                 : 11:22:33:44:55:66
         Signal             : 30%
         Channel            : 149
''');
      expect(windows.map((w) => (w.ssid, w.channel, w.signal)), [
        ('Home', 11, -55),
        ('Cafe', 149, -85),
      ]);
    });
  });
}
