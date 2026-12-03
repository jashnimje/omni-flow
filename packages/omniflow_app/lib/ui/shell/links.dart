/// The five tabs, in the order of the navigation bar.
enum ShellTab { home, automations, devices, make, settings }

/// A screen with a link of its own and nothing to name in it, as
/// `/make/terminal`. Its path starts with the tab it opens on, so a link
/// reads by purpose. [aliases] are the older paths that still open it.
enum AppScreen {
  // Home.
  week(ShellTab.home, '/home/week', ['/settings/activity']),

  // Automations.
  scenes(ShellTab.automations, '/automations/scenes'),
  ideas(ShellTab.automations, '/automations/ideas'),
  removed(ShellTab.automations, '/automations/removed'),
  waiting(ShellTab.automations, '/automations/waiting'),
  followSun(ShellTab.automations, '/automations/follow-the-sun', [
    '/settings/sun-lighting',
  ]),
  awayLighting(ShellTab.automations, '/automations/away-lighting', [
    '/settings/away-lighting',
  ]),
  savedValues(ShellTab.automations, '/automations/saved-values', [
    '/settings/variables',
  ]),

  // Devices.
  addSensor(ShellTab.devices, '/devices/add/sensor'),
  tags(ShellTab.devices, '/devices/tags', ['/settings/tags']),

  // Make.
  terminal(ShellTab.make, '/make/terminal', ['/settings/maker-tools']),
  bluetooth(ShellTab.make, '/make/bluetooth'),
  samples(ShellTab.make, '/make/samples'),
  learn(ShellTab.make, '/make/learn'),
  calculators(ShellTab.make, '/make/calculators'),
  pinouts(ShellTab.make, '/make/pinouts'),
  networkScanner(ShellTab.make, '/make/network'),
  ping(ShellTab.make, '/make/ping'),
  wake(ShellTab.make, '/make/wake'),
  speedTest(ShellTab.make, '/make/speed-test'),
  wifiChannels(ShellTab.make, '/make/wifi-channels'),

  // Settings.
  rooms(ShellTab.settings, '/settings/rooms'),
  homeLocation(ShellTab.settings, '/settings/home-location'),
  alerts(ShellTab.settings, '/settings/alerts'),
  appearance(ShellTab.settings, '/settings/appearance'),
  phoneSetup(ShellTab.settings, '/settings/phone-setup'),
  hub(ShellTab.settings, '/settings/home-runs-on', ['/settings/hub']),
  about(ShellTab.settings, '/settings/about', ['/settings/updates']),
  agents(ShellTab.settings, '/settings/agents');

  const AppScreen(this.tab, this.path, [this.aliases = const []]);

  final ShellTab tab;
  final String path;
  final List<String> aliases;

  /// The screen at [path], its own or an alias.
  static AppScreen? at(String path) {
    for (final s in values) {
      if (s.path == path || s.aliases.contains(path)) return s;
    }
    return null;
  }
}

/// A place in the app a notification, a deep link or another screen can
/// open. Each has a location (`/device/desk_lamp`) that survives an Android
/// intent: a notification launches the app with it as the route, through
/// `FlutterForegroundTask.launchApp(link.location)`.
sealed class ShellLink {
  const ShellLink();

  /// The tab it opens on.
  ShellTab get tab;

  String get location;

