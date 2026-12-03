part of 'pickers.dart';

// The parts the engine runs that the editor gained with automation depth:
// the sun window, a check on what the trigger brought, Not, a message on
// a broker topic (as a trigger and as a step), and a webhook trigger.

ShareApi _shareApi(BuildContext context) => ShareApi(
  ProviderScope.containerOf(context, listen: false).read(engineClientProvider),
);

/// How far one end of the sun window moves: earlier, on time or later.
enum _Shift { earlier, onTime, later }

_Shift _shiftOf(int minutes) => minutes == 0
    ? _Shift.onTime
    : minutes < 0
    ? _Shift.earlier
    : _Shift.later;

/// One end of the sun window: earlier, on time or later, and by how much.
class _SunEnd {
  _SunEnd(int minutes)
    : shift = _shiftOf(minutes),
      amount = TextEditingController(
        text: minutes == 0 ? '30' : '${minutes.abs()}',
      );

  _Shift shift;
  final TextEditingController amount;

  /// The offset in minutes, or null when the amount is not 1 to 720.
  int? get minutes {
    if (shift == _Shift.onTime) return 0;
    final m = int.tryParse(amount.text.trim());
    if (m == null || m < 1 || m > 720) return null;
    return shift == _Shift.earlier ? -m : m;
  }

  List<Widget> controls(String id, String label, StateSetter setState) => [
    OmniSectionHeader(label),
    OmniSegmented<_Shift>(
      key: ValueKey('$id-shift'),
      segments: [
        OmniSegment(_Shift.earlier, 'Earlier', key: ValueKey('$id-earlier')),
        OmniSegment(_Shift.onTime, 'On time', key: ValueKey('$id-on-time')),
        OmniSegment(_Shift.later, 'Later', key: ValueKey('$id-later')),
      ],
      selected: shift,
      onChanged: (v) => setState(() => shift = v),
    ),
    if (shift != _Shift.onTime)
      Padding(
        padding: const EdgeInsets.only(top: OmniSpace.sm),
        child: LabelledField(
          key: ValueKey('$id-minutes'),
          label: 'Minutes',
          controller: amount,
          number: true,
          onChanged: (_) => setState(() {}),
        ),
      ),
  ];
}

/// Only while it is dark (after sunset, before sunrise) or light, at home,
/// with each end moved by up to 12 hours. It moves with the seasons.
Future<SunCondition?> sunConditionForm(
  BuildContext context, [
  SunCondition? current,
]) async {
  final scope = ProviderScope.containerOf(context, listen: false);
  final engine = scope.read(engineClientProvider);
  final hour12 = scope.read(hour12Provider);
  final today = await _sunToday(engine, hour12: hour12);
  if (!context.mounted) return null;
  var dark = current?.dark ?? true;
  final start = _SunEnd(current?.afterOffset ?? 0);
  final end = _SunEnd(current?.beforeOffset ?? 0);
  return showFormSheet<SunCondition>(
    context,
    owns: [start.amount, end.amount],
    title: 'While it is dark or light',
    subtitle: 'At home, from sunrise and sunset each day.',
    result: () {
      if (today == null) return null;
      final after = start.minutes, before = end.minutes;
      if (after == null || before == null) return null;
      return SunCondition(
        after: dark ? 'sunset' : 'sunrise',
        afterOffset: after,
        beforeOffset: before,
      );
    },
    whyNot: () =>
        today == null ? 'Set where home is first' : 'Minutes are 1 to 720',
    build: (context, setState) => [
      if (today == null) ...[
        const OmniBanner.info(
          'This needs to know where home is, for its sunrise and sunset.',
          key: ValueKey('sun-window-no-home'),
        ),
        OmniButton.ghost(
          key: const ValueKey('sun-window-home-location'),
          label: 'Set where home is',
          icon: OmniIcons.place,
          onPressed: () => _push<void>(context, const HomeLocationPage()),
        ),
      ] else ...[
        ChoiceRow(
          key: const ValueKey('sun-window-dark'),
          title: 'After sunset, before sunrise',
          subtitle: 'Today from ${today.sunset} to ${today.sunrise}',
          icon: OmniIcons.sun,
          selected: dark,
          onTap: () => setState(() => dark = true),
        ),
        ChoiceRow(
          key: const ValueKey('sun-window-light'),
          title: 'After sunrise, before sunset',
          subtitle: 'Today from ${today.sunrise} to ${today.sunset}',
          icon: OmniIcons.sun,
          selected: !dark,
          onTap: () => setState(() => dark = false),
        ),
        ...start.controls(
          'sun-window-start',
          dark ? 'Starts at sunset' : 'Starts at sunrise',
          setState,
        ),
        ...end.controls(
          'sun-window-end',
          dark ? 'Ends at sunrise' : 'Ends at sunset',
          setState,
        ),
      ],
    ],
  );
}

