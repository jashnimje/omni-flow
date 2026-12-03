import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../api/house_calls.dart';
import '../../state/house_providers.dart';
import '../../state/providers.dart';
import '../design/design.dart';
import '../home/mode_picker.dart' show modeIcon;

/// The Settings row that opens [AlertsPage].
class AlertsSettingsRow extends StatelessWidget {
  const AlertsSettingsRow({super.key, this.mode, this.divider = true});

  /// The house mode in words, when the engine has modes.
  final String? mode;

  /// False when it is the group's last row.
  final bool divider;

  @override
  Widget build(BuildContext context) => OmniListRow(
    key: const ValueKey('settings-alerts'),
    icon: OmniIcons.notifications,
    title: 'Alerts and mode',
    subtitle: mode == null
        ? 'Not answering and low battery alerts, house modes'
        : 'Mode is $mode. Alerts when a device stops answering',
    subtitleLines: 2,
    chevron: true,
    divider: divider,
    onTap: () =>
        Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => const AlertsPage())),
  );
}

/// How to hide the always-on service notification. Android keeps the
/// service running with its channel turned off: the notification is only
/// not shown.
const runningNoticeHint =
    "To hide the 'running' notice, long-press it and turn off Running in "
    'the background.';

/// The built-in alerts, on or off, and the house modes: your own modes
/// and whether the mode follows who is home.
class AlertsPage extends ConsumerWidget {
  const AlertsPage({super.key});

  Future<void> _call(
    WidgetRef ref,
    Future<Map<String, Object?>> Function(HouseApi api) call,
  ) async {
    final r = await call(ref.read(houseApiProvider));
    if (r['ok'] != true) showMessage(errorMessage(r));
    ref.invalidate(houseAlertsProvider);
    await ref.read(houseModeProvider.notifier).refresh();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final alerts = ref.watch(houseAlertsProvider).value;
    final modes = ref.watch(houseModeProvider).value;
    return FormPage.instant(
      title: 'Alerts and modes',
      children: (context) => [
        const OmniSectionHeader('Alerts'),
        OmniListRow(
          key: const ValueKey('alert-offline'),
          icon: OmniIcons.wifi,
          title: 'A device stops answering',
          subtitle:
              'after 10 minutes, and again when it answers. Never while '
              'this phone is away from the house',
          trailing: Switch(
            value: alerts?.offline ?? false,
            onChanged: alerts == null
                ? null
                : (on) => _call(ref, (api) => api.setAlerts(offline: on)),
          ),
        ),
        OmniListRow(
          key: const ValueKey('alert-battery'),
          icon: Icons.battery_alert_rounded,
          title: 'A battery runs low',
          subtitle: 'a sensor or this phone under 15%',
          trailing: Switch(
            value: alerts?.battery ?? true,
            onChanged: alerts == null
                ? null
                : (on) => _call(ref, (api) => api.setAlerts(battery: on)),
          ),
        ),
        Padding(
          key: const ValueKey('running-notice-hint'),
          padding: EdgeInsets.symmetric(vertical: OmniSpace.xs),
          child: Text(runningNoticeHint, style: OmniText.captionOf(context)),
        ),
        if (modes != null) ...[
          const OmniSectionHeader('House modes'),
          OmniListRow(
            key: const ValueKey('mode-follow'),
            icon: OmniIcons.person,
            title: 'The mode follows who is home',
            subtitle: 'Away when everyone leaves, Home when someone is back',
            trailing: Switch(
              value: modes.followPresence,
              onChanged: (on) => _call(ref, (api) => api.followPresence(on)),
            ),
          ),
          for (final m in modes.modes)
            OmniListRow(
              key: ValueKey('mode-row-${m.id}'),
              icon: modeIcon(m.id),
              title: m.name,
              subtitle: m.builtIn ? 'built in' : null,
              trailing: m.builtIn
                  ? null
                  : OmniIconAction(
                      key: ValueKey('mode-remove-${m.id}'),
                      icon: OmniIcons.delete,
                      label: 'Remove ${m.name}',
                      onPressed: () => _call(
                        ref,
                        (api) => api.setModes([
                          for (final c in modes.custom)
                            if (c != m.name) c,
                        ]),
                      ),
                    ),
            ),
          OmniListRow(
            key: const ValueKey('mode-add'),
            icon: OmniIcons.add,
            title: 'Add a mode',
            subtitle: 'like Guests or Movie night',
            onTap: () => _addMode(context, ref, modes),
          ),
        ],
      ],
    );
  }

  Future<void> _addMode(
    BuildContext context,
    WidgetRef ref,
    HouseModes modes,
  ) async {
    final added = await showPromptSheet(
      context,
      title: 'Add a mode',
      label: 'Mode name',
      hint: 'like Guests or Movie night',
      action: 'Add',
      maxLength: 40,
    );
    if (added == null) return;
    await _call(ref, (api) => api.setModes([...modes.custom, added]));
  }
}