  /// [location] as a link: a path (`/automation/arrive/run/r1`) or the same
  /// path under `omniflow://open`. Null for anything else, including the
  /// `omniflow://tag/` links written on NFC tags.
  static ShellLink? parse(String? location) {
    if (location == null || location.isEmpty) return null;
    final uri = Uri.tryParse(location);
    if (uri == null) return null;
    if (uri.hasScheme && !(uri.scheme == 'omniflow' && uri.host == 'open')) {
      return null;
    }
    final parts = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (AppScreen.at('/${parts.join('/')}') case final screen?) {
      return ScreenLink(screen);
    }
    return switch (parts) {
      [] || ['home'] => const TabLink(ShellTab.home),
      ['automations'] => const TabLink(ShellTab.automations),
      ['automations', 'import'] => const ImportLink(),
      ['devices'] => const TabLink(ShellTab.devices),
      ['make'] => const TabLink(ShellTab.make),
      ['settings'] => const TabLink(ShellTab.settings),
      ['search'] || ['home', 'search'] => const SearchLink(),
      ['add'] || ['devices', 'add'] => const AddLink(),
      ['add', 'wiz'] || ['devices', 'add', 'wiz'] => const WizImportLink(),
      ['make', 'plug-in'] || ['settings', 'usb'] => const PlugInBoardLink(),
      ['make', 'firmware'] => const FirmwareLink(),
      ['make', 'sample', final id] => SampleLink(id),
      ['make', 'pinout', final id] => PinoutLink(id),
      ['settings', 'houses'] => const HousesLink(),
      ['settings', 'developer'] => const DeveloperLink(),
      ['settings', 'security'] || ['home', 'security'] => const SecurityLink(),
      ['settings', 'mqtt'] => const MqttLink(),
      ['settings', 'webhooks'] => const WebhooksLink(),
      ['settings', 'backup'] => const BackupLink(),
      ['settings', 'backup', 'share'] => const BackupLink(share: true),
      ['settings', 'places'] => const PlacesLink(),
      ['automation', final id] => AutomationLink(id),
      ['automation', final id, 'run', final run] => RunLink(id, run),
      ['review', final id] => ReviewLink(id),
      ['device', final id] => DeviceLink(id),
      ['device', final id, 'history', final key] => HistoryLink(id, key),
      ['logbook'] || ['home', 'logbook'] => const LogbookLink(),
      ['energy'] ||
      ['home', 'energy'] ||
      ['settings', 'energy'] => const EnergyLink(),
      _ => null,
    };
  }

  static String _seg(String s) => Uri.encodeComponent(s);

  @override
  bool operator ==(Object other) =>
      other is ShellLink &&
      other.runtimeType == runtimeType &&
      other.location == location;

  @override
  int get hashCode => location.hashCode;

  @override
  String toString() => location;
}

/// A tab's root.
class TabLink extends ShellLink {
  const TabLink(this.tab);

  @override
  final ShellTab tab;

  @override
  String get location => '/${tab.name}';
}

/// One of the [AppScreen]s.
class ScreenLink extends ShellLink {
  const ScreenLink(this.screen);

  final AppScreen screen;

  @override
  ShellTab get tab => screen.tab;

  @override
  String get location => screen.path;
}

/// A link that runs a step over a tab rather than pushing a page: the add
/// flow, a sheet. [onShownTab] runs it on the tab the user is on.
sealed class ActionLink extends ShellLink {
  const ActionLink();

  bool get onShownTab => false;
}

/// Search and commands, on Home.
class SearchLink extends ShellLink {
  const SearchLink();

  @override
  ShellTab get tab => ShellTab.home;

  @override
  String get location => '/search';
}

/// The add flow, opened on the tab the user is on.
class AddLink extends ActionLink {
  const AddLink();

  @override
  bool get onShownTab => true;

  @override
  ShellTab get tab => ShellTab.devices;

  @override
  String get location => '/add';
}

/// Add, From the WiZ app, as a share from the WiZ app opens it.
class WizImportLink extends ActionLink {
  const WizImportLink();

  @override
  bool get onShownTab => true;

  @override
  ShellTab get tab => ShellTab.devices;

  @override
  String get location => '/add/wiz';
}

/// Make's +: plug a board into this phone and set it up.
class PlugInBoardLink extends ActionLink {
  const PlugInBoardLink();

  @override
  ShellTab get tab => ShellTab.make;

  @override
  String get location => '/make/plug-in';
}

/// Make, Put OmniFlow on a board.
class FirmwareLink extends ActionLink {
  const FirmwareLink();

  @override
  ShellTab get tab => ShellTab.make;

  @override
  String get location => '/make/firmware';
}

/// Settings, Houses: every house, with Add a house.
class HousesLink extends ActionLink {
  const HousesLink();

  @override
  ShellTab get tab => ShellTab.settings;

  @override
  String get location => '/settings/houses';
}

/// One sample program, by its id.
class SampleLink extends ShellLink {
  const SampleLink(this.id);

  final String id;

  @override
  ShellTab get tab => ShellTab.make;

  @override
  String get location => '/make/sample/${ShellLink._seg(id)}';
}

