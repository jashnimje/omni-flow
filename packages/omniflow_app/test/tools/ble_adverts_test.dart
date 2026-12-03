import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:omniflow_app/tools/ble/adverts.dart';

Uint8List _hex(String s) {
  final c = s.replaceAll(' ', '');
  return Uint8List.fromList([
    for (var i = 0; i < c.length; i += 2)
      int.parse(c.substring(i, i + 2), radix: 16),
  ]);
}

/// Captured from real beacons, payloads after the company id or the
/// service UUID, as the plugin gives them.
final _iBeacon = BleAdvert(
  id: 'aa:bb',
  rssi: -59,
  manufacturer: {
    // 02 15, the UUID, major 1, minor 2, -59 dBm at 1 m.
    0x004C: _hex('0215 E2C56DB5DFFB48D2B060D0F5A71096E0 0001 0002 C5'),
  },
);

final _eddystone = uuid16(0xFEAA);

void main() {
  test('an iBeacon gives its UUID, major, minor and power', () {
    final b = iBeaconOf(_iBeacon)!;
    expect(b.uuid, 'E2C56DB5-DFFB-48D2-B060-D0F5A71096E0');
    expect(b.major, 1);
    expect(b.minor, 2);
    expect(b.txPower, -59);
    final fields = decodeAdvert(_iBeacon);
    expect(fields.first, (label: 'Beacon', value: 'iBeacon'));
    expect(fields, contains((label: 'About', value: '1.0 m away')));
    // The raw Apple bytes are not listed again once decoded.
    expect(fields.where((f) => f.label == 'Apple'), isEmpty);
  });

  test('other Apple adverts are not an iBeacon', () {
    final a = BleAdvert(id: 'x', manufacturer: {0x004C: _hex('1005 0B18 1C')});
    expect(iBeaconOf(a), isNull);
    expect(decodeAdvert(a), [(label: 'Apple', value: '10 05 0B 18 1C')]);
  });

  test('an Eddystone UID', () {
    final a = BleAdvert(
      id: 'x',
      serviceData: {
        _eddystone: _hex('00 EE 8B0C77C1BE66C3B4C3B1 000000000001 0000'),
      },
    );
    final uid = eddystoneOf(a)! as EddystoneUid;
    expect(uid.txPower, -18);
    expect(uid.namespace, '8B0C77C1BE66C3B4C3B1');
    expect(uid.instance, '000000000001');
    expect(decodeAdvert(a).first, (label: 'Beacon', value: 'Eddystone UID'));
  });

  test('an Eddystone URL with its scheme and expansions', () {
    final a = BleAdvert(
      id: 'x',
      // https://, "goo", .com, "/abc"
      serviceData: {_eddystone: _hex('10 F4 03 676F6F 07 2F616263')},
    );
    expect((eddystoneOf(a)! as EddystoneUrl).url, 'https://goo.com/abc');
    final b = BleAdvert(
      id: 'x',
      serviceData: {_eddystone: _hex('10 F4 01 6578616D706C65 00')},
    );
    expect((eddystoneOf(b)! as EddystoneUrl).url, 'https://www.example.com/');
  });

  test('Eddystone readings: battery, temperature and counts', () {
    final a = BleAdvert(
      id: 'x',
      // version 0, 3000 mV, 23.5 C, 1000 adverts, 360 s.
      serviceData: {_eddystone: _hex('20 00 0BB8 1780 000003E8 00000E10')},
    );
    final tlm = eddystoneOf(a)! as EddystoneTlm;
    expect(tlm.batteryMv, 3000);
    expect(tlm.temperature, 23.5);
    expect(tlm.adverts, 1000);
    expect(tlm.uptime, const Duration(seconds: 360));
    final none = BleAdvert(
      id: 'x',
      serviceData: {_eddystone: _hex('20 00 0000 8000 00000001 00000001')},
    );
    expect((eddystoneOf(none)! as EddystoneTlm).temperature, isNull);
    expect(
      decodeAdvert(none),
      containsAll([
        (label: 'Battery', value: 'Not reported'),
        (label: 'Temperature', value: 'Not reported'),
      ]),
    );
  });

  test('services are named, the UART service too, others by number', () {
    expect(serviceName(uuid16(0x180F)), 'Battery');
    expect(serviceName(nordicUartService), 'Serial over BLE (UART)');
    expect(serviceName(uuid16(0x1234)), '0x1234');
    expect(
      serviceName('12345678-1234-1234-1234-123456789abc'),
      '12345678-1234-1234-1234-123456789abc',
    );
    expect(shortUuid('180f'), 0x180F);
    final board = BleAdvert(id: 'x', services: [nordicUartService]);
    expect(board.hasUart, isTrue);
  });

  test('a maker the table does not know is shown by its number', () {
    final a = BleAdvert(id: 'x', manufacturer: {0x1234: _hex('0102')});
    expect(decodeAdvert(a), [(label: 'Company 0x1234', value: '01 02')]);
    final esp = BleAdvert(id: 'x', manufacturer: {0x02E5: Uint8List(0)});
    expect(decodeAdvert(esp), [(label: 'Espressif', value: 'No data')]);
  });

  test('cut-off beacons decode to nothing rather than fail', () {
    expect(
      iBeaconOf(BleAdvert(id: 'x', manufacturer: {0x004C: _hex('0215 E2C5')})),
      isNull,
    );
    expect(
      eddystoneOf(BleAdvert(id: 'x', serviceData: {_eddystone: _hex('00 EE')})),
      isNull,
    );
  });

  test('signal words and distance', () {
    expect(signalWords(-50), 'Strong');
    expect(signalWords(-70), 'Good');
    expect(signalWords(-85), 'Weak');
    expect(signalWords(-95), 'Very weak');
    expect(signalWords(null), 'Unknown');
    expect(distanceMetres(-79, -59), closeTo(10, 0.01));
    expect(distanceMetres(null, -59), isNull);
  });
}
