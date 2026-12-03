import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../api/engine_calls.dart' show Json;
import '../../api/message_calls.dart';
import '../../state/clock.dart' show hour12Provider;
import '../../state/providers.dart'
    show engineClientProvider, errorMessage, showMessage;
import '../automations/form_parts.dart';
import '../design/design.dart';
import '../devices/device_text.dart' show when;

/// Settings, Webhooks: addresses on the hub that other services call to
/// start automations. Each has a token, shown once when it is made or
/// changed, with a copy button.
class WebhooksPage extends ConsumerStatefulWidget {
  const WebhooksPage({super.key});

  @override
  ConsumerState<WebhooksPage> createState() => _WebhooksPageState();
}

class _WebhooksPageState extends ConsumerState<WebhooksPage> {
  List<WebhookView>? _hooks;
  Json _listen = const {};
  String? _error;
  StreamSubscription<Json>? _changes;
  late final _client = ref.read(engineClientProvider);

  @override
  void initState() {
    super.initState();
    _load();
    _changes = _client.events
        .where((e) => e['event'] == WebhookCalls.changed)
        .listen((_) => _load());
  }

  @override
  void dispose() {
    _changes?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final r = await _client.call(WebhookCalls.list);
    if (!mounted) return;
    setState(() {
      if (r['ok'] == true) {
        _hooks = [
          for (final h in r['webhooks'] as List? ?? const [])
            if (h is Map) WebhookView(Map<String, Object?>.from(h)),
        ];
        _listen = Map<String, Object?>.from(r['listen'] as Map? ?? const {});
        _error = null;
      } else {
        _error = errorMessage(r);
      }
    });
  }

  Future<void> _add() async {
    final name = TextEditingController();
    final picked = await showFormSheet<String>(
      context,
      owns: [name],
      title: 'Add a webhook',
      subtitle: 'Name it after what calls it',
      doneLabel: 'Add',
      result: () => name.text.trim().isEmpty ? null : name.text.trim(),
      whyNot: () => 'Give it a name',
      build: (context, setState) => [
        LabelledField(
          key: const ValueKey('webhook-name'),
          label: 'Name',
          hint: 'Door bell',
          controller: name,
          onChanged: (_) => setState(() {}),
          autofocus: true,
        ),
      ],
    );
    if (picked == null || !mounted) return;
    final r = await _client.call(WebhookCalls.create, {'name': picked});
    if (!mounted) return;
    if (r['ok'] != true) {
      showMessage(errorMessage(r));
      return;
    }
    await _load();
    if (!mounted) return;
    await showTokenOnce(context, url: '${r['url']}', token: '${r['token']}');
  }

  Future<void> _rotate(WebhookView h) async {
    final ok = await confirm(
      context,
      title: 'Give ${h.name} a new token?',
      body:
          'The old token stops working now. Put the new one in the service '
          'that calls it.',
      action: 'New token',
    );
    if (!ok || !mounted) return;
    final r = await _client.call(WebhookCalls.rotate, {'id': h.id});
    if (!mounted) return;
    if (r['ok'] != true) {
      showMessage(errorMessage(r));
      return;
    }
    await showTokenOnce(context, url: '${r['url']}', token: '${r['token']}');
  }

  Future<void> _remove(WebhookView h) async {
    final ok = await confirm(
      context,
      title: 'Remove ${h.name}?',
      body:
          'The service that calls it is turned away from now on, and '
          'automations that start on it no longer do.',
      action: 'Remove',
      destructive: true,
    );
    if (!ok || !mounted) return;
    final r = await _client.call(WebhookCalls.remove, {'id': h.id});
    if (!mounted) return;
    if (r['ok'] != true) showMessage(errorMessage(r));
    await _load();
  }

  String get _where {
    final address = '${_listen['address'] ?? '127.0.0.1'}';
    return _listen['onlyThisComputer'] == true
        ? 'The hub listens on its own computer only ($address). To call it '
              'from other devices on your private network, choose that '
              'network\'s address on the hub with omni webhook listen.'
        : 'The hub listens on $address, on your private network only.';
  }

