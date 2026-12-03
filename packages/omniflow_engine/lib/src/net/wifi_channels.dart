import 'dart:convert';
import 'dart:math' as math;

/// One Wi-Fi network in reach.
class WifiNetwork {
  const WifiNetwork({
    required this.ssid,
    required this.channel,
    this.bssid,
    this.frequency,
    this.signal,
    this.width,
    this.current = false,
  });

  /// A network as the phone passes it in: `{ssid, bssid?, frequency (MHz),
  /// level (dBm), channel?, width?, current?}`. Null when no channel can be
  /// told from it.
  static WifiNetwork? fromJson(Map<Object?, Object?> j) {
    final frequency = (j['frequency'] as num?)?.toInt();
    final channel =
        (j['channel'] as num?)?.toInt() ??
        (frequency == null ? null : channelOfFrequency(frequency));
    if (channel == null) return null;
    final level = j['level'] ?? j['signal'];
    return WifiNetwork(
      ssid: '${j['ssid'] ?? ''}',
      bssid: j['bssid'] as String?,
      channel: channel,
      frequency: frequency ?? frequencyOfChannel(channel),
      signal: level is num ? level.round() : null,
      width: (j['width'] as num?)?.toInt(),
      current: j['current'] == true,
    );
  }

  final String ssid;
  final String? bssid;
  final int channel;

  /// Its centre frequency in MHz.
  final int? frequency;

  /// Its strength here in dBm, or null when the scan did not say.
  final int? signal;

  /// Its channel width in MHz.
  final int? width;

  /// Whether this is the network the computer or phone is on.
  final bool current;

  WifiBand get band => bandOfChannel(channel, frequency);

  Map<String, Object?> toJson() => {
    'ssid': ssid,
    'bssid': ?bssid,
    'channel': channel,
    'band': band.label,
    'frequency': ?frequency,
    'signal': ?signal,
    'signalWords': signalWords(signal),
    'width': ?width,
    if (current) 'current': true,
  };
}

/// What a scan found, or why there is none here.
class WifiScanResult {
  const WifiScanResult(this.networks) : unsupported = null;

  const WifiScanResult.unsupported(String this.unsupported)
    : networks = const [];

  final List<WifiNetwork> networks;
  final String? unsupported;
}

enum WifiBand {
  ghz24('2.4 GHz'),
  ghz5('5 GHz'),
  ghz6('6 GHz');

  const WifiBand(this.label);

  final String label;
}

/// The 2.4 GHz channel or 5 and 6 GHz channel number at [mhz].
int? channelOfFrequency(int mhz) {
  if (mhz == 2484) return 14;
  if (mhz >= 2412 && mhz <= 2472) return (mhz - 2407) ~/ 5;
  if (mhz >= 5160 && mhz <= 5885) return (mhz - 5000) ~/ 5;
  if (mhz >= 5955 && mhz <= 7115) return (mhz - 5950) ~/ 5;
  return null;
}

int? frequencyOfChannel(int channel) {
  if (channel == 14) return 2484;
  if (channel >= 1 && channel <= 13) return 2407 + channel * 5;
  if (channel >= 32 && channel <= 177) return 5000 + channel * 5;
  return null;
}

WifiBand bandOfChannel(int channel, [int? frequency]) {
  if (frequency != null && frequency >= 5925) return WifiBand.ghz6;
  if (channel <= 14) return WifiBand.ghz24;
  return WifiBand.ghz5;
}

/// A signal in words, as a person reads bars.
String signalWords(int? dbm) => switch (dbm) {
  null => 'Signal not given',
  >= -55 => 'Strong',
  >= -67 => 'Good',
  >= -78 => 'Weak',
  _ => 'Very weak',
};

/// The channels a router is best set to in each band: on 2.4 GHz the three
/// that do not overlap, on 5 GHz the common ones that need no radar check.
const quietChannelChoices = {
  WifiBand.ghz24: [1, 6, 11],
  WifiBand.ghz5: [36, 40, 44, 48, 149, 153, 157, 161, 165],
};

