import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../api/engine_calls.dart';
import '../../state/appearance.dart';
import '../../state/device_features.dart';
import '../../state/house.dart' show houseShownProvider, housesProvider;
import '../../state/house_providers.dart' show houseModeProvider;
import '../../state/providers.dart';
import '../automations/waiting_page.dart' show openWaitingForApproval;
import '../design/design.dart';
import '../devices/device_text.dart';
import '../help/screen_help.dart';
import '../home/energy_card.dart' show EnergyPage;
import '../home/home_data.dart';
import '../home/home_presence.dart';
import '../home/house_switcher.dart' show showHouses;
import '../home/logbook_page.dart' show LogbookPage;
import '../make/make_screen.dart' show MakeScreen;
import '../onboarding/home_setup.dart' show HomeSetupRow, setupProgressProvider;
import '../shell/shell.dart';
import '../shell/tabs.dart' show screenPageFor;
import '../tags/tags_page.dart' show TagsPage;
import 'agents_page.dart';
import 'alerts_page.dart';
import 'appearance_page.dart';
import 'backup_page.dart';
import 'developer_page.dart';
import 'home_location_page.dart' show HomeLocationRow;
import 'hub_page.dart';
import 'mqtt_page.dart' show MqttBrokersPage;
import 'phone_access.dart';
import 'places_page.dart';
import 'rooms_page.dart';
import 'security_page.dart' show SecuritySettingsRow, SecurityPage;
import 'shake_scene.dart';
import 'update_rows.dart' show UpdateAvailableRow;
import 'webhooks_page.dart' show WebhooksPage;
import 'whats_new.dart';

/// A screen search can open: its title, where it sits, and the other
/// words people use for it ("update" for Updates and about).
class SettingsPlace {
  const SettingsPlace(
    this.title,
    this.icon,
    this.page, {
    required this.section,
    this.keywords = const [],
    this.shownOn = _everywhere,
    this.link,
  });

  static bool _everywhere(DeviceFeatures _) => true;

  final String title;
  final IconData icon;
  final Widget Function() page;

  /// Where it sits, as its heading reads: "Settings, Your home", "Make".
  final String section;

  /// Other words that find it, such as "city" for Home location.
  final List<String> keywords;

  /// Whether the device has what the page needs.
  final bool Function(DeviceFeatures features) shownOn;

  /// The link that opens it on its own tab. Without one the page opens
  /// over search.
  final ShellLink? link;

  /// Whether every word of [query] starts a word of the title or keywords.
  bool matches(String query) {
    final words = [
      for (final t in [title, ...keywords])
        ...t.toLowerCase().split(RegExp(r'[\s,-]+')),
    ];
    final asked = query.toLowerCase().split(RegExp(r'\s+'))
      ..removeWhere((w) => w.isEmpty);
    return asked.isNotEmpty &&
        asked.every((q) => words.any((w) => w.startsWith(q)));
  }

  void open(BuildContext context, WidgetRef ref) {
    if (link case final link?) {
      ref.read(shellControllerProvider).open(link);
      return;
    }
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page()));
  }
}

const _yourHome = 'Settings, Your home';
const _thisPhone = 'Settings, This phone';
const _runningIt = 'Settings, Running it';
const _automations = 'Automations';
const _devices = 'Devices';
const _make = 'Make';
const _home = 'Home';

SettingsPlace _screen(
  AppScreen screen,
  String title,
  IconData icon, {
  required String section,
  List<String> keywords = const [],
  bool Function(DeviceFeatures features) shownOn = SettingsPlace._everywhere,
}) => SettingsPlace(
  title,
  icon,
  () => screenPageFor(screen),
  section: section,
  keywords: keywords,
  shownOn: shownOn,
  link: ScreenLink(screen),
);

