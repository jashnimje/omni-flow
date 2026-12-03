import 'dart:async';
import 'dart:convert';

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

/// Settings, Message brokers: the MQTT brokers automations listen and send
/// on, each opening its topic browser.
class MqttBrokersPage extends ConsumerStatefulWidget {
  const MqttBrokersPage({super.key});

  @override
  ConsumerState<MqttBrokersPage> createState() => _MqttBrokersPageState();
}

class _MqttBrokersPageState extends ConsumerState<MqttBrokersPage> {
  List<BrokerView>? _brokers;
  String? _error;
  StreamSubscription<Json>? _changes;

  @override
  void initState() {
    super.initState();
    _load();
    _changes = ref
        .read(engineClientProvider)
        .events
        .where((e) => e['event'] == MqttCalls.brokersChanged)
        .listen((_) => _load());
  }

  @override
  void dispose() {
    _changes?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final r = await ref.read(engineClientProvider).call(MqttCalls.brokerList);
    if (!mounted) return;
    setState(() {
      if (r['ok'] == true) {
        _brokers = [
          for (final b in r['brokers'] as List? ?? const [])
            if (b is Map) BrokerView(Map<String, Object?>.from(b)),
        ];
        _error = null;
      } else {
        _error = errorMessage(r);
      }
    });
  }

  Future<void> _add() async {
    final saved = await editBroker(context, ref);
    if (saved) await _load();
  }

  static String _status(BrokerView b) {
    if (b.problem case final p?) return p;
    final parts = [
      b.address,
      if (b.isDefault) 'used when a rule names none',
      if (b.connected) 'connected',
    ];
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final brokers = _brokers;
    return ListPage(
      title: 'Message brokers',
      actions: [
        OmniIconAction(
          key: const ValueKey('mqtt-add'),
          icon: OmniIcons.add,
          label: 'Add a broker',
          onPressed: _add,
        ),
      ],
      state: OmniLoad.flags(
        loading: brokers == null && _error == null,
        error: _error,
        isEmpty: brokers?.isEmpty ?? false,
        onRetry: _load,
      ),
      empty: OmniEmptyState(
        key: const ValueKey('mqtt-empty'),
        icon: OmniIcons.hub,
        title: 'No broker yet',
        message:
            'A broker passes short messages between devices on your network. '
            'Add yours to start automations from its messages, send them, '
            'and see every topic.',
        action: OmniButton(
          key: const ValueKey('mqtt-empty-add'),
          label: 'Add a broker',
          icon: OmniIcons.add,
          onPressed: _add,
          expand: false,
        ),
      ),
      children: (context) => [
        Text(
          'Automations listen and send on these. Open one to see its topics.',
          style: OmniText.captionOf(context),
        ),
        const SizedBox(height: OmniSpace.md),
        for (final b in brokers ?? const <BrokerView>[])
          OmniListRow(
            key: ValueKey('mqtt-broker-${b.id}'),
            icon: OmniIcons.hub,
            title: b.name,
            subtitle: _status(b),
            subtitleLines: 2,
            dot: b.problem != null
                ? StatusKind.problem
                : b.connected
                ? StatusKind.online
                : null,
            chevron: true,
            onTap: () async {
              await Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => MqttBrowserPage(broker: b),
                ),
              );
              await _load();
            },
          ),
      ],
    );
  }
}

