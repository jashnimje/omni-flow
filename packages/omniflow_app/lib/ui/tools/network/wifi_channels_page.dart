import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../api/network_calls.dart';
import '../../../service/wifi_scan.dart';
import '../../../state/providers.dart';
import '../../design/design.dart';
import 'network_providers.dart';

/// The Wi-Fi networks in reach, their channels and signal, and the quietest
/// channel to move the home's router to, for each band.
class WifiChannelsPage extends ConsumerStatefulWidget {
  const WifiChannelsPage({super.key});

  @override
  ConsumerState<WifiChannelsPage> createState() => _WifiChannelsPageState();
}

class _WifiChannelsPageState extends ConsumerState<WifiChannelsPage> {
  Json? _result;
  WifiScanState? _phone;
  var _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (ref.read(netSystemProvider) != NetSystem.ios) _look();
  }

  Future<void> _look() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final scanner = ref.read(wifiScannerProvider);
    Json args = const {};
    if (scanner.scansInApp) {
      // Android lists the networks only with location access.
      await ref.read(wifiNamePermissionProvider)();
      final scan = await scanner.scan();
      if (!mounted) return;
      _phone = scan.state;
      if (scan.state != WifiScanState.ok &&
          scan.state != WifiScanState.throttled) {
        setState(() => _loading = false);
        return;
      }
      args = {'networks': scan.networks};
    }
    final r = await ref
        .read(engineClientProvider)
        .call(NetworkCalls.wifi, args);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _result = r['ok'] == true ? r : null;
      _error = r['ok'] == true ? null : 'The networks did not load.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final system = ref.watch(netSystemProvider);
    final result = _result;
    final phone = _phone;
    final notHere = system == NetSystem.ios
        ? 'iOS does not let apps see the Wi-Fi networks around the phone, '
              'so this works on Android and on a computer.'
        : switch (phone) {
            WifiScanState.denied =>
              'Allow location for OmniFlow. Android lists Wi-Fi networks '
                  'only to apps with location access. Nothing is kept or '
                  'sent anywhere.',
            WifiScanState.locationOff =>
              'Turn location on. Android lists Wi-Fi networks only while it '
                  'is on.',
            WifiScanState.wifiOff => 'Turn Wi-Fi on, then look again.',
            WifiScanState.notHere => 'This phone did not list any network.',
            _ =>
              result != null && result['supported'] == false
                  ? '${result['why']}.'
                  : null,
          };
    final networks = [
      for (final n in (result?['networks'] as List?) ?? const [])
        if (n is Map) Map<String, Object?>.from(n),
    ];
    final bands = [
      for (final b in (result?['bands'] as List?) ?? const [])
        if (b is Map) Map<String, Object?>.from(b),
    ];
    return ListPage(
      title: 'Wi-Fi channels',
      actions: [
        if (system != NetSystem.ios)
          OmniIconAction(
            key: const ValueKey('wifi-look'),
            icon: OmniIcons.retry,
            label: 'Look again',
            onPressed: _loading ? null : _look,
          ),
      ],
      state: system == NetSystem.ios || notHere != null
          ? const OmniLoad.empty()
          : _loading
          ? const OmniLoad.loading()
          : OmniLoad.data(error: _error, onRetry: _look),
      empty: OmniEmptyState(
        key: const ValueKey('wifi-not-here'),
        icon: NetIcons.channels,
        title: system == NetSystem.ios
            ? 'Not on an iPhone'
            : 'No networks to show',
        message: notHere,
        action: system == NetSystem.ios
            ? null
            : OmniButton.ghost(
                label: 'Look again',
                icon: OmniIcons.retry,
                onPressed: _look,
              ),
      ),
      banners: [
        if (phone == WifiScanState.throttled)
          const OmniBanner.info(
            'Android allows a few scans every two minutes, so these are the '
            'last networks it found.',
          ),
      ],
      children: (context) => [
        for (final b in bands) _BandCard(band: b),
        OmniSectionHeader('Networks', trailingText: '${networks.length}'),
        if (networks.isEmpty)
          Text('No network is in reach.', style: OmniText.captionOf(context)),
        for (final (i, n) in networks.indexed)
          OmniListRow(
            key: ValueKey('wifi-net-$i'),
            icon: OmniIcons.wifi,
            title: '${n['ssid']}'.isEmpty ? 'Hidden network' : '${n['ssid']}',
            subtitle: [
              'Channel ${n['channel']}, ${n['band']}',
              '${n['signalWords']}',
              if (n['current'] == true) 'you are on it',
            ].join(', '),
            value: n['signal'] == null ? null : '${n['signal']} dBm',
            divider: i < networks.length - 1,
          ),
      ],
    );
  }
}

/// One band: how many networks sit on each channel, and the suggestion.
class _BandCard extends StatelessWidget {
  const _BandCard({required this.band});

  final Json band;

  @override
  Widget build(BuildContext context) {
    final palette = OmniPalette.of(context);
    final counts = {
      for (final e in ((band['channels'] as Map?) ?? const {}).entries)
        int.parse('${e.key}'): (e.value as num).toInt(),
    };
    final suggestion = band['suggestion'] as int?;
    final shown = {...counts.keys, ?suggestion}.toList()..sort();
    final most = counts.values.fold<int>(1, (a, b) => a > b ? a : b);
    return OmniCard(
      key: ValueKey('wifi-band-${band['band']}'),
      title: '${band['band']}',
      trailing: suggestion == null
          ? null
          : Text(
              'Channel $suggestion',
              style: OmniText.bodyStrong.copyWith(color: palette.accent),
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('${band['words']}', style: OmniText.body),
          const SizedBox(height: OmniSpace.md),
          Semantics(
            label: [
              for (final c in shown)
                'channel $c, ${counts[c] ?? 0} network${counts[c] == 1 ? '' : 's'}',
            ].join('; '),
            excludeSemantics: true,
            child: SizedBox(
              height: 120,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final c in shown)
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Text(
                            '${counts[c] ?? 0}',
                            style: OmniText.labelMedium.copyWith(
                              color: palette.muted,
                            ),
                          ),
                          const SizedBox(height: OmniSpace.xs),
                          Container(
                            height: 8 + 40 * (counts[c] ?? 0) / most,
                            margin: const EdgeInsets.symmetric(horizontal: 3),
                            decoration: BoxDecoration(
                              color: c == suggestion
                                  ? palette.accent
                                  : palette.raised,
                              borderRadius: BorderRadius.circular(OmniShape.sm),
                            ),
                          ),
                          const SizedBox(height: OmniSpace.xs),
                          Text(
                            '$c',
                            style: OmniText.labelMedium.copyWith(
                              color: c == suggestion
                                  ? palette.accent
                                  : palette.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