  @override
  Widget build(BuildContext context) {
    final hooks = _hooks;
    final hour12 = ref.watch(hour12Provider);
    return ListPage(
      title: 'Webhooks',
      actions: [
        OmniIconAction(
          key: const ValueKey('webhook-add'),
          icon: OmniIcons.add,
          label: 'Add a webhook',
          onPressed: _add,
        ),
      ],
      state: OmniLoad.flags(
        loading: hooks == null && _error == null,
        error: _error,
        onRetry: _load,
      ),
      banners: [
        if (hooks != null && hooks.isNotEmpty && _listen['running'] != true)
          const OmniBanner.warning(
            'The hub is not listening right now. It listens while it runs.',
            key: ValueKey('webhook-not-running'),
          ),
      ],
      children: (context) => [
        Text(
          'Another service calls a webhook\'s address with its token, and the '
          'automations that start on it run. Webhooks run on your hub.',
          style: OmniText.captionOf(context),
        ),
        const SizedBox(height: OmniSpace.sm),
        Text(
          _where,
          key: const ValueKey('webhook-where'),
          style: OmniText.captionOf(context),
        ),
        const SizedBox(height: OmniSpace.md),
        if (hooks != null && hooks.isEmpty)
          const OmniEmptyState(
            key: ValueKey('webhook-empty'),
            icon: OmniIcons.openLink,
            title: 'No webhook yet',
            message:
                'Add one, then start an automation with "Another service '
                'calls in".',
            compact: true,
          ),
        for (final h in hooks ?? const <WebhookView>[])
          OmniListRow(
            key: ValueKey('webhook-${h.id}'),
            icon: OmniIcons.openLink,
            title: h.name,
            subtitle: [
              h.url,
              if (h.lastAt case final at?)
                'last called ${when(at, hour12: hour12)}'
              else
                'not called yet',
            ].join(' · '),
            subtitleLines: 2,
            onTap: () => _copy(h.url, 'Address copied'),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                OmniIconAction(
                  key: ValueKey('webhook-rotate-${h.id}'),
                  icon: OmniIcons.retry,
                  label: 'New token for ${h.name}',
                  onPressed: () => _rotate(h),
                ),
                OmniIconAction(
                  key: ValueKey('webhook-remove-${h.id}'),
                  icon: OmniIcons.delete,
                  label: 'Remove ${h.name}',
                  onPressed: () => _remove(h),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

void _copy(String text, String said) {
  Clipboard.setData(ClipboardData(text: text));
  showMessage(said);
}

/// The webhook's address and token, shown once. The token cannot be read
/// again: a lost one is replaced with New token.
Future<void> showTokenOnce(
  BuildContext context, {
  required String url,
  required String token,
}) => showOmniSheet<void>(
  context,
  dismissible: false,
  builder: (sheet) => SheetTemplate(
    title: 'Copy the token now',
    subtitle: 'You will not see it again',
    primaryLabel: 'Done',
    primaryKey: const ValueKey('webhook-token-done'),
    onPrimary: () => Navigator.of(sheet).pop(),
    children: (context) => [
      const OmniSectionHeader('Address'),
      SelectableText(
        url,
        key: const ValueKey('webhook-url'),
        style: OmniText.body,
      ),
      const SizedBox(height: OmniSpace.sm),
      OmniButton.ghost(
        key: const ValueKey('webhook-copy-url'),
        label: 'Copy the address',
        onPressed: () => _copy(url, 'Address copied'),
      ),
      const OmniSectionHeader('Token'),
      SelectableText(
        token,
        key: const ValueKey('webhook-token'),
        style: OmniText.body.copyWith(fontFamily: 'monospace'),
      ),
      const SizedBox(height: OmniSpace.sm),
      OmniButton.ghost(
        key: const ValueKey('webhook-copy-token'),
        label: 'Copy the token',
        onPressed: () => _copy(token, 'Token copied'),
      ),
      const SizedBox(height: OmniSpace.md),
      Text(
        'The service sends it in the header Authorization: Bearer and the '
        'token. Keep it like a password.',
        style: OmniText.captionOf(context),
      ),
    ],
  ),
);