/// A check on what the trigger brought: a message's text or a value in
/// it, or the new value of a state. `{"msg": "payload.temp", "op": ">",
/// "value": 28}`.
Future<CompareCondition?> messageConditionForm(
  BuildContext context, [
  CompareCondition? current,
]) {
  final part = TextEditingController(text: current?.ref ?? 'payload');
  final value = TextEditingController(
    text: current == null || current.value is Map
        ? ''
        : valueText(current.value),
  );
  var op = current?.op ?? '==';
  const ops = {
    '==': 'is',
    '!=': 'is not',
    '>': 'above',
    '<': 'below',
    '>=': 'at least',
    '<=': 'at most',
  };
  final path = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)*$');
  return showFormSheet(
    context,
    owns: [part, value],
    title: 'What the trigger brought',
    subtitle:
        'A message\'s text is payload, a value inside it payload.name, '
        'and a new state value.',
    result: () {
      final ref = part.text.trim();
      if (!path.hasMatch(ref) || value.text.trim().isEmpty) return null;
      final v = wordValue(value.text);
      if (const {'>', '<', '>=', '<='}.contains(op) && v is! num) return null;
      return CompareCondition('msg', ref, op, v);
    },
    whyNot: () => const {'>', '<', '>=', '<='}.contains(op)
        ? 'Above and below need a number'
        : 'Say which part and its value',
    build: (context, setState) => [
      LabelledField(
        key: const ValueKey('msg-part'),
        label: 'Which part',
        hint: 'payload.temperature',
        controller: part,
        onChanged: (_) => setState(() {}),
      ),
      Wrap(
        spacing: OmniSpace.sm,
        children: [
          for (final suggestion in const ['payload', 'value', 'topic'])
            OmniFilterChip(
              key: ValueKey('msg-part-$suggestion'),
              label: suggestion,
              selected: part.text.trim() == suggestion,
              onTap: () => setState(() => part.text = suggestion),
            ),
        ],
      ),
      const SizedBox(height: OmniSpace.sm),
      OmniSegmented<String>(
        key: const ValueKey('msg-op'),
        segments: [
          for (final MapEntry(key: o, value: label) in ops.entries)
            if (!o.endsWith('=') || o == '==' || o == '!=' || o == op)
              OmniSegment(o, label, key: ValueKey('msg-op-$o')),
        ],
        selected: op,
        onChanged: (v) => setState(() => op = v),
      ),
      const SizedBox(height: OmniSpace.sm),
      LabelledField(
        key: const ValueKey('msg-value'),
        label: 'Value',
        hint: 'on, off, 30 or a word',
        controller: value,
        onChanged: (_) => setState(() {}),
      ),
    ],
  );
}

/// Not: holds when the condition picked next does not.
Future<NotCondition?> notConditionForm(
  BuildContext context,
  RuleWords words, [
  NotCondition? current,
]) async {
  final inner = current == null
      ? await pickCondition(context, words)
      : await editCondition(context, words, current.inner);
  if (inner == null) return null;
  return NotCondition(inner);
}

/// Which broker a message part uses: the one picked, or the default when
/// only one is set up.
class _BrokerPick {
  _BrokerPick(this.brokers, String? current)
    : id =
          current ??
          brokers.where((b) => b.isDefault).firstOrNull?.id ??
          (brokers.length == 1 ? brokers.single.id : null);

  final List<BrokerChoice> brokers;
  String? id;

  /// What the part saves: no broker for the default or only one.
  String? get saved {
    final picked = brokers.where((b) => b.id == id).firstOrNull;
    if (picked == null || picked.isDefault || brokers.length == 1) return null;
    return picked.id;
  }

  bool get ready => brokers.isNotEmpty && id != null;

