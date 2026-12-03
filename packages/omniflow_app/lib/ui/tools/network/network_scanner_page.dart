import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../api/network_calls.dart';
import '../../../state/clock.dart';
import '../../../state/providers.dart';
import '../../add/add_page.dart' show openAddThing;
import '../../automations/dialogs.dart' show whenText;
import '../../design/design.dart';
import '../../shell/shell.dart';
import 'net_check_panel.dart';
import 'network_providers.dart';

/// Every device on the home network, with its name, address, maker and open
/// ports, and whether it is in OmniFlow yet. It remembers what it has seen,
/// and can tell you when something new joins.
class NetworkScannerPage extends ConsumerStatefulWidget {
  const NetworkScannerPage({super.key});

  @override
  ConsumerState<NetworkScannerPage> createState() => _NetworkScannerPageState();
}

class _NetworkScannerPageState extends ConsumerState<NetworkScannerPage> {
  final _query = TextEditingController();
  List<NetDevice>? _remembered;
  List<NetDevice>? _found;
  Map<String, Object?>? _scan;
  bool? _alerts;
  String? _error;
  var _scanning = false;
  ({int done, int total})? _progress;
  StreamSubscription<Map<String, Object?>>? _events;

  @override
  void initState() {
    super.initState();
    _events = ref.read(engineClientProvider).events.listen((e) {
      if (e['event'] != NetworkCalls.scanProgress || !mounted) return;
      setState(
        () => _progress = (
          done: e['done'] as int? ?? 0,
          total: e['total'] as int? ?? 0,
        ),
      );
    });
    _load();
  }

  @override
  void dispose() {
    _events?.cancel();
    _query.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final client = ref.read(engineClientProvider);
    final r = await client.call(NetworkCalls.devices);
    final s = await client.call(NetworkCalls.settings);
    if (!mounted) return;
    setState(() {
      _error = r['ok'] == true ? null : 'The devices did not load.';
      _remembered = [
        for (final d in (r['devices'] as List?) ?? const [])
          if (d is Map) NetDevice(Map<String, Object?>.from(d)),
      ];
      _alerts = s['newDeviceAlerts'] == true;
    });
  }

  Future<void> _run() async {
    setState(() {
      _scanning = true;
      _progress = null;
    });
    final r = await callEngine(ref, NetworkCalls.scan);
    if (!mounted) return;
    setState(() {
      _scanning = false;
      if (r['ok'] != true) return;
      _scan = r;
      _found = [
        for (final d in (r['devices'] as List?) ?? const [])
          if (d is Map) NetDevice(Map<String, Object?>.from(d)),
      ];
    });
    final added = r['new'];
    if (added is int && added > 0) {
      showMessage('$added new device${added == 1 ? '' : 's'} on the network');
    }
    await _load();
  }

  Future<void> _setAlerts(bool on) async {
    setState(() => _alerts = on);
    final r = await callEngine(ref, NetworkCalls.setAlerts, {'on': on});
    if (!mounted) return;
    setState(() => _alerts = r['ok'] == true ? on : !on);
  }

  Future<void> _forgetAll() async {
    final yes = await confirm(
      context,
      title: 'Forget every device?',
      body:
          'The scanner forgets what it has seen, and the next scan learns the '
          'network again without calling anything new.',
      action: 'Forget',
      destructive: true,
    );
    if (!yes) return;
    await callEngine(ref, NetworkCalls.forget, {'all': true});
    setState(() => _found = null);
    await _load();
  }

  bool _matches(NetDevice d) {
    final q = _query.text.trim().toLowerCase();
    if (q.isEmpty) return true;
    return [
      _titleOf(d, ref.read(netSystemProvider)),
      d.address,
      d.maker ?? '',
      d.thing?.name ?? '',
    ].any((s) => s.toLowerCase().contains(q));
  }