/// The sheet that adds a broker, or changes [broker]. True once saved.
Future<bool> editBroker(
  BuildContext context,
  WidgetRef ref, {
  BrokerView? broker,
}) async {
  final name = TextEditingController(text: broker?.name ?? '');
  final host = TextEditingController(text: broker?.host ?? '');
  final port = TextEditingController(
    text: broker == null ? '' : '${broker.port}',
  );
  final user = TextEditingController(text: broker?.username ?? '');
  final password = TextEditingController();
  var tls = broker?.tls ?? false;
  var isDefault = broker?.isDefault ?? false;
  final portValue = RegExp(r'^\d{1,5}$');
  final picked = await showFormSheet<Json>(
    context,
    owns: [name, host, port, user, password],
    title: broker == null ? 'Add a broker' : 'Change ${broker.name}',
    subtitle: 'Its address on your network, and the user it asks for',
    doneLabel: 'Save',
    result: () {
      if (name.text.trim().isEmpty || host.text.trim().isEmpty) return null;
      final p = port.text.trim();
      if (p.isNotEmpty && !portValue.hasMatch(p)) return null;
      return {
        'id': ?broker?.id,
        'name': name.text.trim(),
        'host': host.text.trim(),
        if (p.isNotEmpty) 'port': int.parse(p),
        'username': user.text.trim(),
        'tls': tls,
        if (isDefault) 'isDefault': true,
      };
    },
    whyNot: () => name.text.trim().isEmpty
        ? 'Give it a name'
        : host.text.trim().isEmpty
        ? 'Say its address'
        : 'The port is a number, like 1883',
    build: (context, setState) => [
      LabelledField(
        key: const ValueKey('mqtt-name'),
        label: 'Name',
        hint: 'Home broker',
        controller: name,
        onChanged: (_) => setState(() {}),
        autofocus: broker == null,
      ),
      LabelledField(
        key: const ValueKey('mqtt-host'),
        label: 'Address',
        hint: '192.168.1.20',
        controller: host,
        onChanged: (_) => setState(() {}),
      ),
      LabelledField(
        key: const ValueKey('mqtt-port'),
        label: 'Port',
        hint: tls ? '8883' : '1883',
        controller: port,
        number: true,
        onChanged: (_) => setState(() {}),
      ),
      LabelledField(
        key: const ValueKey('mqtt-user'),
        label: 'User name',
        hint: 'Leave empty if it asks for none',
        controller: user,
        onChanged: (_) => setState(() {}),
      ),
      if (user.text.trim().isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: OmniSpace.sm),
          child: TextField(
            key: const ValueKey('mqtt-password'),
            controller: password,
            obscureText: true,
            decoration: InputDecoration(
              labelText: 'Password',
              hintText: broker?.hasPassword ?? false
                  ? 'Kept. Type a new one to change it'
                  : null,
            ),
            onChanged: (_) => setState(() {}),
          ),
        ),
      OmniListRow(
        key: const ValueKey('mqtt-tls'),
        title: 'Encrypted connection',
        subtitle: 'When the broker asks for it, usually on port 8883',
        trailing: Switch(value: tls, onChanged: (v) => setState(() => tls = v)),
      ),
      OmniListRow(
        key: const ValueKey('mqtt-default'),
        title: 'Use when a rule names none',
        divider: false,
        trailing: Switch(
          value: isDefault,
          onChanged: (v) => setState(() => isDefault = v),
        ),
      ),
    ],
  );
  if (picked == null || !context.mounted) return false;
  final client = ref.read(engineClientProvider);
  final r = await client.call(MqttCalls.brokerSave, picked);
  if (r['ok'] != true) {
    showMessage(errorMessage(r));
    return false;
  }
  final id = '${(r['broker'] as Map?)?['id'] ?? broker?.id}';
  if (password.text.isNotEmpty ||
      (picked['username'] == '' && broker != null)) {
    final p = await client.call(MqttCalls.brokerPassword, {
      'id': id,
      'password': picked['username'] == '' ? '' : password.text,
    });
    if (p['ok'] != true) showMessage(errorMessage(p));
  }
  return true;
}

/// One level of the topic tree: the topics under it, and the topic itself
/// when a message came on it.
class _Level {
  _Level(this.name, this.path);

  final String name;
  final String path;
  TopicView? topic;
  var below = 0;
}