  List<Widget> rows(StateSetter setState) => [
    if (brokers.isEmpty)
      const OmniBanner.info(
        'Add a message broker first, in Settings. Then come back.',
        key: ValueKey('mqtt-no-broker'),
      )
    else if (brokers.length > 1) ...[
      const OmniSectionHeader('Broker'),
      for (final b in brokers)
        ChoiceRow(
          key: ValueKey('mqtt-broker-${b.id}'),
          title: b.name,
          subtitle: b.isDefault ? 'The default' : null,
          icon: OmniIcons.server,
          selected: b.id == id,
          onTap: () => setState(() => id = b.id),
        ),
    ],
  ];
}

final _topicFilter = RegExp(r'^(\+|#|[^+#/]*)(/(\+|#|[^+#/]*))*$');

/// Whether [topic] is a topic filter: `+` a whole level, `#` only at the
/// end.
bool validTopicFilter(String topic) {
  if (topic.isEmpty || !_topicFilter.hasMatch(topic)) return false;
  final hash = topic.indexOf('#');
  return hash < 0 || hash == topic.length - 1;
}

/// What a message trigger listens for beyond its topic.
enum _MessageMatch { any, text, value }

/// A message arrives on a broker topic, with `+` and `#`, optionally only
/// with a given text or a value at a path inside it.
Future<MqttTrigger?> mqttTriggerForm(
  BuildContext context, [
  MqttTrigger? current,
]) async {
  final brokers = (await _shareApi(context).brokers()).or(const []);
  if (!context.mounted) return null;
  final broker = _BrokerPick(brokers, current?.broker);
  final topic = TextEditingController(text: current?.topic ?? '');
  final payload = TextEditingController(text: current?.payload ?? '');
  final path = TextEditingController(text: current?.path ?? '');
  final value = TextEditingController(
    text: current?.hasValue == true ? valueText(current!.value) : '',
  );
  var match = current?.path != null
      ? _MessageMatch.value
      : current?.payload != null
      ? _MessageMatch.text
      : _MessageMatch.any;
  final pathPattern = RegExp(r'^[A-Za-z0-9_]+(\.[A-Za-z0-9_]+)*$');
  return showFormSheet<MqttTrigger>(
    context,
    owns: [topic, payload, path, value],
    title: 'A message arrives',
    subtitle: 'On a topic of your message broker.',
    result: () {
      final t = topic.text.trim();
      if (!broker.ready || !validTopicFilter(t)) return null;
      switch (match) {
        case _MessageMatch.any:
          return MqttTrigger(t, broker: broker.saved);
        case _MessageMatch.text:
          if (payload.text.isEmpty) return null;
          return MqttTrigger(t, broker: broker.saved, payload: payload.text);
        case _MessageMatch.value:
          final p = path.text.trim();
          if (!pathPattern.hasMatch(p)) return null;
          final v = value.text.trim();
          return MqttTrigger(
            t,
            broker: broker.saved,
            path: p,
            value: v.isEmpty ? null : wordValue(v),
            hasValue: v.isNotEmpty,
          );
      }
    },
    whyNot: () => !broker.ready
        ? 'Add a broker first'
        : !validTopicFilter(topic.text.trim())
        ? 'Type a topic. + is one level, # the rest at the end'
        : 'Fill in what the message must have',
    build: (context, setState) => [
      ...broker.rows(setState),
      LabelledField(
        key: const ValueKey('mqtt-topic'),
        label: 'Topic',
        hint: 'home/+/temperature',
        controller: topic,
        onChanged: (_) => setState(() {}),
      ),
      Text(
        '+ stands for one level of the topic, # for everything after it.',
        style: OmniText.captionOf(context),
      ),
      const OmniSectionHeader('Only when'),
      ChoiceRow(
        key: const ValueKey('mqtt-match-any'),
        title: 'Any message',
        selected: match == _MessageMatch.any,
        onTap: () => setState(() => match = _MessageMatch.any),
      ),
      ChoiceRow(
        key: const ValueKey('mqtt-match-text'),
        title: 'The message says',
        subtitle: 'exactly this text',
        selected: match == _MessageMatch.text,
        onTap: () => setState(() => match = _MessageMatch.text),
      ),
      if (match == _MessageMatch.text)
        LabelledField(
          key: const ValueKey('mqtt-payload'),
          label: 'Text',
          hint: 'ON',
          controller: payload,
          onChanged: (_) => setState(() {}),
        ),
      ChoiceRow(
        key: const ValueKey('mqtt-match-value'),
        title: 'A value inside it',
        subtitle: 'for a message of named values',
        selected: match == _MessageMatch.value,
        onTap: () => setState(() => match = _MessageMatch.value),
      ),
      if (match == _MessageMatch.value) ...[
        LabelledField(
          key: const ValueKey('mqtt-path'),
          label: 'Which value',
          hint: 'state.temperature',
          controller: path,
          onChanged: (_) => setState(() {}),
        ),
        LabelledField(
          key: const ValueKey('mqtt-value'),
          label: 'Is (optional)',
          hint: 'Leave empty for any value',
          controller: value,
          onChanged: (_) => setState(() {}),
        ),
      ],
    ],
  );
}