/// How much a network on [other] gets in the way of [channel], 0 to 1.
/// On 2.4 GHz a 20 MHz network spreads over its neighbours four channels
/// each side, so channels 1 and 6 do not overlap and 1 and 3 overlap a lot.
/// On 5 GHz only the same channel, and half for a bonded neighbour.
double overlapOf(WifiBand band, int channel, int other) {
  final apart = (channel - other).abs();
  if (band == WifiBand.ghz24) return math.max(0, 1 - apart / 5);
  if (apart == 0) return 1;
  return apart == 4 ? 0.5 : 0;
}

/// How much a network at [dbm] counts, 0.1 to 1: one at -50 dBm or
/// stronger counts fully, one near -100 dBm hardly at all. A network the
/// scan gave no signal for (macOS leaves it out) counts as half.
double loudnessOf(int? dbm) =>
    dbm == null ? 0.5 : ((dbm + 100) / 50).clamp(0.1, 1.0).toDouble();

/// One band's channels and the quietest one to move to.
class ChannelAdvice {
  const ChannelAdvice({
    required this.band,
    required this.counts,
    required this.channel,
    required this.busy,
    required this.words,
  });

  final WifiBand band;

  /// Networks per channel.
  final Map<int, int> counts;

  /// The suggested channel.
  final int channel;

  /// How busy each choice is, lowest best.
  final Map<int, double> busy;

  final String words;

  Map<String, Object?> toJson() => {
    'band': band.label,
    'channels': {for (final e in counts.entries) '${e.key}': e.value},
    'suggestion': channel,
    'busy': {
      for (final e in busy.entries)
        '${e.key}': double.parse(e.value.toStringAsFixed(3)),
    },
    'words': words,
  };
}

/// The quietest channel in each band that has a network in [networks],
/// leaving out the user's own network (the current one and those sharing
/// its name), since moving is what the advice is for.
List<ChannelAdvice> adviseChannels(List<WifiNetwork> networks) {
  final ownNames = {
    for (final n in networks)
      if (n.current && n.ssid.isNotEmpty) n.ssid,
  };
  bool own(WifiNetwork n) => n.current || ownNames.contains(n.ssid);
  final out = <ChannelAdvice>[];
  for (final band in [WifiBand.ghz24, WifiBand.ghz5]) {
    final inBand = [
      for (final n in networks)
        if (n.band == band) n,
    ];
    if (inBand.isEmpty) continue;
    final others = [
      for (final n in inBand)
        if (!own(n)) n,
    ];
    final counts = <int, int>{};
    for (final n in inBand) {
      counts[n.channel] = (counts[n.channel] ?? 0) + 1;
    }
    final choices = quietChannelChoices[band]!;
    final busy = {
      for (final c in choices)
        c: others.fold<double>(
          0,
          (sum, n) =>
              sum + overlapOf(band, c, n.channel) * loudnessOf(n.signal),
        ),
    };
    var best = choices.first;
    for (final c in choices) {
      if (busy[c]! < busy[best]! - 1e-9) best = c;
    }
    final near = others
        .where((n) => overlapOf(band, best, n.channel) > 0)
        .length;
    final mine = inBand.where(own).map((n) => n.channel).toSet();
    final words = mine.contains(best)
        ? 'Your network is already on channel $best, the quietest one here.'
        : near == 0
        ? 'Channel $best is free: no other network is near it.'
        : 'Channel $best is the quietest: '
              '$near other network${near == 1 ? '' : 's'} near it.';
    out.add(
      ChannelAdvice(
        band: band,
        counts: Map.fromEntries(
          counts.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
        ),
        channel: best,
        busy: busy,
        words: words,
      ),
    );
  }
  return out;
}

// Desktop scans.