  @override
  Widget build(BuildContext context) {
    final remembered = _remembered;
    final found = _found;
    final onNow = {for (final d in found ?? const <NetDevice>[]) d.key};
    final now = [
      for (final d in found ?? const <NetDevice>[])
        if (_matches(d)) d,
    ];
    final earlier = [
      for (final d in remembered ?? const <NetDevice>[])
        if (!onNow.contains(d.key) && _matches(d)) d,
    ];
    final scan = _scan;
    final why = scan?['macsWhy'] as String?;
    final progress = _progress;
    return ListPage(
      title: 'Network scanner',
      search: TextField(
        key: const ValueKey('net-search'),
        controller: _query,
        onChanged: (_) => setState(() {}),
        decoration: const InputDecoration(
          hintText: 'Search by name, address or maker',
          prefixIcon: Icon(OmniIcons.search),
        ),
      ),
      state: remembered == null
          ? const OmniLoad.loading()
          : OmniLoad.data(error: _error, onRetry: _load),
      banners: [
        if (why != null)
          OmniBanner.info('$why.', key: const ValueKey('net-macs-why')),
      ],
      bottom: OmniActionBar(
        primary: OmniButton(
          key: const ValueKey('net-scan'),
          label: _scanning ? 'Scanning' : 'Scan the network',
          icon: NetIcons.scanner,
          onPressed: _scanning ? null : _run,
        ),
      ),
      children: (context) => [
        Text(
          'Asks each address on your Wi-Fi a few questions, a few at a time. '
          'It only sends: nothing here can be reached from the network.',
          style: OmniText.captionOf(context),
        ),
        if (_scanning) ...[
          const SizedBox(height: OmniSpace.md),
          OmniProgressBar(
            key: const ValueKey('net-progress'),
            value: progress == null || progress.total == 0
                ? null
                : progress.done / progress.total,
            semanticLabel: 'Scanning',
          ),
          const SizedBox(height: OmniSpace.xs),
          Text(
            progress == null
                ? 'Starting'
                : 'Looked at ${progress.done} of ${progress.total} addresses',
            style: OmniText.captionOf(context),
          ),
        ],
        if (scan != null && found != null) ...[
          OmniSectionHeader('On the network', trailingText: '${found.length}'),
          Text(
            [
              scan['method'] == 'icmp'
                  ? 'Found by ping and a knock on a few ports'
                  : 'Found by a knock on a few ports, since this phone '
                        'cannot ping',
              'in ${((scan['tookMs'] as int? ?? 0) / 1000).round()} s',
            ].join(', '),
            style: OmniText.captionOf(context),
          ),
          for (final (i, d) in now.indexed)
            _Row(d, divider: i < now.length - 1),
        ],
        if (earlier.isNotEmpty) ...[
          OmniSectionHeader(
            found == null ? 'Seen before' : 'Not seen this time',
            trailingText: '${earlier.length}',
          ),
          for (final (i, d) in earlier.indexed)
            _Row(d, divider: i < earlier.length - 1, earlier: true),
        ],
        if (!_scanning && found == null && (remembered?.isEmpty ?? false))
          const OmniEmptyState(
            key: ValueKey('net-empty'),
            icon: NetIcons.scanner,
            title: 'Nothing found yet',
            message: 'Scan to see every device on your Wi-Fi.',
            compact: true,
          ),
        const SizedBox(height: OmniSpace.md),
        OmniDisclosure(
          icon: OmniIcons.tune,
          title: 'Options',
          summary: _alerts == true ? 'Tells you about new devices' : null,
          storageId: 'net-options',
          children: [
            OmniListRow(
              key: const ValueKey('net-alerts'),
              title: 'Tell me when a new device joins',
              subtitle: 'The hub looks every hour while it runs',
              trailing: Switch(
                value: _alerts ?? false,
                onChanged: _alerts == null ? null : _setAlerts,
              ),
            ),
            OmniListRow(
              key: const ValueKey('net-forget-all'),
              icon: OmniIcons.delete,
              title: 'Forget every device',
              divider: false,
              onTap: _forgetAll,
            ),
          ],
        ),
      ],
    );
  }
}

/// [d]'s name, this one being "This phone" or "This computer".
/// The engine names it, since on the hub the scan runs on a computer.
String _titleOf(NetDevice d, NetSystem system) => !d.isSelf
    ? d.title
    : d.json['selfName'] as String? ??
          (system == NetSystem.computer ? 'This computer' : 'This phone');

IconData _iconOf(NetDevice d) {
  final ports = {for (final p in d.ports) p.port};
  if (d.isSelf) {
    return d.json['selfName'] == 'This computer'
        ? OmniIcons.computer
        : OmniIcons.phone;
  }
  if (ports.contains(53)) return NetIcons.router;
  if (ports.contains(62078)) return OmniIcons.phone;
  if (ports.contains(8008) || ports.contains(8009)) return OmniIcons.tv;
  if (ports.contains(445) || ports.contains(22) || ports.contains(3389)) {
    return OmniIcons.computer;
  }
  return NetIcons.other;
}

class _Row extends ConsumerWidget {
  const _Row(this.device, {this.divider = true, this.earlier = false});

