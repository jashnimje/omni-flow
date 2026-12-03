import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../service/ble.dart';
import '../../tools/ble/adverts.dart';
import '../design/design.dart';
import 'terminal_screen.dart';
import 'tool_providers.dart';

/// Every BLE device in reach: its name, signal, and what its adverts say,
/// with beacons decoded. A board with the serial over BLE service opens in
/// the terminal.
class BleScannerPage extends ConsumerStatefulWidget {
  const BleScannerPage({super.key});

  @override
  ConsumerState<BleScannerPage> createState() => _BleScannerPageState();
}

enum _Sort { signal, name }

class _BleScannerPageState extends ConsumerState<BleScannerPage> {
  final _seen = <String, ({BleAdvert advert, DateTime at})>{};
  final _query = TextEditingController();
  BleReady? _ready;
  StreamSubscription<BleAdvert>? _scan;
  Timer? _tick;
  var _sort = _Sort.signal;
  var _namedOnly = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    setState(() {
      _ready = null;
      _error = null;
    });
    final ready = await ref.read(bleRadioProvider).prepare();
    if (!mounted) return;
    setState(() => _ready = ready);
    if (ready != BleReady.ready) return;
    await _scan?.cancel();
    _scan = ref
        .read(bleRadioProvider)
        .scan()
        .listen(
          (a) => _seen[a.id] = (
            advert: _merge(_seen[a.id]?.advert, a),
            at: DateTime.now(),
          ),
          onError: (Object _) {
            if (mounted) {
              setState(() => _error = 'Scanning stopped. Is Bluetooth on?');
            }
          },
        );
    // Adverts arrive many times a second: the list redraws twice a second
    // and drops devices not heard for half a minute.
    _tick ??= Timer.periodic(const Duration(milliseconds: 500), (_) {
      final now = DateTime.now();
      _seen.removeWhere((_, s) => now.difference(s.at) > _gone);
      if (mounted) setState(() {});
    });
  }

  static const _gone = Duration(seconds: 30);

  /// A scan response carries what the first advert did not, so the two
  /// are joined.
  static BleAdvert _merge(BleAdvert? old, BleAdvert now) => old == null
      ? now
      : BleAdvert(
          id: now.id,
          name: now.name?.isNotEmpty == true ? now.name : old.name,
          rssi: now.rssi ?? old.rssi,
          connectable: now.connectable ?? old.connectable,
          services: {...old.services, ...now.services}.toList(),
          manufacturer: {...old.manufacturer, ...now.manufacturer},
          serviceData: {...old.serviceData, ...now.serviceData},
        );

  @override
  void dispose() {
    _scan?.cancel();
    _tick?.cancel();
    _query.dispose();
    super.dispose();
  }

  List<BleAdvert> get _shown {
    final q = _query.text.trim().toLowerCase();
    final list = [
      for (final s in _seen.values)
        if ((!_namedOnly || (s.advert.name?.isNotEmpty ?? false)) &&
            (q.isEmpty ||
                (s.advert.name ?? '').toLowerCase().contains(q) ||
                s.advert.id.toLowerCase().contains(q)))
          s.advert,
    ];
    list.sort(
      (a, b) => _sort == _Sort.signal
          ? (b.rssi ?? -200).compareTo(a.rssi ?? -200)
          : _nameOf(a).toLowerCase().compareTo(_nameOf(b).toLowerCase()),
    );
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final ready = _ready;
    final shown = _shown;
    return ListPage.builder(
      title: 'Bluetooth scanner',
      search: TextField(
        key: const ValueKey('ble-search'),
        controller: _query,
        onChanged: (_) => setState(() {}),
        decoration: const InputDecoration(
          hintText: 'Search by name or address',
          prefixIcon: Icon(OmniIcons.search),
        ),
      ),
      filters: Wrap(
        spacing: OmniSpace.sm,
        children: [
          OmniFilterChip(
            key: const ValueKey('ble-sort-signal'),
            label: 'Strongest first',
            selected: _sort == _Sort.signal,
            onTap: () => setState(() => _sort = _Sort.signal),
          ),
          OmniFilterChip(
            key: const ValueKey('ble-sort-name'),
            label: 'By name',
            selected: _sort == _Sort.name,
            onTap: () => setState(() => _sort = _Sort.name),
          ),
          OmniFilterChip(
            key: const ValueKey('ble-named'),
            label: 'Named only',
            selected: _namedOnly,
            onTap: () => setState(() => _namedOnly = !_namedOnly),
          ),
        ],
      ),
      state: ready == null
          ? const OmniLoad.loading()
          : ready != BleReady.ready
          ? const OmniLoad.empty()
          : OmniLoad.data(error: _error, onRetry: _start),
      empty: _notReady(ready),
      itemCount: shown.isEmpty ? 1 : shown.length,
      itemBuilder: (context, i) => shown.isEmpty
          ? const OmniEmptyState(
              key: ValueKey('ble-listening'),
              icon: OmniIcons.bluetooth,
              title: 'Listening',
              message: 'Devices show here as they are heard.',
              compact: true,
            )
          : _Row(shown[i]),
    );
  }

  Widget _notReady(BleReady? ready) => OmniEmptyState(
    key: ValueKey('ble-not-ready-${ready?.name}'),
    icon: OmniIcons.bluetooth,
    title: switch (ready) {
      BleReady.off => 'Bluetooth is off',
      BleReady.denied => 'OmniFlow may not use Bluetooth yet',
      _ => 'No Bluetooth here',
    },
    message: switch (ready) {
      BleReady.off => 'Turn Bluetooth on, then look again.',
      BleReady.denied =>
        'Allow Nearby devices (or Bluetooth) for OmniFlow in the system '
            'settings. It is used only to list devices in reach.',
      _ => 'This phone or computer has no Bluetooth radio OmniFlow can use.',
    },
    action: ready == BleReady.unsupported
        ? null
        : OmniButton.ghost(
            label: 'Look again',
            icon: OmniIcons.retry,
            onPressed: _start,
          ),
  );
}