/// Another service calls one of the hub's webhooks.
Future<WebhookTrigger?> webhookTriggerForm(
  BuildContext context, [
  WebhookTrigger? current,
]) async {
  final webhooks = (await _shareApi(context).webhooks()).or(const []);
  if (!context.mounted) return null;
  var id = current?.id ?? (webhooks.length == 1 ? webhooks.single.id : null);
  return showFormSheet<WebhookTrigger>(
    context,
    title: 'Another service calls in',
    subtitle:
        'Runs on the hub only: the hub is what listens, and each webhook '
        'has its own secret.',
    result: () => id == null ? null : WebhookTrigger(id!),
    whyNot: () => webhooks.isEmpty ? 'Make a webhook first' : 'Pick one',
    build: (context, setState) => [
      if (webhooks.isEmpty)
        const OmniBanner.info(
          'There is no webhook yet. Make one on the hub, in Settings, then '
          'come back.',
          key: ValueKey('webhook-none'),
        ),
      for (final w in webhooks)
        ChoiceRow(
          key: ValueKey('webhook-${w.id}'),
          title: w.name,
          icon: AutomationIcons.web,
          selected: w.id == id,
          onTap: () => setState(() => id = w.id),
        ),
    ],
  );
}

/// How sure a sent message is to arrive, in plain words.
const _qosWords = {0: 'At most once', 1: 'At least once', 2: 'Exactly once'};

/// Sends a message on a broker topic, the text able to use values from
/// the trigger and earlier steps.
Future<PublishStep?> publishForm(
  BuildContext context, [
  PublishStep? current,
  TokenSource? tokens,
]) async {
  final brokers = (await _shareApi(context).brokers()).or(const []);
  if (!context.mounted) return null;
  final broker = _BrokerPick(brokers, current?.broker);
  final topic = TokenController(text: current?.topic ?? '');
  final payload = TokenController(
    text: switch (current?.payload) {
      null => '',
      final String s => s,
      final other => jsonEncode(other),
    },
  );
  var retain = current?.retain ?? false;
  var qos = current?.qos ?? 1;
  return showFormSheet<PublishStep>(
    context,
    owns: [topic, payload],
    title: 'Send a message',
    subtitle: 'On a topic of your message broker.',
    result: () {
      final t = topic.text.trim();
      if (!broker.ready || t.isEmpty || t.contains('+') || t.contains('#')) {
        return null;
      }
      return PublishStep(
        t,
        payload: payload.text.isEmpty ? null : payload.text,
        retain: retain,
        qos: qos,
        broker: broker.saved,
      );
    },
    whyNot: () =>
        !broker.ready ? 'Add a broker first' : 'Type a topic, without + or #',
    build: (context, setState) => [
      ...broker.rows(setState),
      TokenField(
        key: const ValueKey('publish-topic'),
        id: 'publish-topic',
        label: 'Topic',
        hint: 'home/hall/light/set',
        controller: topic,
        source: tokens,
        onChanged: (_) => setState(() {}),
      ),
      TokenField(
        key: const ValueKey('publish-payload'),
        id: 'publish-payload',
        label: 'Message (optional)',
        hint: 'ON',
        controller: payload,
        source: tokens,
        onChanged: (_) => setState(() {}),
      ),
      OmniListRow(
        key: const ValueKey('publish-retain'),
        title: 'Keep it on the broker',
        subtitle: 'So whatever listens later gets it too.',
        onTap: () => setState(() => retain = !retain),
        trailing: Switch(
          value: retain,
          onChanged: (v) => setState(() => retain = v),
        ),
      ),
      const OmniSectionHeader('Delivery'),
      OmniSegmented<int>(
        key: const ValueKey('publish-qos'),
        segments: [
          for (final MapEntry(key: q, value: label) in _qosWords.entries)
            OmniSegment(q, label, key: ValueKey('publish-qos-$q')),
        ],
        selected: qos,
        onChanged: (v) => setState(() => qos = v),
      ),
    ],
  );
}