/// One board's pinout, by its map id (`esp32_devkitc`).
class PinoutLink extends ShellLink {
  const PinoutLink(this.board);

  final String board;

  @override
  ShellTab get tab => ShellTab.make;

  @override
  String get location => '/make/pinout/${ShellLink._seg(board)}';
}

/// Automations, Add from a file: an automation or a template someone
/// shared.
class ImportLink extends ShellLink {
  const ImportLink();

  @override
  ShellTab get tab => ShellTab.automations;

  @override
  String get location => '/automations/import';
}

/// Settings, For developers (packets, run log, drivers, engine).
class DeveloperLink extends ShellLink {
  const DeveloperLink();

  @override
  ShellTab get tab => ShellTab.settings;

  @override
  String get location => '/settings/developer';
}

/// Settings, Places and people: where everyone is, and how OmniFlow
/// knows (Wi-Fi, a beacon, an area on the map).
class PlacesLink extends ShellLink {
  const PlacesLink();

  @override
  ShellTab get tab => ShellTab.settings;

  @override
  String get location => '/settings/places';
}

/// One automation.
class AutomationLink extends ShellLink {
  const AutomationLink(this.id);

  final String id;

  @override
  ShellTab get tab => ShellTab.automations;

  @override
  String get location => '/automation/${ShellLink._seg(id)}';
}

/// One run of an automation, as a failed-run notification opens it.
class RunLink extends ShellLink {
  const RunLink(this.automationId, this.runId);

  final String automationId;
  final String runId;

  @override
  ShellTab get tab => ShellTab.automations;

  @override
  String get location =>
      '/automation/${ShellLink._seg(automationId)}/run/${ShellLink._seg(runId)}';
}

/// The review of an agent-made automation, as an approval request opens it.
class ReviewLink extends ShellLink {
  const ReviewLink(this.id);

  final String id;

  @override
  ShellTab get tab => ShellTab.automations;

  @override
  String get location => '/review/${ShellLink._seg(id)}';
}

/// The home logbook: everything that happened, newest first.
class LogbookLink extends ShellLink {
  const LogbookLink();

  @override
  ShellTab get tab => ShellTab.home;

  @override
  String get location => '/home/logbook';
}

/// The Energy page: each plug, the price, and cost over time.
class EnergyLink extends ShellLink {
  const EnergyLink();

  @override
  ShellTab get tab => ShellTab.home;

  @override
  String get location => '/home/energy';
}

/// One device key's history chart.
class HistoryLink extends ShellLink {
  const HistoryLink(this.id, this.key);

  final String id;
  final String key;

  @override
  ShellTab get tab => ShellTab.devices;

  @override
  String get location =>
      '/device/${ShellLink._seg(id)}/history/${ShellLink._seg(key)}';
}

/// One device's page.
class DeviceLink extends ShellLink {
  const DeviceLink(this.id);

  final String id;

  @override
  ShellTab get tab => ShellTab.devices;

  @override
  String get location => '/device/${ShellLink._seg(id)}';
}

/// Settings, Backup and restore. With [share], it opens the share sheet for
/// the newest automatic backup, as the "Your backup is ready" notification
/// does.
class BackupLink extends ShellLink {
  const BackupLink({this.share = false});

  final bool share;

  @override
  ShellTab get tab => ShellTab.settings;

  @override
  String get location => share ? '/settings/backup/share' : '/settings/backup';
}

/// Settings, Security setup: arm, disarm and the sensors and sirens. The
/// alarm's notification opens it.
class SecurityLink extends ShellLink {
  const SecurityLink();

  @override
  ShellTab get tab => ShellTab.settings;

  @override
  String get location => '/settings/security';
}

/// Settings, Connections, MQTT: the brokers and their topic browser.
class MqttLink extends ShellLink {
  const MqttLink();

  @override
  ShellTab get tab => ShellTab.settings;

  @override
  String get location => '/settings/mqtt';
}

/// Settings, Connections, Webhooks: what other services call on the hub.
class WebhooksLink extends ShellLink {
  const WebhooksLink();

  @override
  ShellTab get tab => ShellTab.settings;

  @override
  String get location => '/settings/webhooks';
}
