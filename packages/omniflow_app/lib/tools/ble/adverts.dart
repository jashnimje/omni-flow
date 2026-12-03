import 'dart:math';
import 'dart:typed_data';

/// What one BLE advertisement carried, as the scanner shows it.
class BleAdvert {
  const BleAdvert({
    required this.id,
    this.name,
    this.rssi,
    this.connectable,
    this.services = const [],
    this.manufacturer = const {},
    this.serviceData = const {},
  });

  final String id;
  final String? name;
  final int? rssi;
  final bool? connectable;

  /// Service UUIDs in full lower-case 128-bit form.
  final List<String> services;

  /// Manufacturer data by Bluetooth company id.
  final Map<int, Uint8List> manufacturer;

  /// Service data by full lower-case 128-bit service UUID.
  final Map<String, Uint8List> serviceData;

  bool get hasUart => services.contains(nordicUartService);
}

/// The full 128-bit form of a 16-bit Bluetooth UUID.
String uuid16(int short) =>
    '0000${short.toRadixString(16).padLeft(4, '0')}-0000-1000-8000-00805f9b34fb';

/// The 16-bit part of [uuid] when it is a standard Bluetooth UUID.
int? shortUuid(String uuid) {
  final u = uuid.toLowerCase();
  if (u.length == 4) return int.tryParse(u, radix: 16);
  if (u.length != 36 || !u.endsWith('-0000-1000-8000-00805f9b34fb')) {
    return null;
  }
  if (!u.startsWith('0000')) return null;
  return int.tryParse(u.substring(4, 8), radix: 16);
}

/// The serial-over-BLE service many boards offer, its write and its notify
/// characteristic.
const nordicUartService = '6e400001-b5a3-f393-e0a9-e50e24dcca9e';
const nordicUartRx = '6e400002-b5a3-f393-e0a9-e50e24dcca9e';
const nordicUartTx = '6e400003-b5a3-f393-e0a9-e50e24dcca9e';

final _eddystone = uuid16(0xFEAA);

/// The services the scanner names, by 16-bit UUID.
const serviceNames = {
  0x1800: 'Generic access',
  0x1801: 'Generic attribute',
  0x180A: 'Device information',
  0x180F: 'Battery',
  0x1809: 'Health thermometer',
  0x180D: 'Heart rate',
  0x1812: 'Keyboard or mouse',
  0x181A: 'Environmental sensing',
  0x181C: 'User data',
  0x1816: 'Cycling speed and cadence',
  0x1819: 'Location and navigation',
  0x181D: 'Weight scale',
  0xFEAA: 'Eddystone beacon',
  0xFE9F: 'Phone nearby service',
  0xFD6F: 'Exposure notification',
};

/// The makers the scanner names, by Bluetooth company id.
const companyNames = {
  0x0006: 'Microsoft',
  0x004C: 'Apple',
  0x0059: 'Nordic Semiconductor',
  0x0075: 'Samsung',
  0x00E0: 'Google',
  0x0131: 'Cypress Semiconductor',
  0x02E5: 'Espressif',
  0x038F: 'Xiaomi',
  0x0499: 'Ruuvi Innovations',
  0x0822: 'Adafruit',
};

/// The name a person reads for a service UUID.
String serviceName(String uuid) {
  if (uuid.toLowerCase() == nordicUartService) return 'Serial over BLE (UART)';
  final short = shortUuid(uuid);
  if (short == null) return uuid;
  return serviceNames[short] ??
      '0x${short.toRadixString(16).padLeft(4, '0').toUpperCase()}';
}

/// One decoded line of an advertisement: what it is and its value.
typedef AdvertField = ({String label, String value});

/// An iBeacon: the UUID, major and minor that name it and its power at 1 m.
typedef IBeacon = ({String uuid, int major, int minor, int txPower});

/// The iBeacon in [advert]'s manufacturer data, if any.
IBeacon? iBeaconOf(BleAdvert advert) {
  final p = advert.manufacturer[0x004C];
  if (p == null || p.length < 23 || p[0] != 0x02 || p[1] != 0x15) return null;
  final b = ByteData.sublistView(p);
  return (
    uuid: _uuidOf(p.sublist(2, 18)),
    major: b.getUint16(18),
    minor: b.getUint16(20),
    txPower: b.getInt8(22),
  );
}

/// An Eddystone frame: UID, URL or TLM.
sealed class Eddystone {
  const Eddystone();
}

class EddystoneUid extends Eddystone {
  const EddystoneUid(this.txPower, this.namespace, this.instance);
  final int txPower;
  final String namespace;
  final String instance;
}

class EddystoneUrl extends Eddystone {
  const EddystoneUrl(this.txPower, this.url);
  final int txPower;
  final String url;
}

class EddystoneTlm extends Eddystone {
  const EddystoneTlm({
    required this.batteryMv,
    required this.temperature,
    required this.adverts,
    required this.uptime,
  });

  /// 0 when the beacon has no battery reading.
  final int batteryMv;

  /// Degrees C, null when the beacon has no thermometer.
  final double? temperature;
  final int adverts;
  final Duration uptime;
}