/// Every screen search finds, in the order the app shows them.
final settingsPlaces = [
  // Home.
  SettingsPlace(
    'Logbook',
    OmniIcons.history,
    LogbookPage.new,
    section: _home,
    keywords: ['history', 'activity', 'what happened', 'log', 'events'],
    link: const LogbookLink(),
  ),
  _screen(
    AppScreen.week,
    'Your week',
    OmniIcons.automations,
    section: _home,
    keywords: ['activity', 'achievements', 'stats'],
  ),
  SettingsPlace(
    'Energy',
    OmniIcons.plug,
    EnergyPage.new,
    section: _home,
    keywords: ['power', 'kwh', 'price', 'cost', 'electricity'],
    link: const EnergyLink(),
  ),
  // Automations.
  _screen(AppScreen.scenes, 'Scenes', OmniIcons.scene, section: _automations),
  _screen(
    AppScreen.followSun,
    'Follow the sun',
    OmniIcons.sun,
    section: _automations,
    keywords: ['circadian', 'warm', 'daylight', 'helpers', 'lights'],
  ),
  _screen(
    AppScreen.awayLighting,
    'Away lighting',
    OmniIcons.light,
    section: _automations,
    keywords: ['holiday', 'vacation', 'lived in', 'helpers', 'away'],
  ),
  _screen(
    AppScreen.savedValues,
    'Saved values',
    OmniIcons.level,
    section: _automations,
    keywords: ['variables', 'remember'],
  ),
  _screen(
    AppScreen.ideas,
    'Ideas for you',
    OmniIcons.autoAwesome,
    section: _automations,
    keywords: ['suggestions', 'templates', 'examples'],
  ),
  _screen(
    AppScreen.removed,
    'Recently removed',
    OmniIcons.delete,
    section: _automations,
    keywords: ['deleted', 'restore', 'undo', 'trash'],
  ),
  // Devices.
  _screen(
    AppScreen.addSensor,
    'Add a sensor or button',
    OmniIcons.sensor,
    section: _devices,
    keywords: [
      'sensor',
      'motion',
      'pir',
      'door',
      'window',
      'button',
      'switch',
      'temperature',
      'pin',
      'gpio',
      'wire',
    ],
  ),
  _screen(
    AppScreen.tags,
    'NFC tags',
    OmniIcons.tag,
    section: _devices,
    keywords: ['nfc', 'tag', 'sticker', 'tap'],
    shownOn: (f) => f.nfc,
  ),
  // Make.
  _screen(
    AppScreen.learn,
    'Learn electronics',
    Symbols.school_rounded,
    section: _make,
    keywords: [
      'learn',
      'lessons',
      'tutorial',
      'course',
      'beginner',
      'start',
      'electronics',
      'arduino',
    ],
  ),
  _screen(
    AppScreen.terminal,
    'Serial terminal',
    OmniIcons.terminal,
    section: _make,
    keywords: [
      'terminal',
      'serial',
      'monitor',
      'console',
      'uart',
      'usb',
      'baud',
      'plotter',
      'print',
    ],
  ),
  _screen(
    AppScreen.bluetooth,
    'Bluetooth scanner',
    OmniIcons.bluetooth,
    section: _make,
    keywords: ['bluetooth', 'ble', 'beacon', 'scan'],
  ),
  _screen(
    AppScreen.samples,
    'Sample programs',
    Symbols.code_rounded,
    section: _make,
    keywords: [
      'samples',
      'examples',
      'sketch',
      'arduino',
      'code',
      'tutorial',
      'learn',
      'program',
    ],
  ),
  SettingsPlace(
    'Put OmniFlow on a board',
    OmniIcons.board,
    () => const MakeScreen(),
    section: _make,
    keywords: [
      'flash',
      'install',
      'firmware',
      'program',
      'board',
      'esp32',
      'pico',
    ],
    link: const FirmwareLink(),
  ),
  SettingsPlace(
    'Plug in a board',
    OmniIcons.board,
    () => const MakeScreen(),
    section: _make,
    keywords: [
      'usb',
      'board',
      'esp32',
      'pico',
      'uno',
      'add',
      'microcontroller',
    ],
    link: const PlugInBoardLink(),
  ),
  _screen(
    AppScreen.calculators,
    'Calculators',
    Symbols.calculate_rounded,
    section: _make,
    keywords: ['resistor', 'led', 'ohm', 'divider', 'battery', 'capacitor'],
  ),
  _screen(
    AppScreen.pinouts,
    'Board pinouts',
    Symbols.memory_rounded,
    section: _make,
    keywords: ['pinout', 'pins', 'gpio', 'header', 'esp32', 'pico', 'uno'],
  ),
  _screen(
    AppScreen.networkScanner,
    'Network scanner',
    OmniIcons.wifi,
    section: _make,
    keywords: ['network', 'wifi', 'ip', 'devices', 'lan'],
  ),
  _screen(
    AppScreen.speedTest,
    'Speed test',
    OmniIcons.wifi,
    section: _make,
    keywords: ['internet', 'speed', 'bandwidth', 'network'],
  ),
  _screen(
    AppScreen.ping,
    'Ping and port check',
    OmniIcons.wifi,
    section: _make,
    keywords: ['ping', 'port', 'network'],
  ),
  _screen(
    AppScreen.wake,
    'Wake and watch',
    OmniIcons.computer,
    section: _make,
    keywords: ['wake on lan', 'wol', 'computer'],
  ),
  _screen(
    AppScreen.wifiChannels,
    'Wi-Fi channels',
    OmniIcons.wifi,
    section: _make,
    keywords: ['wifi', 'channel', 'router'],
  ),
  // Settings, Your home.
  SettingsPlace(
    'Houses',
    OmniIcons.home,
    () => const SettingsScreen(),
    section: _yourHome,
    keywords: ['house', 'homes', 'second home'],
    link: const HousesLink(),
  ),
  _screen(AppScreen.rooms, 'Rooms', OmniIcons.room, section: _yourHome),
  SettingsPlace(
    'Places and people',
    OmniIcons.place,
    PlacesPage.new,
    section: _yourHome,
    keywords: ['presence', 'wifi', 'away', 'location', 'area', 'map'],
    link: const PlacesLink(),
  ),
  _screen(
    AppScreen.homeLocation,
    'Home location',
    OmniIcons.sun,
    section: _yourHome,
    keywords: ['city', 'sunrise', 'sunset', 'address', 'where'],
  ),
  SettingsPlace(
    'Security setup',
    OmniIcons.permissions,
    SecurityPage.new,
    section: _yourHome,
    keywords: ['security', 'alarm', 'arm', 'disarm', 'siren', 'motion'],
    link: const SecurityLink(),
  ),
  _screen(
    AppScreen.alerts,
    'Alerts and mode',
    OmniIcons.notifications,
    section: _yourHome,
    keywords: ['notifications', 'house mode', 'modes', 'night', 'battery'],
  ),
  // Settings, This phone.
  _screen(
    AppScreen.appearance,
    'Appearance',
    OmniIcons.color,
    section: _thisPhone,
    keywords: ['theme', 'light', 'dark', 'colours', 'colors', 'black'],
  ),
  _screen(
    AppScreen.phoneSetup,
    'Phone setup',
    OmniIcons.settings,
    section: _thisPhone,
    keywords: ['battery', 'background', 'permissions'],
    shownOn: _hasService,
  ),
  // Settings, Running it.
  _screen(
    AppScreen.hub,
    'Home runs on',
    OmniIcons.server,
    section: _runningIt,
    keywords: ['hub', 'mac mini', 'server', 'computer', 'raspberry pi'],
    shownOn: _hasHubMode,
  ),
  SettingsPlace(
    'Backup and restore',
    OmniIcons.backup,
    BackupPage.new,
    section: _runningIt,
    keywords: ['backup', 'restore', 'export', 'copy', 'new phone', 'drive'],
    link: const BackupLink(),
  ),
  _screen(
    AppScreen.about,
    'Updates and about',
    OmniIcons.about,
    section: _runningIt,
    keywords: [
      'update',
      'upgrade',
      'version',
      'release',
      'new',
      'licences',
      'about',
    ],
  ),
  _screen(
    AppScreen.agents,
    'Agents',
    OmniIcons.agent,
    section: _runningIt,
    keywords: ['ai', 'claude', 'mcp', 'approval', 'waiting'],
  ),
  SettingsPlace(
    'MQTT',
    OmniIcons.hub,
    MqttBrokersPage.new,
    section: _runningIt,
    keywords: ['connections', 'broker', 'topics', 'messages'],
    link: const MqttLink(),
  ),
  SettingsPlace(
    'Webhooks',
    OmniIcons.openLink,
    WebhooksPage.new,
    section: _runningIt,
    keywords: ['connections', 'webhook', 'token', 'service', 'calls'],
    link: const WebhooksLink(),
  ),
  SettingsPlace(
    'For developers',
    OmniIcons.developer,
    DeveloperScreen.new,
    section: 'Settings, For developers',
    keywords: ['developer', 'packets', 'run log', 'drivers', 'debug'],
    link: const DeveloperLink(),
  ),
];

