import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:omniflow_app/api/suggestion_calls.dart';
import 'package:omniflow_app/service/ble.dart';
import 'package:omniflow_app/service/sample_images.dart';
import 'package:omniflow_app/service/wifi_scan.dart';
import 'package:omniflow_app/state/providers.dart'
    show wifiNamePermissionProvider;
import 'package:omniflow_app/tools/ble/adverts.dart';
import 'package:omniflow_app/ui/add/add_page.dart';
import 'package:omniflow_app/ui/add/add_sensor_page.dart';
import 'package:omniflow_app/ui/automations/form_parts.dart' show DayChips;
import 'package:omniflow_app/ui/boards/add_pin_page.dart';
import 'package:omniflow_app/ui/boards/board_page.dart';
import 'package:omniflow_app/ui/boards/pin_parts.dart';
import 'package:omniflow_app/ui/design/design.dart';
import 'package:omniflow_app/ui/devices/device_page.dart';
import 'package:omniflow_app/ui/home/search_page.dart';
import 'package:omniflow_app/ui/make/make_screen.dart';
import 'package:omniflow_app/ui/settings/settings_screen.dart';
import 'package:omniflow_app/ui/shell/shell.dart';
import 'package:omniflow_app/ui/shell/tabs.dart';
import 'package:omniflow_app/ui/tools/network/network_providers.dart';
import 'package:omniflow_app/ui/tools/samples_page.dart';
import 'package:omniflow_app/ui/tools/tool_providers.dart';

import 'boards_test.dart' show board, describe;
import 'fake_engine.dart';
import 'screen_harness.dart';
import 'section_helpers.dart';

/// A phone in logical pixels (412 x 915 at 3x).
const _phone = Size(1236, 2745);

Finder _key(String key) => find.byKey(ValueKey(key));

class _Radio implements BleRadio {
  final adverts = StreamController<BleAdvert>.broadcast();

  @override
  Future<BleReady> prepare() async => BleReady.ready;

  @override
  Stream<BleAdvert> scan() => adverts.stream;

  @override
  Future<BleUartLink> connectUart(String id) => throw StateError('none');
}

class _Images implements SampleImages {
  @override
  Future<Uint8List> image(
    String name, {
    void Function(double)? onProgress,
  }) async => Uint8List(8);
}

class _Scanner implements WifiScanner {
  @override
  bool get scansInApp => true;

  @override
  Future<WifiScan> scan() async =>
      (state: WifiScanState.ok, networks: const <Map<String, Object?>>[]);
}

class _FileBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async =>
      ByteData.sublistView(File(key).readAsBytesSync());

  @override
  Future<String> loadString(String key, {bool cache = true}) async =>
      File(key).readAsStringSync();
}

/// The tools' radios and files, faked, so every Make page opens.
List<Override> _tools() => [
  terminalPrefsStoreProvider.overrideWithValue(MemoryTerminalPrefsStore()),
  bleRadioProvider.overrideWithValue(_Radio()),
  sampleImagesProvider.overrideWithValue(_Images()),
  sampleBundleProvider.overrideWithValue(_FileBundle()),
  sampleTempDirProvider.overrideWithValue(() async => Directory.systemTemp),
  flashRouteProvider.overrideWithValue(FlashRoute.phone),
  netSystemProvider.overrideWithValue(NetSystem.android),
  wifiScannerProvider.overrideWithValue(_Scanner()),
  wifiNamePermissionProvider.overrideWithValue(() async => true),
];

/// Holds `board.describe` until [answer] completes.
class _SlowDescribe extends FakeEngine {
  final answer = Completer<void>();

  @override
  Future<Map<String, Object?>> call(
    String command, [
    Map<String, Object?> args = const {},
  ]) async {
    if (command == 'board.describe') await answer.future;
    return super.call(command, args);
  }
}

ShellController _shell(WidgetTester tester) => ProviderScope.containerOf(
  tester.element(find.byType(OmniShell, skipOffstage: false)),
).read(shellControllerProvider);