/// A broker's topics as they arrive, a level at a time, with what was last
/// sent on each. Send a message from here, or clear one the broker keeps.
/// It watches every topic while open, and stops when closed.
class MqttBrowserPage extends ConsumerStatefulWidget {
  const MqttBrowserPage({super.key, required this.broker});

  final BrokerView broker;

  @override
  ConsumerState<MqttBrowserPage> createState() => _MqttBrowserPageState();
}

class _MqttBrowserPageState extends ConsumerState<MqttBrowserPage> {
  List<TopicView> _topics = const [];
  var _loading = true;
  String? _problem;
  var _connected = false;
  final _path = <String>[];
  final _search = TextEditingController();
  StreamSubscription<Json>? _messages;
  Timer? _again;
  late final _client = ref.read(engineClientProvider);

  String get _id => widget.broker.id;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _messages?.cancel();
    _again?.cancel();
    _search.dispose();
    unawaited(_client.call(MqttCalls.browseStop, {'broker': _id}));
    super.dispose();
  }

  Future<void> _start() async {
    setState(() {
      _loading = true;
      _problem = null;
    });
    _messages ??= _client.events
        .where((e) => e['event'] == MqttCalls.message && e['broker'] == _id)
        .listen(
          (_) => _again ??= Timer(const Duration(milliseconds: 700), () {
            _again = null;
            _read();
          }),
        );
    final r = await _client.call(MqttCalls.browseStart, {'broker': _id});
    if (!mounted) return;
    setState(() {
      _connected = r['connected'] == true;
      _problem = r['ok'] == true ? r['problem'] as String? : errorMessage(r);
    });
    await _read();
  }

  Future<void> _read() async {
    final r = await _client.call(MqttCalls.browseTree, {'broker': _id});
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (r['ok'] == true) {
        _connected = r['connected'] == true;
        _topics = [
          for (final t in r['topics'] as List? ?? const [])
            if (t is Map) TopicView(Map<String, Object?>.from(t)),
        ];
      }
    });
  }

  /// The levels right under the current path.
  List<_Level> _levels() {
    final prefix = _path.isEmpty ? '' : '${_path.join('/')}/';
    final out = <String, _Level>{};
    for (final t in _topics) {
      if (prefix.isNotEmpty && !t.topic.startsWith(prefix)) continue;
      final rest = t.topic.substring(prefix.length);
      final slash = rest.indexOf('/');
      final name = slash < 0 ? rest : rest.substring(0, slash);
      final level = out.putIfAbsent(name, () => _Level(name, '$prefix$name'));
      if (slash < 0) {
        level.topic = t;
      } else {
        level.below++;
      }
    }
    return out.values.toList()..sort((a, b) => a.name.compareTo(b.name));
  }

  Future<void> _publish([String? topic]) async {
    final topicField = TextEditingController(text: topic ?? '');
    final message = TextEditingController();
    var retain = false;
    var qos = 1;
    final picked = await showFormSheet<Json>(
      context,
      owns: [topicField, message],
      title: 'Send a message',
      subtitle: 'On ${widget.broker.name}',
      doneLabel: 'Send',
      result: () {
        final t = topicField.text.trim();
        if (t.isEmpty || t.contains('+') || t.contains('#')) return null;
        return {
          'broker': _id,
          'topic': t,
          'payload': message.text,
          if (retain) 'retain': true,
          'qos': qos,
        };
      },
      whyNot: () => topicField.text.trim().isEmpty
          ? 'Say the topic'
          : 'A message goes to one topic, so no + or #',
      build: (context, setState) => [
        LabelledField(
          key: const ValueKey('mqtt-send-topic'),
          label: 'Topic',
          hint: 'home/lamp/set',
          controller: topicField,
          onChanged: (_) => setState(() {}),
          autofocus: topic == null,
        ),
        LabelledField(
          key: const ValueKey('mqtt-send-message'),
          label: 'Message',
          hint: 'on, 21.5 or {"on": true}',
          controller: message,
          onChanged: (_) => setState(() {}),
          autofocus: topic != null,
        ),
        OmniListRow(
          key: const ValueKey('mqtt-send-retain'),
          title: 'Keep it on the broker',
          subtitle: 'Devices that start later get it too',
          trailing: Switch(
            value: retain,
            onChanged: (v) => setState(() => retain = v),
          ),
        ),
        const OmniSectionHeader('Delivery'),
        OmniSegmented<int>(
          key: const ValueKey('mqtt-send-qos'),
          segments: const [
            OmniSegment(0, 'At most once'),
            OmniSegment(1, 'At least once'),
            OmniSegment(2, 'Exactly once'),
          ],
          selected: qos,
          onChanged: (v) => setState(() => qos = v),
        ),
      ],
    );
    if (picked == null || !mounted) return;
    final r = await _client.call(MqttCalls.publish, picked);
    if (!mounted) return;
    showMessage(
      r['ok'] == true ? 'Sent on ${picked['topic']}' : errorMessage(r),
    );
  }

  Future<void> _clear(TopicView t) async {
    final ok = await confirm(
      context,
      title: 'Clear the kept message?',
      body:
          'The broker stops keeping the last message on ${t.topic}. Devices '
          'that start later no longer get it.',
      action: 'Clear',
      destructive: true,
    );
    if (!ok || !mounted) return;
    final r = await _client.call(MqttCalls.retainedClear, {
      'broker': _id,
      'topic': t.topic,
    });
    if (!mounted) return;
    if (r['ok'] != true) showMessage(errorMessage(r));
    await _read();
  }

  static String _pretty(String payload) {
    try {
      return const JsonEncoder.withIndent('  ').convert(jsonDecode(payload));
    } on FormatException {
      return payload;
    }
  }

  Future<void> _open(TopicView t) async {
    final hour12 = ref.read(hour12Provider);
    await showOmniSheet<void>(
      context,
      builder: (sheet) => SheetTemplate(
        title: t.topic,
        subtitle: [
          if (t.at case final at?) 'Last ${when(at, hour12: hour12)}',
          '${t.count} ${t.count == 1 ? 'message' : 'messages'}',
          if (t.retained) 'kept on the broker',
        ].join(' · '),
        primaryLabel: 'Send a message here',
        primaryKey: const ValueKey('mqtt-topic-send'),
        onPrimary: () {
          Navigator.of(sheet).pop();
          _publish(t.topic);
        },
        secondaryLabel: t.retained ? 'Clear the kept message' : null,
        onSecondary: t.retained
            ? () {
                Navigator.of(sheet).pop();
                _clear(t);
              }
            : null,
        children: (context) => [
          SelectableText(
            t.payload.isEmpty ? '(empty)' : _pretty(t.payload),
            key: const ValueKey('mqtt-topic-payload'),
            style: OmniText.body.copyWith(fontFamily: 'monospace'),
          ),
          const SizedBox(height: OmniSpace.md),
          OmniButton.ghost(
            key: const ValueKey('mqtt-topic-copy'),
            label: 'Copy the message',
            onPressed: () {
              Clipboard.setData(ClipboardData(text: t.payload));
              showMessage('Copied');
            },
          ),
        ],
      ),
    );
  }

  Widget _row(_Level l) {
    final t = l.topic;
    final below = l.below == 0
        ? null
        : '${l.below} ${l.below == 1 ? 'topic' : 'topics'} inside';
    final value = t == null
        ? null
        : t.payload.isEmpty
        ? '(empty)'
        : t.payload.replaceAll('\n', ' ');
    return OmniListRow(
      key: ValueKey('mqtt-level-${l.path}'),
      icon: l.below > 0 ? OmniIcons.storage : OmniIcons.packets,
      title: l.name.isEmpty ? '(no name)' : l.name,
      subtitle: [?value, ?below, if (t?.retained ?? false) 'kept'].join(' · '),
      subtitleLines: 2,
      chevron: l.below > 0,
      onTap: () {
        if (l.below > 0) {
          setState(() => _path.add(l.name));
        } else if (t != null) {
          _open(t);
        }
      },
      onLongPress: t == null ? null : () => _open(t),
    );
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final found = query.isEmpty
        ? const <TopicView>[]
        : [
            for (final t in _topics)
              if (t.topic.toLowerCase().contains(query)) t,
          ];
    final levels = _levels();
    return ListPage(
      title: widget.broker.name,
      actions: [
        OmniIconAction(
          key: const ValueKey('mqtt-send'),
          icon: OmniIcons.upload,
          label: 'Send a message',
          onPressed: _connected ? _publish : null,
        ),
        OmniIconAction(
          key: const ValueKey('mqtt-edit'),
          icon: OmniIcons.edit,
          label: 'Change this broker',
          onPressed: () async {
            if (await editBroker(context, ref, broker: widget.broker)) {
              await _start();
            }
          },
        ),
        OmniIconAction(
          key: const ValueKey('mqtt-remove'),
          icon: OmniIcons.delete,
          label: 'Remove this broker',
          onPressed: () async {
            final ok = await confirm(
              context,
              title: 'Remove ${widget.broker.name}?',
              body:
                  'Its password goes too. Automations that listen or send on '
                  'it stop working until you add it again.',
              action: 'Remove',
              destructive: true,
            );
            if (!ok || !context.mounted) return;
            final r = await _client.call(MqttCalls.brokerRemove, {'id': _id});
            if (!context.mounted) return;
            if (r['ok'] != true) {
              showMessage(errorMessage(r));
              return;
            }
            Navigator.of(context).pop();
          },
        ),
      ],
      search: TextField(
        key: const ValueKey('mqtt-search'),
        controller: _search,
        decoration: const InputDecoration(hintText: 'Find a topic'),
        onChanged: (_) => setState(() {}),
      ),
      banners: [
        if (_problem case final p?)
          OmniBanner.error(
            p,
            key: const ValueKey('mqtt-problem'),
            actionLabel: 'Try again',
            onAction: _start,
          ),
      ],
      state: OmniLoad.flags(
        loading: _loading,
        isEmpty: _topics.isEmpty && _problem == null,
      ),
      empty: OmniEmptyState(
        key: const ValueKey('mqtt-no-topics'),
        icon: OmniIcons.packets,
        title: _connected ? 'Listening' : 'Not connected',
        message: _connected
            ? 'Topics show here as messages arrive.'
            : 'OmniFlow could not reach this broker.',
        compact: true,
      ),
      children: (context) => [
        Text(
          _connected
              ? 'Connected. Every topic shows as its messages arrive.'
              : 'Not connected.',
          key: const ValueKey('mqtt-status'),
          style: OmniText.captionOf(context),
        ),
        const SizedBox(height: OmniSpace.sm),
        if (query.isNotEmpty) ...[
          OmniSectionHeader('Found', trailingText: '${found.length}'),
          for (final t in found)
            OmniListRow(
              key: ValueKey('mqtt-found-${t.topic}'),
              icon: OmniIcons.packets,
              title: t.topic,
              subtitle: t.payload.isEmpty ? '(empty)' : t.payload,
              onTap: () => _open(t),
            ),
          if (found.isEmpty)
            const OmniEmptyState(
              icon: OmniIcons.search,
              title: 'Nothing matches',
              compact: true,
            ),
        ] else ...[
          if (_path.isNotEmpty)
            OmniListRow(
              key: const ValueKey('mqtt-up'),
              icon: OmniIcons.back,
              title:
                  'Up to ${_path.length == 1 ? 'all topics' : _path[_path.length - 2]}',
              subtitle: _path.join('/'),
              onTap: () => setState(() => _path.removeLast()),
            ),
          for (final l in levels) _row(l),
        ],
      ],
    );
  }
}