/// `system_profiler -json SPAirPortDataType` on macOS. Its channel reads
/// "6 (2GHz, 20MHz)" and its signal "-59 dBm / -95 dBm", and macOS leaves
/// the signal out for networks the Mac is not on.
List<WifiNetwork> parseMacWifi(String json) {
  final Object? root;
  try {
    root = jsonDecode(json);
  } on FormatException {
    return const [];
  }
  final out = <WifiNetwork>[];
  final data = root is Map ? root['SPAirPortDataType'] : null;
  for (final section in data is List ? data : const []) {
    final ifaces = section is Map
        ? section['spairport_airport_interfaces']
        : null;
    for (final i in ifaces is List ? ifaces : const []) {
      if (i is! Map) continue;
      WifiNetwork? read(Object? n, {bool current = false}) {
        if (n is! Map) return null;
        final m = RegExp(r'^(\d+)\s*\(([\d.]+)GHz(?:,\s*(\d+)MHz)?')
            .firstMatch('${n['spairport_network_channel'] ?? ''}');
        if (m == null) return null;
        final channel = int.parse(m[1]!);
        final ghz6 = m[2] == '6';
        final s = RegExp(r'(-?\d+)\s*dBm')
            .firstMatch('${n['spairport_signal_noise'] ?? ''}');
        return WifiNetwork(
          ssid: '${n['_name'] ?? ''}',
          channel: channel,
          frequency: ghz6 ? 5950 + channel * 5 : frequencyOfChannel(channel),
          signal: s == null ? null : int.parse(s[1]!),
          width: m[3] == null ? null : int.parse(m[3]!),
          current: current,
        );
      }

      if (read(i['spairport_current_network_information'], current: true)
          case final n?) {
        out.add(n);
      }
      final others = i['spairport_airport_other_local_wireless_networks'];
      for (final n in others is List ? others : const []) {
        if (read(n) case final w?) out.add(w);
      }
    }
  }
  return out;
}

/// `nmcli -t -f SSID,BSSID,CHAN,FREQ,SIGNAL,IN-USE dev wifi list` on Linux.
/// Fields split by `:`, with the colons inside a BSSID escaped as `\:`, and
/// the signal as a percentage.
List<WifiNetwork> parseNmcliWifi(String text) {
  final out = <WifiNetwork>[];
  for (final line in const LineSplitter().convert(text)) {
    if (line.trim().isEmpty) continue;
    final fields = <String>[];
    final b = StringBuffer();
    for (var i = 0; i < line.length; i++) {
      if (line[i] == r'\' && i + 1 < line.length) {
        b.write(line[++i]);
      } else if (line[i] == ':') {
        fields.add(b.toString());
        b.clear();
      } else {
        b.write(line[i]);
      }
    }
    fields.add(b.toString());
    if (fields.length < 5) continue;
    final channel = int.tryParse(fields[2]);
    if (channel == null) continue;
    final mhz = int.tryParse(fields[3].replaceAll(RegExp(r'[^0-9]'), ''));
    final percent = int.tryParse(fields[4]);
    out.add(
      WifiNetwork(
        ssid: fields[0],
        bssid: fields[1].isEmpty ? null : fields[1],
        channel: channel,
        frequency: mhz,
        signal: percent == null ? null : percentToDbm(percent),
        current: fields.length > 5 && fields[5].trim() == '*',
      ),
    );
  }
  return out;
}

/// `netsh wlan show networks mode=bssid` on Windows: an `SSID n : name`
/// line, then for each access point `BSSID n`, `Signal : 80%` and
/// `Channel : 6`.
List<WifiNetwork> parseNetshWifi(String text) {
  final out = <WifiNetwork>[];
  var ssid = '';
  String? bssid;
  int? percent;
  for (final raw in const LineSplitter().convert(text)) {
    final line = raw.trim();
    final colon = line.indexOf(':');
    if (colon < 0) continue;
    final key = line.substring(0, colon).trim().toLowerCase();
    final value = line.substring(colon + 1).trim();
    if (key.startsWith('ssid')) {
      ssid = value;
    } else if (key.startsWith('bssid')) {
      bssid = value;
      percent = null;
    } else if (key.startsWith('signal')) {
      percent = int.tryParse(value.replaceAll('%', ''));
    } else if (key.startsWith('channel') && !key.contains('utilization')) {
      final channel = int.tryParse(value);
      if (channel == null) continue;
      out.add(
        WifiNetwork(
          ssid: ssid,
          bssid: bssid,
          channel: channel,
          frequency: frequencyOfChannel(channel),
          signal: percent == null ? null : percentToDbm(percent),
        ),
      );
    }
  }
  return out;
}

/// A signal percentage as dBm: 100% is -50 dBm and 0% -100 dBm.
int percentToDbm(int percent) => (percent.clamp(0, 100) / 2 - 100).round();
