import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../api/security_calls.dart';
import '../../state/providers.dart';
import '../design/design.dart';
import '../home/home_data.dart' show summariesProvider;

final securityApiProvider = Provider<SecurityApi>(
  (ref) => SecurityApi(ref.watch(engineClientProvider)),
);

/// The security mode, read again whenever it moves or the things change.
/// Null when the engine has none.
class SecurityNotifier extends AsyncNotifier<SecurityStatus?> {
  @override
  Future<SecurityStatus?> build() async {
    final sub = ref
        .watch(engineClientProvider)
        .events
        .where(
          (e) =>
              e['event'] == SecurityCalls.changed ||
              e['event'] == deviceChangedEvent,
        )
        .listen((_) => refresh());
    ref.onDispose(sub.cancel);
    return _load();
  }

  Future<SecurityStatus?> _load() async {
    final r = await ref.read(securityApiProvider).get();
    return r['ok'] == true ? SecurityStatus.fromJson(r) : null;
  }

  Future<void> refresh() async {
    final next = await _load();
    if (ref.mounted) state = AsyncData(next);
  }
}

final securityProvider =
    AsyncNotifierProvider<SecurityNotifier, SecurityStatus?>(
      SecurityNotifier.new,
    );

/// The Settings row that opens [SecurityPage], saying the state.
class SecuritySettingsRow extends ConsumerWidget {
  const SecuritySettingsRow({super.key, this.divider = true});

  final bool divider;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(securityProvider).value;
    return OmniListRow(
      key: const ValueKey('settings-security'),
      icon: OmniIcons.permissions,
      title: 'Security setup',
      subtitle: status == null
          ? 'Arm the home when you leave'
          : status.sensors.isEmpty
          ? 'Not set up. Tap to choose sensors'
          : status.words,
      dot: status == null || status.disarmed
          ? null
          : status.alarm || status.waiting
          ? StatusKind.problem
          : StatusKind.online,
      chevron: true,
      divider: divider,
      onTap: () => Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => const SecurityPage())),
    );
  }
}

/// Security: arm away, arm at home and disarm in front, the state in plain
/// words with the delay counting down, and which sensors and sirens it uses
/// behind a section.
class SecurityPage extends ConsumerWidget {
  const SecurityPage({super.key});

  static const _kindTitles = {
    'motion': 'Motion',
    'door': 'Doors and windows',
    'binary': 'Other sensors',
  };

  Future<void> _call(
    WidgetRef ref,
    Future<Map<String, Object?>> Function(SecurityApi api) call,
  ) async {
    final r = await call(ref.read(securityApiProvider));
    if (r['ok'] != true) showMessage(errorMessage(r));
    await ref.read(securityProvider.notifier).refresh();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(securityProvider);
    final status = value.value;
    return FormPage.instant(
      title: 'Security',
      state: OmniLoad.of(
        value,
        isEmpty: (s) => s == null,
        onRetry: () => ref.invalidate(securityProvider),
      ),
      children: (context) {
        final s = status!;
        return [
          _StateCard(s),
          const SizedBox(height: OmniSpace.md),
          if (s.sensors.isEmpty)
            const Padding(
              padding: EdgeInsets.only(bottom: OmniSpace.md),
              child: OmniBanner.info(
                key: ValueKey('security-not-set-up'),
                'Choose the sensors that count first, under Sensors and '
                'sirens below.',
              ),
            ),
          ..._buttons(ref, s),
          const SizedBox(height: OmniSpace.lg),
          _settings(context, ref, s),
          _automations(context, ref),
        ];
      },
    );
  }

  List<Widget> _buttons(WidgetRef ref, SecurityStatus s) {
    final ready = s.sensors.isNotEmpty;
    final disarm = OmniButton(
      key: const ValueKey('security-disarm'),
      label: 'Disarm',
      icon: OmniIcons.check,
      kind: s.alarm || s.waiting
          ? OmniButtonKind.destructive
          : OmniButtonKind.danger,
      onPressed: s.disarmed ? null : () => _call(ref, (api) => api.disarm()),
    );
    final busy = s.alarm || s.waiting;
    return [
      if (busy) disarm,
      if (busy) const SizedBox(height: OmniSpace.md),
      OmniButton(
        key: const ValueKey('security-arm-away'),
        label: 'Arm away',
        icon: OmniIcons.permissions,
        onPressed: ready && !busy && s.mode != 'away'
            ? () => _call(ref, (api) => api.arm('away'))
            : null,
      ),
      const SizedBox(height: OmniSpace.md),
      OmniButton.ghost(
        key: const ValueKey('security-arm-home'),
        label: 'Arm at home',
        icon: OmniIcons.home,
        onPressed: ready && !busy && s.mode != 'home'
            ? () => _call(ref, (api) => api.arm('home'))
            : null,
      ),
      if (!busy) ...[const SizedBox(height: OmniSpace.md), disarm],
    ];
  }

