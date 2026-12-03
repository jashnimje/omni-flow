import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../api/network_calls.dart';
import '../../../state/providers.dart';
import '../../design/design.dart';
import 'network_providers.dart';

/// Ping and the port check for one address, with what each found. The
/// device page and the ping page both use it.
class NetCheckPanel extends ConsumerStatefulWidget {
  const NetCheckPanel({super.key, required this.address});

  /// The address to check, or null while none is typed.
  final String? address;

  @override
  ConsumerState<NetCheckPanel> createState() => _NetCheckPanelState();
}

class _NetCheckPanelState extends ConsumerState<NetCheckPanel> {
  Json? _ping;
  Json? _ports;
  var _pinging = false;
  var _checking = false;

  @override
  void didUpdateWidget(NetCheckPanel old) {
    super.didUpdateWidget(old);
    if (old.address != widget.address) {
      _ping = null;
      _ports = null;
    }
  }

  Future<void> _doPing() async {
    final address = widget.address;
    if (address == null) return;
    setState(() => _pinging = true);
    final r = await callEngine(ref, NetworkCalls.ping, {'address': address});
    if (!mounted) return;
    setState(() {
      _pinging = false;
      _ping = r['ok'] == true ? r : null;
    });
  }

  Future<void> _doPorts() async {
    final address = widget.address;
    if (address == null) return;
    setState(() => _checking = true);
    final r = await callEngine(ref, NetworkCalls.ports, {'address': address});
    if (!mounted) return;
    setState(() {
      _checking = false;
      _ports = r['ok'] == true ? r : null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final off = widget.address == null;
    final ping = _ping;
    final ports = _ports;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: OmniSpace.sm,
          runSpacing: OmniSpace.sm,
          children: [
            OmniButton(
              key: const ValueKey('net-ping'),
              label: _pinging ? 'Pinging' : 'Ping',
              icon: NetIcons.ping,
              expand: false,
              onPressed: off || _pinging ? null : _doPing,
            ),
            OmniButton.ghost(
              key: const ValueKey('net-ports'),
              label: _checking ? 'Checking' : 'Check the ports',
              icon: NetIcons.port,
              expand: false,
              onPressed: off || _checking ? null : _doPorts,
            ),
          ],
        ),
        if (_pinging || _checking) ...[
          const SizedBox(height: OmniSpace.md),
          OmniProgressBar(
            semanticLabel: _pinging ? 'Pinging' : 'Checking the ports',
          ),
        ],
        if (ping != null) ...[
          const SizedBox(height: OmniSpace.md),
          OmniListRow(
            key: const ValueKey('net-ping-result'),
            icon: NetIcons.ping,
            title: pingWords(ping),
            subtitle: ping['method'] == 'tcp'
                ? 'Timed by a connection, since this phone cannot ping'
                : '${ping['answered']} of ${ping['sent']} pings answered',
            dot: (ping['answered'] as int? ?? 0) > 0
                ? StatusKind.online
                : StatusKind.offline,
            divider: false,
          ),
        ],
        if (ports != null) ...[
          const SizedBox(height: OmniSpace.md),
          for (final (i, p) in ((ports['ports'] as List?) ?? const []).indexed)
            if (p is Map)
              OmniListRow(
                key: ValueKey('net-port-${p['port']}'),
                icon: NetIcons.port,
                title: '${p['service'] ?? 'Port ${p['port']}'}',
                subtitle: 'Port ${p['port']}',
                value: portStateWords('${p['state']}'),
                dot: p['state'] == 'open' ? StatusKind.online : null,
                divider: i < (ports['ports'] as List).length - 1,
              ),
        ],
      ],
    );
  }
}

/// A ping's result in words: "Answers in 3 ms" or "Did not answer".
String pingWords(Json ping) {
  final avg = ping['averageMs'];
  if ((ping['answered'] as int? ?? 0) == 0) return 'Did not answer';
  final ms = avg is num ? avg : 0;
  return ms < 1 ? 'Answers in under 1 ms' : 'Answers in ${ms.round()} ms';
}

String portStateWords(String state) => switch (state) {
  'open' => 'Open',
  'closed' => 'Closed',
  _ => 'No answer',
};