String _nameOf(BleAdvert a) => a.name?.isNotEmpty == true ? a.name! : 'No name';

class _Row extends ConsumerWidget {
  const _Row(this.advert);

  final BleAdvert advert;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final beacon = iBeaconOf(advert) != null
        ? 'iBeacon'
        : eddystoneOf(advert) != null
        ? 'Eddystone beacon'
        : null;
    final what = [
      ?beacon,
      if (advert.hasUart) 'Serial over BLE',
      if (beacon == null && !advert.hasUart && advert.services.isNotEmpty)
        serviceName(advert.services.first),
    ];
    return OmniListRow(
      key: ValueKey('ble-${advert.id}'),
      icon: advert.hasUart ? OmniIcons.terminal : OmniIcons.bluetooth,
      title: _nameOf(advert),
      subtitle: [
        '${signalWords(advert.rssi)}, ${advert.rssi ?? '?'} dBm',
        ...what,
      ].join(', '),
      chevron: true,
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => BleDevicePage(advert: advert)),
      ),
    );
  }
}

/// One BLE device: everything its adverts said, decoded where the format
/// is known, and the terminal for a board that offers serial over BLE.
class BleDevicePage extends ConsumerWidget {
  const BleDevicePage({super.key, required this.advert});

  final BleAdvert advert;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fields = decodeAdvert(advert);
    return DetailPage(
      title: _nameOf(advert),
      hero: OmniHeroCard(
        title: '${advert.rssi ?? '?'} dBm',
        subtitle: '${signalWords(advert.rssi)} signal',
        icon: OmniIcons.bluetooth,
      ),
      bottom: advert.hasUart
          ? OmniActionBar(
              primary: OmniButton(
                key: const ValueKey('ble-open-terminal'),
                label: 'Open the terminal',
                icon: OmniIcons.terminal,
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => TerminalScreen(
                      title: _nameOf(advert),
                      subtitle: 'Serial over BLE',
                      source: BleUartSource(
                        ref.read(bleRadioProvider),
                        advert.id,
                      ),
                    ),
                  ),
                ),
              ),
            )
          : null,
      children: (context) => [
        const OmniSectionHeader('What it sends'),
        if (fields.isEmpty)
          Text(
            'Only its name and signal. Many phones and watches send no more '
            'until something connects.',
            style: OmniText.captionOf(context),
          ),
        for (final (i, f) in fields.indexed)
          OmniListRow(
            key: ValueKey('ble-field-$i'),
            title: f.label,
            subtitle: f.value,
            subtitleLines: 3,
            divider: i < fields.length - 1,
          ),
      ],
      sections: (context) => [
        OmniDisclosure(
          icon: OmniIcons.developer,
          title: 'Developer details',
          summary: advert.id,
          children: [
            OmniListRow(title: 'Address', subtitle: advert.id),
            OmniListRow(
              title: 'Connectable',
              subtitle: switch (advert.connectable) {
                true => 'Yes',
                false => 'No',
                null => 'Not said',
              },
            ),
            for (final s in advert.services)
              OmniListRow(title: 'Service UUID', subtitle: s),
          ],
        ),
      ],
    );
  }
}