  Widget _settings(BuildContext context, WidgetRef ref, SecurityStatus s) {
    final sirens = s.sirens.length;
    final groups = <String, List<SecurityChoice>>{};
    for (final c in s.sensorChoices) {
      groups.putIfAbsent(c.kind, () => []).add(c);
    }
    return OmniDisclosure(
      key: const ValueKey('security-settings'),
      icon: OmniIcons.sensor,
      title: 'Sensors and sirens',
      summary:
          '${_count(s.sensors.length, 'sensor')}, ${_count(sirens, 'siren')}',
      children: [
        if (s.sensorChoices.isEmpty)
          Padding(
            padding: const EdgeInsets.all(OmniSpace.md),
            child: Text(
              'Nothing here reports motion or a door yet. Add a sensor first.',
              style: OmniText.captionOf(context),
            ),
          ),
        for (final kind in const ['motion', 'door', 'binary'])
          if (groups[kind] case final list?) ...[
            OmniSectionHeader(_kindTitles[kind]!),
            for (final c in list) _sensorRow(context, ref, s, c),
          ],
        const OmniSectionHeader('Delays'),
        OmniLabelledSlider(
          key: const ValueKey('security-entry-delay'),
          label: 'Time to disarm after coming in',
          value: s.entryDelaySeconds.toDouble(),
          min: 0,
          max: 180,
          step: 5,
          format: _seconds,
          onChangeEnd: (v) =>
              _call(ref, (api) => api.set(entryDelaySeconds: v.round())),
        ),
        const SizedBox(height: OmniSpace.md),
        OmniLabelledSlider(
          key: const ValueKey('security-exit-delay'),
          label: 'Time to leave after arming away',
          value: s.exitDelaySeconds.toDouble(),
          min: 0,
          max: 300,
          step: 10,
          format: _seconds,
          onChangeEnd: (v) =>
              _call(ref, (api) => api.set(exitDelaySeconds: v.round())),
        ),
        const OmniSectionHeader('When the alarm goes off'),
        OmniListRow(
          key: const ValueKey('security-notify'),
          icon: OmniIcons.notifications,
          title: 'Send a notification',
          trailing: Switch(
            value: s.notify,
            onChanged: (on) => _call(ref, (api) => api.set(notify: on)),
          ),
        ),
        if (s.sirenChoices.isEmpty)
          Padding(
            padding: const EdgeInsets.all(OmniSpace.md),
            child: Text(
              'Add a plug or a light to use as a siren.',
              style: OmniText.captionOf(context),
            ),
          ),
        for (final c in s.sirenChoices)
          OmniListRow(
            key: ValueKey('security-siren-${c.ref}'),
            icon: OmniIcons.plug,
            title: c.name,
            subtitle: 'Turns on, and off when you disarm',
            trailing: Switch(
              value: s.sirens.contains(c.ref),
              onChanged: (on) => _call(
                ref,
                (api) => api.set(
                  sirens: [
                    for (final r in s.sirens)
                      if (r != c.ref) r,
                    if (on) c.ref,
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _sensorRow(
    BuildContext context,
    WidgetRef ref,
    SecurityStatus s,
    SecurityChoice c,
  ) {
    final chosen = s.sensor(c.ref);
    return OmniListRow(
      key: ValueKey('security-sensor-${c.ref}'),
      icon: c.kind == 'door' ? OmniIcons.place : OmniIcons.sensor,
      title: c.name,
      subtitle: chosen == null
          ? c.label
          : '${c.label} · ${sensorWords(chosen)}',
      subtitleLines: 2,
      onTap: chosen == null ? null : () => _openSensor(context, ref, c.ref),
      trailing: Switch(
        value: chosen != null,
        onChanged: (on) => _call(
          ref,
          (api) => api.set(
            sensors: [
              for (final x in s.sensors)
                if (x.ref != c.ref) x,
              if (on)
                SecuritySensorSetting(
                  ref: c.ref,
                  trips: c.trips,
                  // A door also counts while at home, motion only away:
                  // people move around inside.
                  home: c.kind == 'door',
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openSensor(BuildContext context, WidgetRef ref, String id) =>
      showOmniSheet<void>(
        context,
        builder: (context) => Consumer(
          builder: (context, ref, _) {
            final s = ref.watch(securityProvider).value;
            final sensor = s?.sensor(id);
            final choice = s?.sensorChoices
                .where((c) => c.ref == id)
                .firstOrNull;
            if (s == null || sensor == null) {
              return const OmniSheet(children: []);
            }
            Future<void> change(SecuritySensorSetting next) => _call(
              ref,
              (api) => api.set(
                sensors: [for (final x in s.sensors) x.ref == id ? next : x],
              ),
            );
            return OmniSheet(
              title: choice?.name ?? id,
              subtitle: choice?.label,
              children: [
                OmniListRow(
                  key: const ValueKey('security-sensor-away'),
                  title: 'Counts when armed away',
                  trailing: Switch(
                    value: sensor.away,
                    onChanged: (on) => change(sensor.copyWith(away: on)),
                  ),
                ),
                OmniListRow(
                  key: const ValueKey('security-sensor-home'),
                  title: 'Counts when armed at home',
                  trailing: Switch(
                    value: sensor.home,
                    onChanged: (on) => change(sensor.copyWith(home: on)),
                  ),
                ),
                OmniListRow(
                  key: const ValueKey('security-sensor-instant'),
                  title: 'Sets the alarm off at once',
                  subtitle: 'No time to disarm, for a door nobody uses',
                  subtitleLines: 2,
                  divider: false,
                  trailing: Switch(
                    value: sensor.instant,
                    onChanged: (on) => change(sensor.copyWith(instant: on)),
                  ),
                ),
              ],
            );
          },
        ),
      );

  Widget _automations(BuildContext context, WidgetRef ref) {
    final summaries = ref.watch(summariesProvider).value ?? const [];
    final added = summaries.any((a) => a.name == autoArmName);
    return OmniDisclosure(
      key: const ValueKey('security-automations'),
      icon: OmniIcons.automations,
      title: 'Automations',
      summary: added ? 'Arms when everyone leaves' : 'Not used yet',
      children: [
        OmniListRow(
          key: const ValueKey('security-auto-arm'),
          icon: OmniIcons.person,
          title: autoArmName,
          subtitle: added
              ? 'Added. It arms away once the last person leaves'
              : 'Arms away once the last person leaves',
          subtitleLines: 2,
          divider: false,
          trailing: added
              ? Icon(OmniIcons.check, color: OmniPalette.of(context).accent)
              : null,
          onTap: added ? null : () => _addAutoArm(ref),
        ),
      ],
    );
  }

  /// The name of the automation the page offers, as its template gives it.
  static const autoArmName = 'Arm security when everyone leaves';

  Future<void> _addAutoArm(WidgetRef ref) async {
    final api = ref.read(engineApiProvider);
    final spec = await api.fillTemplate(SecurityCalls.autoArmTemplate, {});
    if (!spec.ok) return;
    final saved = await api.saveRule(spec.value!, trusted: true);
    if (saved.ok) showMessage('Added. Security arms when everyone leaves');
  }

  static String _count(int n, String what) =>
      n == 0 ? 'no ${what}s' : '$n $what${n == 1 ? '' : 's'}';

  static String _seconds(double v) {
    final s = v.round();
    if (s == 0) return 'None';
    if (s < 60 || s % 60 != 0) return '$s s';
    return '${s ~/ 60} min';
  }
}

/// A chosen sensor's settings in words: "away and at home, at once".
String sensorWords(SecuritySensorSetting s) {
  final modes = s.away && s.home
      ? 'Away and at home'
      : s.home
      ? 'At home only'
      : s.away
      ? 'Away only'
      : 'Never counts';
  return s.instant ? '$modes, at once' : modes;
}

/// The state in plain words, with the delay counting down each second.
class _StateCard extends StatefulWidget {
  const _StateCard(this.status);

  final SecurityStatus status;

  @override
  State<_StateCard> createState() => _StateCardState();
}

class _StateCardState extends State<_StateCard> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(_StateCard old) {
    super.didUpdateWidget(old);
    if (old.status.until != widget.status.until) _start();
  }

  void _start() {
    _tick?.cancel();
    _tick = widget.status.until == null
        ? null
        : Timer.periodic(const Duration(seconds: 1), (_) {
            if (mounted) setState(() {});
          });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.status;
    final left = s.until?.difference(DateTime.now()).inSeconds.clamp(0, 3600);
    final subtitle = switch (s) {
      SecurityStatus(arming: true) when left != null => 'Armed away in $left s',
      SecurityStatus(waiting: true) when left != null =>
        'The alarm goes off in $left s'
            '${s.trippedName == null ? '' : '. ${s.trippedName}'}',
      SecurityStatus(alarm: true) =>
        s.trippedName == null
            ? 'Disarm to stop it'
            : 'Set off by ${s.trippedName}',
      SecurityStatus(disarmed: true) => 'Nothing is being watched',
      _ => 'Watching ${s.sensors.length} sensors',
    };
    return Semantics(
      liveRegion: true,
      child: OmniHeroCard(
        key: const ValueKey('security-state'),
        title: s.words,
        subtitle: subtitle,
        icon: OmniIcons.permissions,
        tone: s.alarm || s.waiting
            ? HeroTone.problem
            : s.disarmed
            ? HeroTone.plain
            : HeroTone.accent,
      ),
    );
  }
}