Map<String, Object?> _security({
  String state = 'disarmed',
  String words = 'Off',
  String? mode,
}) => {
  'ok': true,
  'state': state,
  'words': words,
  'mode': mode,
  'settings': {
    'sensors': [
      {'ref': 'hall.occupancy', 'trips': true, 'away': true},
    ],
    'entryDelaySeconds': 30,
    'exitDelaySeconds': 60,
  },
  'sensorChoices': const <Object?>[],
};

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(_key('command-bar'), text);
  await tester.pump(SearchScreen.settle);
  await tester.pumpAndSettle();
}

void main() {
  late FakeEngine engine;

  setUp(() {
    engine = FakeEngine();
    engine.devices = [FakeEngine.lamp(), board];
    engine.answers['board.describe'] = {
      'ok': true,
      'id': 'desk',
      'live': true,
      'describe': describe,
    };
  });

  group('the Make tab', () {
    testWidgets('is the fourth of five tabs, always shown', (tester) async {
      await pumpApp(tester, engine, overrides: _tools());
      final bar = tester.widget<NavigationBar>(_key('shell-tabs'));
      expect(
        [for (final d in bar.destinations) (d as NavigationDestination).label],
        ['Home', 'Automations', 'Devices', 'Make', 'Settings'],
      );
      await openTab(tester, 'Make');
      expect(find.byType(MakeScreen), findsOneWidget);
      expect(_shell(tester).tab, ShellTab.make);
    });

    testWidgets('carries on with a board, lists boards, learning, the '
        'tools and the programs, and keeps look-ups collapsed', (tester) async {
      engine.devices = [
        FakeEngine.lamp(),
        board,
        {...board, 'id': 'attic', 'name': 'Attic board'},
      ];
      await pumpScreen(tester, engine, const MakeScreen(), overrides: _tools());
      for (final header in [
        'Continue',
        'Your boards',
        'Learn electronics',
        'Talk to a board',
        'Programs',
      ]) {
        expect(find.text(header), findsOneWidget, reason: header);
      }
      expect(
        find.descendant(
          of: _key('make-continue'),
          matching: find.text('Attic board'),
        ),
        findsOneWidget,
      );
      expect(_key('make-board-desk'), findsOneWidget);
      expect(
        find.descendant(
          of: _key('make-board-desk'),
          matching: find.textContaining('Running OmniFlow'),
        ),
        findsOneWidget,
      );
      expect(find.text('Lessons are coming'), findsOneWidget);
      for (final row in [
        'tools-terminal',
        'tools-ble',
        'tools-samples',
        'tools-firmware',
      ]) {
        expect(_key(row), findsOneWidget, reason: row);
      }
      // Look things up and the network tools stay one tap away.
      expect(_key('tools-calc'), findsNothing);
      expect(_key('tools-pinouts'), findsNothing);
      expect(_key('tools-net-scan'), findsNothing);
      await openSectionKey(tester, 'make-look-up');
      expect(_key('tools-calc'), findsOneWidget);
      expect(_key('tools-pinouts'), findsOneWidget);
    });

    testWidgets('its + is Plug in a board', (tester) async {
      await pumpScreen(tester, engine, const MakeScreen(), overrides: _tools());
      final plus = tester.widget<OmniIconAction>(_key('make-plug-in'));
      expect(plus.label, 'Plug in a board');
      expect(plus.icon, OmniIcons.add);
    });

    testWidgets('with one board, Your boards is the way back to it', (
      tester,
    ) async {
      await pumpScreen(tester, engine, const MakeScreen(), overrides: _tools());
      expect(_key('make-continue'), findsNothing);
      expect(_key('make-board-desk'), findsOneWidget);
    });

    testWidgets('with no board it says how to start', (tester) async {
      engine.devices = [FakeEngine.lamp()];
      await pumpScreen(tester, engine, const MakeScreen(), overrides: _tools());
      expect(_key('make-continue'), findsNothing);
      expect(_key('make-no-boards'), findsOneWidget);
      expect(_key('make-plug-in-empty'), findsOneWidget);
    });

    testWidgets('Continue is the board opened last', (tester) async {
      engine.devices = [
        FakeEngine.lamp(),
        board,
        {...board, 'id': 'attic', 'name': 'Attic board'},
      ];
      await pumpApp(tester, engine, overrides: _tools());
      await openTab(tester, 'Make');
      expect(
        find.descendant(
          of: _key('make-continue'),
          matching: find.text('Attic board'),
        ),
        findsOneWidget,
        reason: 'with none opened yet, the first by name',
      );
      await tester.tap(_key('make-board-desk'));
      await tester.pumpAndSettle();
      expect(find.byType(BoardPage), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: _key('make-continue'),
          matching: find.text('Desk board'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('the maker tools are no longer under Settings', (tester) async {
      await pumpScreen(tester, engine, const SettingsScreen());
      await openSectionKey(tester, 'settings-connections');
      await openSectionKey(tester, 'settings-for-developers');
      expect(find.textContaining('Maker tools'), findsNothing);
      expect(find.text('Serial terminal'), findsNothing);
      expect(find.text('Plug in a board'), findsNothing);
    });

    testWidgets('holds at 200% text with five tabs', (tester) async {
      tester.view.devicePixelRatio = 3;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpApp(tester, engine, overrides: _tools());
      tester.view.physicalSize = _phone;
      await tester.pumpAndSettle();
      await openTab(tester, 'Make');
      expect(tester.takeException(), isNull);
      for (final key in ['make-look-up', 'make-network']) {
        await tester.scrollUntilVisible(
          _key(key),
          300,
          scrollable: find
              .descendant(
                of: find.byType(MakeScreen),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await openSectionKey(tester, key);
      }
      expect(tester.takeException(), isNull);
      // Every tab label still shows whole, side by side.
      final labels = [
        for (final l in ['Home', 'Automations', 'Devices', 'Make', 'Settings'])
          tester.getRect(
            find.descendant(of: _key('shell-tabs'), matching: find.text(l)),
          ),
      ];
      for (var i = 1; i < labels.length; i++) {
        expect(labels[i].left, greaterThanOrEqualTo(labels[i - 1].right));
      }
      await openTab(tester, 'Settings');
      expect(tester.takeException(), isNull);
    });
  });

  group('the Security chip', () {
    testWidgets('arms away in one tap, and disarms in one tap', (tester) async {
      engine.answers['security.get'] = _security();
      await pumpApp(tester, engine);
      expect(find.text('Security: off'), findsOneWidget);
      await tester.tap(_key('chip-security'));
      await tester.pumpAndSettle();
      expect(engine.callsOf('security.arm').single.$2, {'mode': 'away'});
      expect(engine.callsOf('security.disarm'), isEmpty);

      engine.answers['security.get'] = _security(
        state: 'armed',
        words: 'Armed away',
        mode: 'away',
      );
      engine.eventsOut.add({'event': 'security.changed'});
      await tester.pumpAndSettle();
      expect(find.text('Security: armed'), findsOneWidget);
      await tester.tap(_key('chip-security'));
      await tester.pumpAndSettle();
      expect(engine.callsOf('security.disarm'), hasLength(1));
      expect(engine.callsOf('security.arm'), hasLength(1));
    });

    testWidgets('a long press opens Security setup', (tester) async {
      engine.answers['security.get'] = _security();
      await pumpApp(tester, engine);
      await tester.longPress(_key('chip-security'));
      await tester.pumpAndSettle();
      expect(_key('security-state'), findsOneWidget);
      expect(engine.callsOf('security.arm'), isEmpty);
    });

    testWidgets('a home without security shows no chip', (tester) async {
      await pumpApp(tester, engine);
      expect(_key('chip-security'), findsNothing);
    });
  });

  testWidgets('an offline light keeps its switch, greyed out, with why', (
    tester,
  ) async {
    engine.devices = [
      {...FakeEngine.lamp(), 'online': false},
    ];
    await pumpScreen(tester, engine, const DevicePage(id: 'desk_lamp'));
    final power = _key('device-power-desk_lamp');
    expect(power, findsOneWidget);
    expect(tester.widget<OmniPowerButton>(power).onPressed, isNull);
    expect(find.text('Not answering'), findsOneWidget);
    expect(find.textContaining('switched off at the wall'), findsOneWidget);
    expect(_key('device-retry'), findsOneWidget);
    await tester.tap(power, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(engine.callsOf('device.invoke'), isEmpty);
  });

  group('Add, Sensors', () {
    testWidgets('offers the board first, which opens its Add a sensor or '
        'button', (tester) async {
      await pumpScreen(tester, engine, const AddPage());
      await tester.tap(_key('manual-kind-sensors'));
      await tester.pumpAndSettle();
      expect(find.byType(AddSensorPage), findsOneWidget);
      expect(
        tester.getTopLeft(_key('add-sensor-board')).dy,
        lessThan(tester.getTopLeft(_key('add-sensor-other')).dy),
      );
      await tester.tap(_key('add-sensor-board'));
      await tester.pumpAndSettle();
      expect(find.byType(AddPinPage), findsOneWidget);
      expect(find.text('Add a sensor or button'), findsWidgets);
      expect(_key('part-motion'), findsOneWidget);
    });

    testWidgets('with several boards it asks which', (tester) async {
      engine.devices = [
        board,
        {...board, 'id': 'attic', 'name': 'Attic board'},
      ];
      await pumpScreen(tester, engine, const AddSensorPage());
      await tester.tap(_key('add-sensor-board'));
      await tester.pumpAndSettle();
      await tester.tap(_key('add-sensor-on-attic'));
      await tester.pumpAndSettle();
      expect(tester.widget<AddPinPage>(find.byType(AddPinPage)).id, 'attic');
    });

    testWidgets('Home Assistant and MQTT come second', (tester) async {
      await pumpScreen(tester, engine, const AddSensorPage());
      await tester.tap(_key('add-sensor-other'));
      await tester.pumpAndSettle();
      expect(find.text('Sensors'), findsWidgets);
    });

    testWidgets('the add flow explains GPIO once, links the pinout and the '
        'samples for the part', (tester) async {
      await pumpScreen(tester, engine, const AddPinPage(id: 'desk'));
      await tester.tap(_key('part-motion'));
      await tester.pumpAndSettle();
      expect(_key('part-gpio-note'), findsOneWidget);
      expect(find.textContaining('is a GPIO'), findsOneWidget);
      await tester.tap(_key('part-pinout'));
      await tester.pumpAndSettle();
      expect(_key('pinout-board-esp32'), findsOneWidget);
      expect(sampleQueryFor(PinPart.motion), 'motion');
    });
  });

  group('the board page', () {
    testWidgets('links its pinout, the terminal on its port and the samples', (
      tester,
    ) async {
      await pumpScreen(
        tester,
        engine,
        const BoardPage(id: 'desk'),
        overrides: _tools(),
      );
      for (final row in ['board-pinout', 'board-terminal', 'board-samples']) {
        expect(_key(row), findsOneWidget, reason: row);
      }
      expect(find.text('Add'), findsOneWidget);
      engine.answers['serial.ports'] = {
        'ok': true,
        'ports': [
          {'path': 'usb:1a86:7523', 'kind': 'usb', 'name': 'USB serial'},
        ],
      };
      await tester.tap(_key('board-terminal'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      // One board on USB: the terminal opens on its port.
      expect(find.text('USB serial'), findsWidgets);
      expect(engine.callsOf('serial.ports'), isNotEmpty);
    });

    testWidgets('does not move when its answer comes in', (tester) async {
      final slow = _SlowDescribe()
        ..devices = [board]
        ..answers['board.describe'] = {
          'ok': true,
          'id': 'desk',
          'live': false,
          'seenAt': '2026-11-08T12:50:00Z',
          'describe': describe,
        };
      // Wide enough that the test font's square letters fit the line the
      // phone's font fits; the emulator check covers the phone itself.
      await pumpScreen(
        tester,
        slow,
        const BoardPage(id: 'desk'),
        size: const Size(2400, 5400),
      );
      expect(_key('board-reading'), findsOneWidget);
      final before = tester.getTopLeft(_key('pin-button')).dy;
      slow.answer.complete();
      await tester.pumpAndSettle();
      expect(_key('board-stale'), findsOneWidget);
      expect(tester.getTopLeft(_key('pin-button')).dy, before);
    });
  });

  group('deep links', () {
    final pageLinks = <ShellLink>[
      for (final s in AppScreen.values) ScreenLink(s),
      const SearchLink(),
      const ImportLink(),
      const DeveloperLink(),
      const SecurityLink(),
      const MqttLink(),
      const WebhooksLink(),
      const BackupLink(),
      const PlacesLink(),
      const LogbookLink(),
      const EnergyLink(),
      const DeviceLink('desk_lamp'),
      const HistoryLink('desk_lamp', 'dimming'),
      const AutomationLink('evening'),
      const ReviewLink('evening'),
      const SampleLink('blink'),
      const PinoutLink('pico_w'),
    ];
    const actions = <ShellLink>[
      AddLink(),
      WizImportLink(),
      PlugInBoardLink(),
      FirmwareLink(),
      HousesLink(),
    ];

    test('every link parses back from its location, on its own tab', () {
      for (final link in [
        for (final t in ShellTab.values) TabLink(t),
        ...pageLinks,
        ...actions,
      ]) {
        expect(ShellLink.parse(link.location), link, reason: link.location);
        expect(
          ShellLink.parse('omniflow://open${link.location}'),
          link,
          reason: link.location,
        );
      }
    });

    test('each screen is named by its purpose, under its tab', () {
      for (final s in AppScreen.values) {
        expect(s.path, startsWith('/${s.tab.name}/'), reason: s.name);
      }
      for (final link in pageLinks.whereType<ScreenLink>()) {
        expect(shellPageFor(link), isNotNull, reason: link.location);
      }
    });

    test('the old /settings links still open what moved', () {
      expect(
        ShellLink.parse('/settings/variables'),
        const ScreenLink(AppScreen.savedValues),
      );
      expect(
        ShellLink.parse('/settings/sun-lighting'),
        const ScreenLink(AppScreen.followSun),
      );
      expect(
        ShellLink.parse('/settings/away-lighting'),
        const ScreenLink(AppScreen.awayLighting),
      );
      expect(
        ShellLink.parse('/settings/tags'),
        const ScreenLink(AppScreen.tags),
      );
      expect(
        ShellLink.parse('/settings/maker-tools'),
        const ScreenLink(AppScreen.terminal),
      );
      expect(
        ShellLink.parse('/settings/activity'),
        const ScreenLink(AppScreen.week),
      );
      expect(ShellLink.parse('/settings/energy'), const EnergyLink());
      expect(ShellLink.parse('/settings/usb'), const PlugInBoardLink());
      expect(ShellLink.parse('/logbook'), const LogbookLink());
      for (final kept in [
        '/settings/developer',
        '/settings/security',
        '/settings/mqtt',
        '/settings/webhooks',
        '/settings/backup',
        '/settings/places',
      ]) {
        expect(ShellLink.parse(kept)?.location, kept);
      }
    });

    testWidgets('every page link lands on its screen and tab', (tester) async {
      engine.answers['automation.get'] = {'ok': false};
      await pumpApp(tester, engine, overrides: _tools());
      for (final link in pageLinks) {
        final expected = shellPageFor(link)!.runtimeType;
        await tester.binding.handlePushRoute(link.location);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        expect(tester.takeException(), isNull, reason: link.location);
        expect(_shell(tester).tab, link.tab, reason: link.location);
        expect(
          find.byWidgetPredicate((w) => w.runtimeType == expected),
          findsOneWidget,
          reason: '${link.location} shows $expected',
        );
      }
    });

    testWidgets('the Add a sensor link opens it on Devices', (tester) async {
      await pumpApp(tester, engine, overrides: _tools());
      await tester.binding.handlePushRoute('/devices/add/sensor');
      await tester.pumpAndSettle();
      expect(_shell(tester).tab, ShellTab.devices);
      expect(find.byType(AddSensorPage), findsOneWidget);
    });
  });

  group('search', () {
    const synonyms = {
      'update': 'search-place-Updates and about',
      'sensor': 'search-place-Add a sensor or button',
      'motion': 'search-part-motion',
      'learn': 'search-place-Learn electronics',
      'tutorial': 'search-place-Learn electronics',
      'hub': 'search-place-Home runs on',
      'terminal': 'search-place-Serial terminal',
      'backup': 'search-place-Backup and restore',
    };

    for (final MapEntry(key: word, value: row) in synonyms.entries) {
      testWidgets('"$word" finds something', (tester) async {
        await pumpScreen(
          tester,
          engine,
          const SearchScreen(),
          overrides: _tools(),
        );
        await _type(tester, word);
        expect(_key('search-none'), findsNothing, reason: word);
        await tester.scrollUntilVisible(
          _key(row),
          200,
          scrollable: find.byType(Scrollable).last,
        );
        expect(_key(row), findsOneWidget, reason: word);
      });
    }

    testWidgets('finds samples and help topics too', (tester) async {
      await pumpScreen(
        tester,
        engine,
        const SearchScreen(),
        overrides: _tools(),
      );
      await _type(tester, 'relay');
      expect(_key('search-sample-relay'), findsOneWidget);
      expect(_key('search-part-relay'), findsOneWidget);
      await _type(tester, 'gpio');
      expect(find.text('Parts and pins'), findsOneWidget);
    });

    testWidgets('a screen in Make opens on the Make tab', (tester) async {
      await pumpApp(tester, engine, overrides: _tools());
      await openSearch(tester);
      await _type(tester, 'terminal');
      await tester.tap(_key('search-place-Serial terminal'));
      await tester.pumpAndSettle();
      expect(_shell(tester).tab, ShellTab.make);
    });
  });

  testWidgets('Home keeps one Ideas for you row, which opens Automations', (
    tester,
  ) async {
    engine.answers[SuggestionCalls.list] = {
      'ok': true,
      'suggestions': [
        {
          'id': 's1',
          'words': 'Turn the desk lamp off at 11 PM',
          'spec': const <String, Object?>{},
        },
      ],
    };
    await pumpApp(tester, engine);
    await tester.scrollUntilVisible(
      _key('home-ideas-open'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Ideas for you'), findsOneWidget);
    await tester.tap(_key('home-ideas-open'));
    await tester.pumpAndSettle();
    expect(_shell(tester).tab, ShellTab.automations);
  });

  testWidgets('Weekdays lights Mon to Fri, and the days show it', (
    tester,
  ) async {
    final days = <String>{};
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) =>
                DayChips(days: days, onChanged: () => setState(() {})),
          ),
        ),
      ),
    );
    await tester.tap(_key('days-weekdays'));
    await tester.pumpAndSettle();
    bool on(String k) => tester.widget<OmniFilterChip>(_key(k)).selected;
    expect(on('days-weekdays'), isTrue);
    for (final d in ['mon', 'tue', 'wed', 'thu', 'fri']) {
      expect(on('day-$d'), isTrue, reason: d);
    }
    expect(on('day-sat'), isFalse);
    expect(on('day-sun'), isFalse);
  });

  testWidgets('a sample opens on its own link', (tester) async {
    await pumpScreen(
      tester,
      engine,
      const SampleRoute(id: 'blink'),
      overrides: _tools(),
    );
    expect(find.byType(SamplePage), findsOneWidget);
  });
}
