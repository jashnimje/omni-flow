import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../add/add_page.dart';
import '../automations/automations.dart';
import '../automations/share_automation.dart' show ImportPage;
import '../design/design.dart';
import '../devices/devices_screen.dart';
import '../devices/history_chart_page.dart' show HistoryChartPage;
import '../devices/open_device.dart';
import '../home/home_screen.dart';
import '../home/energy_card.dart' show EnergyPage;
import '../home/logbook_page.dart' show LogbookPage;
import '../home/search_page.dart';
import '../settings/backup_page.dart' show BackupPage;
import '../settings/developer_page.dart';
import '../settings/security_page.dart' show SecurityPage;
import '../settings/mqtt_page.dart' show MqttBrokersPage;
import '../settings/webhooks_page.dart' show WebhooksPage;
import '../settings/places_page.dart' show PlacesPage;
import '../settings/settings_screen.dart';
import 'links.dart';

/// What each tab shows and which pages links open. Screen builders change
/// this file only: point a tab's [ShellTabSpec.root] at the new screen, and
/// [shellPageFor] at the new page for each link.

/// The floating button of a tab root. [onPressed] gets a context inside the
/// tab's navigator, so a page it pushes keeps the tab bar.
class ShellFab {
  const ShellFab({
    required this.key,
    required this.label,
    required this.onPressed,
    this.icon = OmniIcons.add,
    this.hiddenWhen,
  });

  final Key key;
  final String label;
  final IconData icon;
  final void Function(BuildContext tabContext) onPressed;

  /// True while the root shows a screen with its own add action (first
  /// run, an empty home), so the button would only repeat it.
  final bool Function(WidgetRef ref)? hiddenWhen;
}

class ShellTabSpec {
  const ShellTabSpec({
    required this.label,
    required this.icon,
    required this.root,
    this.fab,
    this.fullScreenWhen,
  });

  final String label;
  final IconData icon;
  final WidgetBuilder root;

  /// Shown only while the tab is at its root.
  final ShellFab? fab;

  /// True while the root is a screen that stands alone (the first run),
  /// so the tab bar is hidden until it is done.
  final bool Function(WidgetRef ref)? fullScreenWhen;
}

final Map<ShellTab, ShellTabSpec> shellTabs = {
  ShellTab.home: ShellTabSpec(
    label: 'Home',
    icon: OmniIcons.home,
    // Add is the + in Home's top bar, so nothing floats over the tiles.
    root: (_) => const HomeScreen(),
    fullScreenWhen: homeShowsFirstRun,
  ),
  ShellTab.automations: ShellTabSpec(
    label: 'Automations',
    icon: OmniIcons.automations,
    root: (_) => const AutomationsScreen(),
    fab: const ShellFab(
      key: ValueKey('new-rule'),
      label: 'New',
      onPressed: openNewAutomation,
      hiddenWhen: automationsAreEmpty,
    ),
  ),
  ShellTab.devices: ShellTabSpec(
    label: 'Devices',
    icon: OmniIcons.devices,
    root: (_) => const DevicesScreen(),
  ),
  ShellTab.settings: ShellTabSpec(
    label: 'Settings',
    icon: OmniIcons.settings,
    root: (_) => const SettingsScreen(),
  ),
};

/// The page [link] opens on top of its tab's root, or null when the root
/// is the place (a [TabLink], or a page that does not exist yet).
/// [AddLink] and [WizImportLink] are not pages: the shell runs
/// [openAddThing] or the WiZ import over the tab shown.
Widget? shellPageFor(ShellLink link) => switch (link) {
  TabLink() || AddLink() || WizImportLink() => null,
  SearchLink() => const SearchScreen(),
  DeveloperLink() => const DeveloperScreen(),
  ImportLink() => const ImportPage(),
  SecurityLink() => const SecurityPage(),
  MqttLink() => const MqttBrokersPage(),
  WebhooksLink() => const WebhooksPage(),
  BackupLink(:final share) => BackupPage(shareNewest: share),
  PlacesLink() => const PlacesPage(),
  AutomationLink(:final id) => AutomationPage(id: id),
  RunLink(:final automationId, :final runId) => RunPage(
    automationId: automationId,
    runId: runId,
  ),
  ReviewLink(:final id) => ReviewPage(id: id),
  DeviceLink(:final id) => DeviceRoute(id: id),
  LogbookLink() => const LogbookPage(),
  EnergyLink() => const EnergyPage(),
  HistoryLink(:final id, :final key) => HistoryChartPage(
    deviceId: id,
    stateKey: key,
  ),
};