bool _hasService(DeviceFeatures f) => f.backgroundService;
bool _hasHubMode(DeviceFeatures f) => f.hubMode;

/// The places search can open on a device with [features].
List<SettingsPlace> settingsPlacesFor(DeviceFeatures features) => [
  for (final p in settingsPlaces)
    if (p.shownOn(features)) p,
];

/// The engine's own status, for Home runs on and the Developer engine tab.
/// It reads again when automations or things change anywhere (the CLI, an
/// agent, another phone), so the loaded count stays true.
final engineStatusProvider = FutureProvider<Json>((ref) async {
  Timer? again;
  final sub = ref
      .watch(engineClientProvider)
      .events
      .where((e) => engineStatusEvents.contains(e['event']))
      .listen(
        (_) => again ??= Timer(DevicesNotifier.settle, ref.invalidateSelf),
      );
  ref.onDispose(() {
    sub.cancel();
    again?.cancel();
  });
  return (await ref.watch(engineApiProvider).engineStatus()).or(const {});
});

/// The events after which the engine's status may read differently.
const engineStatusEvents = {'automation.changed', deviceChangedEvent};

/// Settings in three groups. Your home: houses, rooms, places and people,
/// home location, security setup, and alerts with the house mode. This
/// phone: appearance, phone setup, shake and NFC. Running it: what the
/// home runs on, backup, updates and about, and agents, with the MQTT and
/// webhook connections collapsed. For developers is one collapsed section.
/// "Set up your home" leads until it is done, and an automation waiting
/// for approval leads only while one waits.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  static void _push(BuildContext context, Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  static String _count(int? n, String one, String many) =>
      n == null ? '' : '$n ${n == 1 ? one : many}';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final devices = [
      for (final j in ref.watch(devicesProvider).value ?? const <Json>[])
        DeviceView(j),
    ];
    final person = personOf(devices);
    final presence = person == null ? null : Presence.of(person.json);
    final zones = ref.watch(zonesProvider).value;
    final rooms = ref.watch(roomsProvider).value;
    final summaries = ref.watch(summariesProvider).value;
    final access = ref.watch(phoneAccessStateProvider).value;
    final appearance = ref.watch(appearanceProvider).value;
    final tags = devices.where((d) => d.driver == 'nfc_tag').length;
    final waiting = summaries?.where((a) => a.needsApproval).toList();
    final shell = ref.read(shellControllerProvider);
    final house = ref.watch(houseShownProvider);
    final houses = ref.watch(housesProvider).value;
    final mode = ref.watch(houseModeProvider).value;
    final setupDone = ref.watch(setupProgressProvider)?.complete == true;
    final features = ref.watch(deviceFeaturesProvider);
    final waitingInFront = waiting != null && waiting.isNotEmpty;
    return TabPage(
      title: 'Settings',
      actions: const [ScreenHelpButton(HelpScreen.settings)],
      fab: false,
      children: (context) => [
        if (!setupDone)
          SettingsGroup(children: const [HomeSetupRow(divider: false)]),
        if (waitingInFront)
          SettingsGroup(
            children: [
              OmniListRow(
                key: const ValueKey('settings-waiting'),
                icon: OmniIcons.agent,
                title: 'Waiting for approval',
                subtitle: _count(waiting.length, 'automation', 'automations'),
                value: '${waiting.length}',
                chevron: true,
                divider: false,
                onTap: () => waiting.length == 1
                    ? shell.open(ReviewLink(waiting.single.id))
                    : openWaitingForApproval(context),
              ),
            ],
          ),
        OmniSectionHeader(
          house == null ? 'Your home' : 'Your home · ${house.name}',
        ),
        SettingsGroup(
          children: [
            if (house != null)
              OmniListRow(
                key: const ValueKey('settings-houses'),
                icon: OmniIcons.home,
                title: 'Houses',
                subtitle: houses == null || houses.length < 2
                    ? 'Showing ${house.name}. Add a second home here'
                    : 'Showing ${house.name} of ${houses.length}',
                chevron: true,
                onTap: () => showHouses(context),
              ),
            OmniListRow(
              key: const ValueKey('settings-rooms'),
              icon: OmniIcons.room,
              title: 'Rooms',
              subtitle: _count(rooms?.length, 'room', 'rooms'),
              chevron: true,
              onTap: () => _push(context, const RoomsPage()),
            ),
            OmniListRow(
              key: const ValueKey('settings-places'),
              icon: OmniIcons.place,
              title: 'Places and people',
              subtitle: switch (presenceShown(presence, zones)) {
                PresenceShown.home => 'You are home',
                PresenceShown.away => 'You are away',
                PresenceShown.notSetUp => '$presenceNotSetUp. Tap to set it up',
                _ => 'Where you are, and how OmniFlow knows',
              },
              chevron: true,
              onTap: () => _push(context, const PlacesPage()),
            ),
            const HomeLocationRow(),
            const SecuritySettingsRow(),
            AlertsSettingsRow(
              mode: mode == null
                  ? null
                  : mode.followPresence
                  ? '${mode.name}, follows who is home'
                  : mode.name,
              divider: setupDone,
            ),
            if (setupDone) const HomeSetupRow(divider: false),
          ],
        ),
        OmniSectionHeader(
          features.backgroundService ? 'This phone' : 'This device',
        ),
        SettingsGroup(
          children: [
            OmniListRow(
              key: const ValueKey('settings-appearance'),
              icon: OmniIcons.color,
              title: 'Appearance',
              subtitle: appearance == null
                  ? 'Colours and background'
                  : AppearancePage.summary(appearance),
              chevron: true,
              divider:
                  features.backgroundService || features.shake || features.nfc,
              onTap: () => _push(context, const AppearancePage()),
            ),
            if (features.backgroundService)
              OmniListRow(
                key: const ValueKey('settings-background'),
                icon: OmniIcons.settings,
                title: 'Phone setup',
                subtitle: switch (access) {
                  null => 'Checking',
                  PhoneAccessState(running: false) => 'Off · automations wait',
                  PhoneAccessState(batteryUnrestricted: false) =>
                    'On · battery saver can stop it',
                  PhoneAccessState(batteryUnrestricted: true) =>
                    'On · battery saver off for OmniFlow',
                  _ => 'On',
                },
                dot: access == null
                    ? null
                    : access.backgroundOk
                    ? StatusKind.online
                    : StatusKind.warning,
                chevron: true,
                divider: features.shake || features.nfc,
                onTap: () => _push(context, const PhoneAccessPage()),
              ),
            if (features.shake) ShakeSceneRow(divider: features.nfc),
            if (features.nfc)
              OmniListRow(
                key: const ValueKey('settings-tags'),
                icon: OmniIcons.tag,
                title: 'NFC',
                subtitle: tags == 0
                    ? 'Hold a tag to the phone to run an automation'
                    : '${_count(tags, 'tag', 'tags')} this phone reads',
                chevron: true,
                divider: false,
                onTap: () => _push(context, const TagsPage()),
              ),
          ],
        ),
        const OmniSectionHeader('Running it'),
        SettingsGroup(
          children: [
            if (features.hubMode) const HomeRunsOnRow(),
            OmniListRow(
              key: const ValueKey('settings-backup'),
              icon: OmniIcons.backup,
              title: 'Backup and restore',
              subtitle: 'Keep a copy of the whole home in a file',
              chevron: true,
              onTap: () => _push(context, const BackupPage()),
            ),
            UpdateAvailableRow(onTap: () => _push(context, const AboutPage())),
            OmniListRow(
              key: const ValueKey('settings-about'),
              icon: OmniIcons.about,
              title: 'Updates and about',
              subtitle: 'OmniFlow $appVersion · what is new, licences',
              chevron: true,
              onTap: () => _push(context, const AboutPage()),
            ),
            const AgentsRow(divider: false),
          ],
        ),
        const SizedBox(height: OmniSpace.sm),
        OmniDisclosure(
          key: const ValueKey('settings-connections'),
          icon: Symbols.cable_rounded,
          title: 'Connections',
          summary: 'MQTT and webhooks',
          children: [
            OmniListRow(
              key: const ValueKey('settings-mqtt'),
              icon: OmniIcons.hub,
              title: 'MQTT',
              subtitle: 'Start automations from messages, and see topics',
              subtitleLines: 2,
              chevron: true,
              onTap: () => _push(context, const MqttBrokersPage()),
            ),
            OmniListRow(
              key: const ValueKey('settings-webhooks'),
              icon: OmniIcons.openLink,
              title: 'Webhooks',
              subtitle: 'Let other services start automations',
              subtitleLines: 2,
              chevron: true,
              divider: false,
              onTap: () => _push(context, const WebhooksPage()),
            ),
          ],
        ),
        OmniDisclosure(
          key: const ValueKey('settings-for-developers'),
          icon: OmniIcons.developer,
          title: 'For developers',
          summary: 'Packets, run log, drivers',
          children: [
            OmniListRow(
              key: const ValueKey('settings-developer'),
              icon: OmniIcons.developer,
              title: 'Developer',
              subtitle: 'Packets, run log, drivers, engine',
              chevron: true,
              divider: false,
              onTap: () => shell.open(const DeveloperLink()),
            ),
          ],
        ),
      ],
    );
  }
}

/// A group of Settings rows on one rounded card.
class SettingsGroup extends StatelessWidget {
  const SettingsGroup({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => OmniCard(
    padding: const EdgeInsets.symmetric(
      horizontal: OmniSpace.md,
      vertical: OmniSpace.xs,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );
}