  final NetDevice device;
  final bool divider;
  final bool earlier;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = device;
    final hour12 = ref.watch(hour12Provider);
    final seen = d.lastSeen;
    return OmniListRow(
      key: ValueKey('net-device-${d.key}'),
      icon: _iconOf(d),
      title: _titleOf(d, ref.watch(netSystemProvider)),
      subtitle: [
        d.address,
        ?d.maker,
        if (d.thing != null) 'In OmniFlow',
        if (earlier && seen != null) 'seen ${whenText(seen, hour12: hour12)}',
      ].join(', '),
      value: d.isNew ? 'New' : null,
      chevron: true,
      divider: divider,
      onTap: () => Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => NetDevicePage(device: d))),
    );
  }
}

/// One device on the network: what it is, its open ports, ping and the
/// port check, and Wake or Add.
class NetDevicePage extends ConsumerWidget {
  const NetDevicePage({super.key, required this.device});

  final NetDevice device;

  Future<void> _wake(WidgetRef ref) async {
    final mac = device.mac;
    final thing = device.thing;
    final r = await callEngine(
      ref,
      NetworkCalls.wake,
      thing != null ? {'id': thing.id} : {'mac': mac},
    );
    if (r['ok'] == true) showMessage('Sent the wake signal');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = device;
    final hour12 = ref.watch(hour12Provider);
    final system = ref.watch(netSystemProvider);
    final mac = d.mac;
    final thing = d.thing;
    final makerWords =
        d.maker ??
        (d.privateMac
            ? 'Hidden: it uses a private address'
            : mac == null
            ? (system == NetSystem.computer
                  ? 'Not known'
                  : 'This phone cannot read it. Scan from the hub to see it')
            : 'Not in the maker list');
    return DetailPage(
      title: _titleOf(d, ref.watch(netSystemProvider)),
      hero: OmniHeroCard(
        title: d.address,
        subtitle: d.maker ?? 'Maker not known',
        icon: _iconOf(d),
      ),
      bottom: mac == null || d.isSelf
          ? null
          : OmniActionBar(
              primary: OmniButton(
                key: const ValueKey('net-wake'),
                label: 'Wake it',
                icon: NetIcons.wake,
                onPressed: () => _wake(ref),
              ),
            ),
      children: (context) => [
        const OmniSectionHeader('What it is'),
        OmniListRow(title: 'Maker', subtitle: makerWords, subtitleLines: 2),
        if (mac != null) OmniListRow(title: 'MAC address', subtitle: mac),
        if (d.firstSeen case final first?)
          OmniListRow(
            title: 'First seen',
            subtitle: whenText(first, hour12: hour12),
          ),
        if (d.lastSeen case final last?)
          OmniListRow(
            title: 'Last seen',
            subtitle: whenText(last, hour12: hour12),
            divider: false,
          ),
        if (!d.isSelf)
          thing != null
              ? OmniListRow(
                  key: const ValueKey('net-open-thing'),
                  icon: OmniIcons.check,
                  title: 'In OmniFlow as ${thing.name}',
                  chevron: true,
                  divider: false,
                  onTap: () => ref
                      .read(shellControllerProvider)
                      .open(DeviceLink(thing.id)),
                )
              : OmniListRow(
                  key: const ValueKey('net-add'),
                  icon: OmniIcons.add,
                  title: 'Add it to OmniFlow',
                  subtitle: 'OmniFlow looks for it and what it can do',
                  chevron: true,
                  divider: false,
                  onTap: () => openAddThing(context),
                ),
        const OmniSectionHeader('Open ports'),
        if (d.ports.isEmpty)
          Text(
            'None of the common ports answered.',
            style: OmniText.captionOf(context),
          ),
        for (final (i, p) in d.ports.indexed)
          OmniListRow(
            icon: NetIcons.port,
            title: p.service ?? 'Port ${p.port}',
            value: '${p.port}',
            divider: i < d.ports.length - 1,
          ),
        if (!d.isSelf) ...[
          const OmniSectionHeader('Check it now'),
          NetCheckPanel(address: d.address),
        ],
      ],
      sections: (context) => [
        OmniDisclosure(
          icon: OmniIcons.developer,
          title: 'Developer details',
          summary: d.key,
          children: [
            OmniListRow(title: 'Key', subtitle: d.key),
            for (final e in d.names.entries)
              OmniListRow(
                title: switch (e.key) {
                  'mdns' => 'Its own name (mDNS)',
                  'netbios' => 'Windows name (NetBIOS)',
                  _ => 'Router name (DNS)',
                },
                subtitle: e.value,
              ),
            if (d.json['via'] case final String via)
              OmniListRow(
                title: 'Found by',
                subtitle: switch (via) {
                  'icmp' => 'Ping',
                  'tcp' => 'A connection to a port',
                  'arp' => 'The ARP table',
                  _ => via,
                },
                divider: false,
              ),
          ],
        ),
      ],
    );
  }
}