const _schemes = ['http://www.', 'https://www.', 'http://', 'https://'];
const _expansions = [
  '.com/',
  '.org/',
  '.edu/',
  '.net/',
  '.info/',
  '.biz/',
  '.gov/',
  '.com',
  '.org',
  '.edu',
  '.net',
  '.info',
  '.biz',
  '.gov',
];

/// The Eddystone frame in [advert]'s service data, if any.
Eddystone? eddystoneOf(BleAdvert advert) {
  final d = advert.serviceData[_eddystone];
  if (d == null || d.isEmpty) return null;
  final b = ByteData.sublistView(d);
  switch (d[0]) {
    case 0x00 when d.length >= 18:
      return EddystoneUid(
        b.getInt8(1),
        _hexOf(d.sublist(2, 12)),
        _hexOf(d.sublist(12, 18)),
      );
    case 0x10 when d.length >= 3 && d[2] < _schemes.length:
      final url = StringBuffer(_schemes[d[2]]);
      for (final c in d.sublist(3)) {
        url.write(
          c < _expansions.length ? _expansions[c] : String.fromCharCode(c),
        );
      }
      return EddystoneUrl(b.getInt8(1), url.toString());
    case 0x20 when d.length >= 14 && d[1] == 0x00:
      final raw = b.getInt16(4);
      return EddystoneTlm(
        batteryMv: b.getUint16(2),
        temperature: raw == -0x8000 ? null : raw / 256,
        adverts: b.getUint32(6),
        uptime: Duration(milliseconds: b.getUint32(10) * 100),
      );
  }
  return null;
}

/// About how far away a beacon is, in metres, from its power at 1 m and
/// the signal heard, on the open-air model. Walls make it read further.
double? distanceMetres(int? rssi, int txPower) {
  if (rssi == null || rssi == 0) return null;
  return pow(10, (txPower - rssi) / 20).toDouble();
}

/// Every line the scanner shows for [advert], most telling first.
List<AdvertField> decodeAdvert(BleAdvert advert) {
  final out = <AdvertField>[];
  if (iBeaconOf(advert) case final ib?) {
    out
      ..add((label: 'Beacon', value: 'iBeacon'))
      ..add((label: 'UUID', value: ib.uuid))
      ..add((label: 'Major and minor', value: '${ib.major}, ${ib.minor}'))
      ..add((label: 'Power at 1 m', value: '${ib.txPower} dBm'));
    if (distanceMetres(advert.rssi, ib.txPower) case final d?) {
      out.add((label: 'About', value: '${d.toStringAsFixed(1)} m away'));
    }
  }
  switch (eddystoneOf(advert)) {
    case EddystoneUid(:final namespace, :final instance, :final txPower):
      out
        ..add((label: 'Beacon', value: 'Eddystone UID'))
        ..add((label: 'Namespace', value: namespace))
        ..add((label: 'Instance', value: instance))
        ..add((label: 'Power at 0 m', value: '$txPower dBm'));
    case EddystoneUrl(:final url):
      out
        ..add((label: 'Beacon', value: 'Eddystone URL'))
        ..add((label: 'Link', value: url));
    case EddystoneTlm(:final batteryMv, :final temperature, :final adverts):
      out
        ..add((label: 'Beacon', value: 'Eddystone readings'))
        ..add((
          label: 'Battery',
          value: batteryMv == 0 ? 'Not reported' : '$batteryMv mV',
        ))
        ..add((
          label: 'Temperature',
          value: temperature == null
              ? 'Not reported'
              : '${temperature.toStringAsFixed(1)} °C',
        ))
        ..add((label: 'Adverts sent', value: '$adverts'));
    case null:
      break;
  }
  for (final s in advert.services) {
    out.add((label: 'Service', value: serviceName(s)));
  }
  for (final MapEntry(key: id, value: data) in advert.manufacturer.entries) {
    if (id == 0x004C && iBeaconOf(advert) != null) continue;
    final maker =
        companyNames[id] ??
        'Company 0x${id.toRadixString(16).padLeft(4, '0').toUpperCase()}';
    out.add((
      label: maker,
      value: data.isEmpty ? 'No data' : _hexOf(data, ' '),
    ));
  }
  for (final MapEntry(key: uuid, value: data) in advert.serviceData.entries) {
    if (uuid == _eddystone && eddystoneOf(advert) != null) continue;
    out.add((label: '${serviceName(uuid)} data', value: _hexOf(data, ' ')));
  }
  return out;
}

String _hexOf(List<int> bytes, [String join = '']) =>
    [for (final b in bytes) b.toRadixString(16).padLeft(2, '0').toUpperCase()]
        .join(join);

String _uuidOf(List<int> b) {
  final h = _hexOf(b);
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}

/// "Strong", "Good", "Weak" or "Very weak" for a signal in dBm.
String signalWords(int? rssi) {
  if (rssi == null) return 'Unknown';
  if (rssi >= -60) return 'Strong';
  if (rssi >= -75) return 'Good';
  if (rssi >= -90) return 'Weak';
  return 'Very weak';
}
