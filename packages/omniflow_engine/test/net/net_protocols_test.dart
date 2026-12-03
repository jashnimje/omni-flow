import 'dart:io';
import 'dart:typed_data';

import 'package:omniflow_engine/src/net/net_protocols.dart';
import 'package:omniflow_engine/src/net/oui.dart';
import 'package:test/test.dart';

/// A DNS name as a reply writes it, labels and a zero.
List<int> _name(String name) => [
  for (final l in name.split('.')) ...[l.length, ...l.codeUnits],
  0,
];

void main() {
  group('MAC addresses and makers', () {
    test('reads every way a MAC is written', () {
      expect(normalizeMac('a0:b1:c2:d3:e4:f5'), 'A0:B1:C2:D3:E4:F5');
      expect(normalizeMac('A0-B1-C2-D3-E4-F5'), 'A0:B1:C2:D3:E4:F5');
      expect(normalizeMac('0:1a:2:d3:e4:f5'), '00:1A:02:D3:E4:F5');
      expect(normalizeMac('a0b1c2d3e4f5'), 'A0:B1:C2:D3:E4:F5');
      expect(normalizeMac('00:00:00:00:00:00'), isNull);
      expect(normalizeMac('ff:ff:ff:ff:ff:ff'), isNull);
      expect(normalizeMac('a0:b1:c2'), isNull);
      expect(normalizeMac('not a mac'), isNull);
    });

    test('a private address names no maker', () {
      expect(isPrivateMac('DA:A1:19:00:00:01'), isTrue);
      expect(isPrivateMac('B8:27:EB:00:00:01'), isFalse);
      final t = OuiTable.parse('B827EB\tRaspberry Pi Foundation\n');
      expect(t.makerOf('DA:27:EB:00:00:01'), isNull);
    });

    test('the shipped list names well known makers', () {
      final t = OuiTable.builtIn;
      expect(t.length, greaterThan(30000));
      expect(t.makerOf('B8:27:EB:12:34:56'), 'Raspberry Pi Foundation');
      expect(t.makerOf('f0-d1-a9-00-00-01'), 'Apple');
      expect(t.makerOf('00:1A:11:00:00:01'), 'Google');
      // A prefix nobody was given.
      expect(t.makerOf('02:00:00:00:00:01'), isNull);
    });

    test('a table line that is not a prefix is skipped', () {
      final t = OuiTable.parse('B827EB\tPi\nnonsense\n12345\tShort\n');
      expect(t.length, 1);
    });
  });

  group('subnets', () {
    test('a /24 has 254 hosts', () {
      final hosts = subnetHosts(InternetAddress('192.168.1.20'), 24);
      expect(hosts, hasLength(254));
      expect(hosts.first.address, '192.168.1.1');
      expect(hosts.last.address, '192.168.1.254');
    });

    test('a /23 starts at its even network', () {
      final hosts = subnetHosts(InternetAddress('10.10.149.223'), 23);
      expect(hosts, hasLength(510));
      expect(hosts.first.address, '10.10.148.1');
    });

    test('no scan wider than a /22', () {
      expect(
        () => subnetHosts(InternetAddress('10.0.0.1'), 16),
        throwsRangeError,
      );
      expect(scanPrefixOf(16), 24);
      expect(scanPrefixOf(23), 23);
      expect(scanPrefixOf(null), 24);
    });

    test('reads the mask from ifconfig and ip', () {
      expect(
        parseIfconfigPrefixes(
          'en0: flags=8863\n\tinet 10.10.149.223 netmask 0xfffffe00 '
          'broadcast 10.10.149.255\n\tinet 127.0.0.1 netmask 0xff000000\n',
        ),
        {'10.10.149.223': 23, '127.0.0.1': 8},
      );
      expect(
        parseIpAddrPrefixes(
          '2: wlan0    inet 192.168.1.20/24 brd 192.168.1.255 scope global\n',
        ),
        {'192.168.1.20': 24},
      );
    });

    test('addresses sort as numbers', () {
      final list = ['192.168.1.10', '192.168.1.9', '192.168.1.100'];
      list.sort(compareIpv4);
      expect(list, ['192.168.1.9', '192.168.1.10', '192.168.1.100']);
    });
  });

  group('ARP tables', () {
    test('Linux keeps complete entries only', () {
      const text =
          'IP address       HW type     Flags       HW address            Mask     Device\n'
          '192.168.1.1      0x1         0x2         a0:b1:c2:d3:e4:f5     *        wlan0\n'
          '192.168.1.30     0x1         0x0         00:00:00:00:00:00     *        wlan0\n'
          '192.168.1.40     0x1         0x2         b8:27:eb:00:00:40     *        wlan0\n';
      expect(parseProcArp(text), {
        '192.168.1.1': 'A0:B1:C2:D3:E4:F5',
        '192.168.1.40': 'B8:27:EB:00:00:40',
      });
    });

    test('macOS skips incomplete and broadcast entries', () {
      const text =
          '? (192.168.1.1) at a0:b1:c2:d3:e4:f5 on en0 ifscope [ethernet]\n'
          '? (192.168.1.7) at (incomplete) on en0 ifscope [ethernet]\n'
          '? (192.168.1.40) at 0:1a:11:0:0:40 on en0 ifscope [ethernet]\n'
          '? (192.168.1.255) at ff:ff:ff:ff:ff:ff on en0 ifscope [ethernet]\n'
          '? (224.0.0.251) at 1:0:5e:0:0:fb on en0 ifscope permanent\n';
      expect(parseBsdArp(text), {
        '192.168.1.1': 'A0:B1:C2:D3:E4:F5',
        '192.168.1.40': '00:1A:11:00:00:40',
      });
    });

    test('Windows', () {
      const text =
          'Interface: 192.168.1.20 --- 0x7\n'
          '  Internet Address      Physical Address      Type\n'
          '  192.168.1.1           a0-b1-c2-d3-e4-f5     dynamic\n'
          '  192.168.1.255         ff-ff-ff-ff-ff-ff     static\n';
      expect(parseWindowsArp(text), {'192.168.1.1': 'A0:B1:C2:D3:E4:F5'});
    });
  });

  test('ping times from each system', () {
    expect(
      parsePingMs('64 bytes from 192.168.1.1: icmp_seq=0 ttl=64 time=1.23 ms'),
      1.23,
    );
    expect(parsePingMs('Reply from 192.168.1.1: bytes=32 time=4ms TTL=64'), 4);
    expect(
      parsePingMs('Reply from 192.168.1.1: bytes=32 time<1ms TTL=64'),
      0.5,
    );
    expect(parsePingMs('Request timed out.'), isNull);
  });

  group('names', () {
    test('the mDNS question asks the reverse name', () {
      final q = mdnsReverseQuery(InternetAddress('192.168.1.40'));
      expect(q.sublist(4, 6), [0, 1]);
      expect(String.fromCharCodes(q.sublist(12)), contains('in-addr'));
      expect(
        reverseName(InternetAddress('192.168.1.40')),
        '40.1.168.192.in-addr.arpa',
      );
    });

    test('reads the name from an mDNS reply, with a pointer', () {
      final question = _name('40.1.168.192.in-addr.arpa');
      final reply = Uint8List.fromList([
        0x4f, 0x46, 0x84, 0x00, 0, 1, 0, 1, 0, 0, 0, 0, //
        ...question, 0, 12, 0, 1,
        // The answer's name points back at the question.
        0xC0, 12, 0, 12, 0x80, 1, 0, 0, 0, 120,
        ...[0, _name('Living-Room.local').length],
        ..._name('Living-Room.local'),
      ]);
      expect(parseMdnsReverseReply(reply), 'Living-Room');
    });

    test('an mDNS reply with no answer names nothing', () {
      final reply = Uint8List.fromList([0, 0, 0x84, 0, 0, 0, 0, 0, 0, 0, 0, 0]);
      expect(parseMdnsReverseReply(reply), isNull);
      expect(parseMdnsReverseReply(Uint8List(3)), isNull);
    });

    test('the NetBIOS question is a node status for *', () {
      final q = netbiosStatusQuery();
      expect(q.length, 50);
      expect(q[12], 32);
      // '*' is 0x2A: 'C' 'K'.
      expect(String.fromCharCodes(q.sublist(13, 15)), 'CK');
      expect(q.sublist(46), [0, 0x21, 0, 1]);
    });

    test('reads the computer name from a NetBIOS reply', () {
      List<int> entry(String name, int suffix, {bool group = false}) => [
        ...name.padRight(15).codeUnits,
        suffix,
        group ? 0x84 : 0x04,
        0,
      ];
      final q = netbiosStatusQuery();
      final reply = Uint8List.fromList([
        0x4f, 0x46, 0x84, 0, 0, 0, 0, 1, 0, 0, 0, 0, //
        ...q.sublist(12, 46),
        0, 0x21, 0, 1, 0, 0, 0, 0, 0, 0x41,
        3,
        ...entry('WORKGROUP', 0, group: true),
        ...entry('STUDY-PC', 0x20),
        ...entry('STUDY-PC', 0),
      ]);
      expect(parseNetbiosStatusReply(reply), 'STUDY-PC');
    });

    test('a damaged NetBIOS reply names nothing', () {
      expect(parseNetbiosStatusReply(Uint8List(20)), isNull);
    });
  });

  test('every common port says what it is for', () {
    expect(serviceOfPort(22), 'Remote login (SSH)');
    expect(serviceOfPort(62078), 'iPhone or iPad');
    expect(serviceOfPort(4), isNull);
    expect(commonPorts.length, lessThanOrEqualTo(24));
  });
}
