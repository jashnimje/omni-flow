import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../add/add_page.dart';
import '../add/wiz_import_page.dart' show openWizImport;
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
import '../automations/removed_page.dart' show RemovedPage;
import '../automations/suggestions_page.dart' show SuggestionsPage;
import '../automations/sun_lighting_page.dart' show SunLightingPage;
import '../add/add_sensor_page.dart';
import '../boards/firmware_sheet.dart' show showFirmwareSheet;
import '../fun/your_home_page.dart' show YourHomePage;
import '../home/house_switcher.dart' show showHouses;
import '../make/make_screen.dart';
import '../settings/agents_page.dart' show AgentsPage;
import '../settings/alerts_page.dart' show AlertsPage;
import '../settings/appearance_page.dart' show AppearancePage;
import '../settings/away_lighting_page.dart' show AwayLightingPage;
import '../settings/backup_page.dart' show BackupPage;
import '../settings/home_location_page.dart' show HomeLocationPage;
import '../settings/hub_page.dart' show HubPage;
import '../settings/phone_access.dart' show PhoneAccessPage;
import '../settings/rooms_page.dart' show RoomsPage;
import '../settings/variables_page.dart' show VariablesPage;
import '../settings/whats_new.dart' show AboutPage;
import '../tags/tags_page.dart' show TagsPage;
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
  ShellTab.make: ShellTabSpec(
    label: 'Make',
    icon: OmniIcons.handyman,
    // Plug in a board is the + in Make's top bar, as Add is on Home.
    root: (_) => const MakeScreen(),
  ),
  ShellTab.settings: ShellTabSpec(
    label: 'Settings',
    icon: OmniIcons.settings,
    root: (_) => const SettingsScreen(),
  ),
};

/// The page [link] opens on top of its tab's root, or null when the root
/// is the place (a [TabLink]) or the link runs a step instead
/// ([ActionLink], through [shellActionFor]).
Widget? shellPageFor(ShellLink link) => switch (link) {
  TabLink() || ActionLink() => null,
  ScreenLink(:final screen) => screenPageFor(screen),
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
  SampleLink(:final id) => SampleRoute(id: id),
  PinoutLink(:final board) => pinoutRoute(board),
};

/// The page of each [AppScreen].
Widget screenPageFor(AppScreen screen) => switch (screen) {
  AppScreen.week => const YourHomePage(),
  AppScreen.scenes => const ScenesPage(),
  AppScreen.ideas => const SuggestionsPage(),
  AppScreen.removed => const RemovedPage(),
  AppScreen.waiting => const WaitingPage(),
  AppScreen.followSun => const SunLightingPage(),
  AppScreen.awayLighting => const AwayLightingPage(),
  AppScreen.savedValues => const VariablesPage(),
  AppScreen.addSensor => const AddSensorPage(),
  AppScreen.tags => const TagsPage(),
  AppScreen.rooms => const RoomsPage(),
  AppScreen.homeLocation => const HomeLocationPage(),
  AppScreen.alerts => const AlertsPage(),
  AppScreen.appearance => const AppearancePage(),
  AppScreen.phoneSetup => const PhoneAccessPage(),
  AppScreen.hub => const HubPage(),
  AppScreen.about => const AboutPage(),
  AppScreen.agents => const AgentsPage(),
  _ => makePageFor(screen)!,
};

/// What an [ActionLink] runs, with a context inside its tab's navigator.
Future<void> shellActionFor(
  ActionLink link,
  BuildContext context,
  WidgetRef ref,
) => switch (link) {
  AddLink() => openAddThing(context),
  WizImportLink() => openWizImport(context),
  PlugInBoardLink() => plugInBoard(context, ref),
  FirmwareLink() => showFirmwareSheet(context),
  HousesLink() => showHouses(context),
};
