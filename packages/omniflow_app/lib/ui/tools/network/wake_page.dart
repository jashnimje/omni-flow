import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../api/network_calls.dart';
import '../../../state/providers.dart';
import '../../design/design.dart';
import 'network_providers.dart';

/// The saved things the network tools can wake or watch: Wake for any one
/// with a MAC address, and watching, which tells automations when one stops
/// answering.
class WakePage extends ConsumerStatefulWidget {
  const WakePage({super.key});

  @override
  ConsumerState<WakePage> createState() => _WakePageState();
}

class _WakePageState extends ConsumerState<WakePage> {
  List<NetThing>? _things;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await ref.read(engineClientProvider).call(NetworkCalls.settings);
    if (!mounted) return;
    setState(() {
      _error = r['ok'] == true ? null : 'The devices did not load.';
      _things = [
        for (final t in (r['things'] as List?) ?? const [])
          if (t is Map) NetThing(Map<String, Object?>.from(t)),
      ];
    });
  }

  Future<void> _wake(NetThing t) async {
    final r = await callEngine(ref, NetworkCalls.wake, {'id': t.id});
    if (r['ok'] == true) showMessage('Sent ${t.name} the wake signal');
  }

  Future<void> _open(NetThing t) async {
    await SheetTemplate.show<void>(
      context,
      builder: (_) => _ThingSheet(thing: t, onWake: () => _wake(t)),
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final things = _things;
    return ListPage(
      title: 'Wake and watch',
      state: things == null
          ? const OmniLoad.loading()
          : OmniLoad.flags(
              error: _error,
              isEmpty: things.isEmpty,
              onRetry: _load,
            ),
      empty: const OmniEmptyState(
        icon: NetIcons.wake,
        title: 'Nothing to wake yet',
        message: 'Add a computer or a device to OmniFlow first.',
      ),
      children: (context) => [
        Text(
          'Wake a computer that sleeps with Wake-on-LAN switched on, or watch '
          'a device so automations know when it stops answering.',
          style: OmniText.captionOf(context),
        ),
        const OmniSectionHeader('Your things'),
        for (final (i, t) in things!.indexed)
          OmniListRow(
            key: ValueKey('wake-${t.id}'),
            icon: OmniIcons.computer,
            title: t.name,
            subtitle: [
              t.mac == null ? 'No MAC address yet' : t.mac!,
              if (t.watched)
                switch (t.reachable) {
                  true => 'answering',
                  false => 'not answering',
                  null => 'watched',
                },
            ].join(', '),
            dot: t.watched
                ? (t.reachable == false
                      ? StatusKind.offline
                      : StatusKind.online)
                : null,
            trailing: t.mac == null
                ? null
                : OmniButton.ghost(
                    key: ValueKey('wake-now-${t.id}'),
                    label: 'Wake',
                    expand: false,
                    onPressed: () => _wake(t),
                  ),
            subtitleLines: 2,
            chevron: t.mac == null,
            divider: i < things.length - 1,
            onTap: () => _open(t),
          ),
      ],
    );
  }
}

class _ThingSheet extends ConsumerStatefulWidget {
  const _ThingSheet({required this.thing, required this.onWake});

  final NetThing thing;
  final VoidCallback onWake;

  @override
  ConsumerState<_ThingSheet> createState() => _ThingSheetState();
}

class _ThingSheetState extends ConsumerState<_ThingSheet> {
  late var _watched = widget.thing.watched;
  late var _mac = widget.thing.mac;

  Future<void> _setWatch(bool on) async {
    setState(() => _watched = on);
    final r = await callEngine(ref, NetworkCalls.watch, {
      'id': widget.thing.id,
      'on': on,
    });
    if (!mounted) return;
    if (r['ok'] != true) {
      setState(() => _watched = !on);
    } else if (on && r['reachable'] == false) {
      showMessage('${widget.thing.name} is not answering right now');
    }
  }

  Future<void> _editMac() async {
    final text = await showPromptSheet(
      context,
      title: 'MAC address',
      label: 'MAC address',
      message:
          'On the computer it is in the network settings, as six pairs such '
          'as AA:BB:CC:DD:EE:FF. Leave it empty to forget it.',
      initial: _mac ?? '',
      allowEmpty: true,
      validate: (t) =>
          t.isEmpty ||
              RegExp(r'^[0-9A-Fa-f]{2}([:-][0-9A-Fa-f]{2}){5}$')
                  .hasMatch(t.trim())
          ? null
          : 'Six pairs of 0 to 9 and A to F, split by colons.',
    );
    if (text == null) return;
    final r = await callEngine(ref, NetworkCalls.setMac, {
      'id': widget.thing.id,
      if (text.isNotEmpty) 'mac': text,
    });
    if (r['ok'] == true && mounted) {
      setState(() => _mac = r['mac'] as String?);
    }
  }

  @override
  Widget build(BuildContext context) => SheetTemplate(
    title: widget.thing.name,
    primaryLabel: _mac == null ? null : 'Wake',
    primaryKey: const ValueKey('wake-sheet-wake'),
    onPrimary: _mac == null
        ? null
        : () {
            widget.onWake();
            Navigator.of(context).pop();
          },
    children: (context) => [
      OmniListRow(
        key: const ValueKey('wake-sheet-watch'),
        title: 'Tell automations when it stops answering',
        subtitle: 'Checked every minute while the hub runs',
        trailing: Switch(value: _watched, onChanged: _setWatch),
      ),
      OmniListRow(
        key: const ValueKey('wake-sheet-mac'),
        title: 'MAC address',
        subtitle: _mac ?? 'Needed to wake it',
        chevron: true,
        divider: false,
        onTap: _editMac,
      ),
    ],
  );
}
