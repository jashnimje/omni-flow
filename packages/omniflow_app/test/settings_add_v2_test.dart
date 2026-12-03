import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omniflow_app/ui/add/add_page.dart';
import 'package:omniflow_app/ui/settings/settings_screen.dart';

import 'fake_engine.dart';
import 'screen_harness.dart';

/// A phone in logical pixels (412 x 915 at 3x).
const _phone = Size(1236, 2745);

Finder _key(String key) => find.byKey(ValueKey(key));

/// Taps the header of the collapsed section [key].
Future<void> _open(WidgetTester tester, String key) async {
  await tester.scrollUntilVisible(
    _key(key),
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  await tester.tap(
    find.descendant(of: _key(key), matching: find.byType(InkWell)).first,
  );
  await tester.pumpAndSettle();
}

void main() {
  group('Settings, three groups', () {
    testWidgets('Your home, This phone and Running it in front, the '
        'connections and developer pages each one collapse away', (
      tester,
    ) async {
      await pumpScreen(tester, FakeEngine(), const SettingsScreen());
      for (final header in ['Your home', 'This phone', 'Running it']) {
        expect(find.text(header), findsOneWidget, reason: header);
      }
      for (final row in [
        'settings-rooms',
        'settings-places',
        'settings-home-location',
        'settings-security',
        'settings-alerts',
        'settings-appearance',
        'settings-background',
        'settings-shake-scene',
        'settings-tags',
        'settings-home-runs-on',
        'settings-backup',
        'settings-about',
        'settings-agents',
      ]) {
        expect(_key(row), findsOneWidget, reason: row);
      }
      // Moved out of Settings: the helpers and saved values to
      // Automations, the maker tools and Plug in a board to Make, Your
      // week and Energy to Home.
      for (final row in [
        'settings-variables',
        'settings-sun-lighting',
        'settings-away-lighting',
        'settings-energy',
        'settings-usb',
        'settings-activity',
        'settings-maker-tools',
        'settings-more',
      ]) {
        expect(_key(row), findsNothing, reason: '$row moved out of Settings');
      }
      const connections = ['settings-mqtt', 'settings-webhooks'];
      for (final row in [...connections, 'settings-developer']) {
        expect(_key(row), findsNothing, reason: '$row is behind a section');
      }
      await _open(tester, 'settings-connections');
      for (final row in connections) {
        expect(_key(row), findsOneWidget, reason: row);
      }
      expect(_key('settings-developer'), findsNothing);
      // For developers is one level deep: open it and Developer is there.
      await _open(tester, 'settings-for-developers');
      expect(_key('settings-developer'), findsOneWidget);
    });

    testWidgets('Connections reads as a closed button with its summary', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pumpScreen(tester, FakeEngine(), const SettingsScreen());
      expect(
        tester.getSemantics(find.bySemanticsLabel(RegExp('^Connections, '))),
        matchesSemantics(
          isButton: true,
          hasExpandedState: true,
          isExpanded: false,
          hasTapAction: true,
          label: 'Connections, MQTT and webhooks',
        ),
      );
      handle.dispose();
    });

    testWidgets('holds at 200% text on a phone', (tester) async {
      tester.view.devicePixelRatio = 3;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpScreen(
        tester,
        FakeEngine(),
        const SettingsScreen(),
        size: _phone,
      );
      expect(tester.takeException(), isNull);
      await _open(tester, 'settings-connections');
      await _open(tester, 'settings-for-developers');
      expect(tester.takeException(), isNull);
    });
  });

  group('Add, design v2', () {
    testWidgets('the kinds are big tiles in front, the rarer ways behind '
        'More ways to add', (tester) async {
      await pumpScreen(tester, FakeEngine(), const AddPage());
      for (final tile in ['manual-tag', 'manual-place']) {
        expect(
          find.byWidgetPredicate(
            (w) => w is AddKindTile && w.key == ValueKey(tile),
          ),
          findsOneWidget,
          reason: tile,
        );
      }
      expect(tester.getSize(_key('manual-tag')).height, greaterThan(100));
      const behind = [
        'manual-weather',
        'manual-usb-board',
        'manual-firmware',
        'add-by-driver',
      ];
      for (final row in behind) {
        expect(_key(row), findsNothing, reason: '$row is behind a section');
      }
      await _open(tester, 'add-more-ways');
      for (final row in behind) {
        expect(_key(row), findsOneWidget, reason: row);
      }
    });

    testWidgets('two tiles across, one across at 200% text', (tester) async {
      tester.view.devicePixelRatio = 3;
      // A phone's width, tall enough that the lazy list builds every tile.
      await pumpScreen(
        tester,
        FakeEngine(),
        const AddPage(),
        size: const Size(1236, 9000),
      );
      Rect tile(int i) => tester.getRect(find.byType(AddKindTile).at(i));
      expect(tile(0).top, tile(1).top, reason: 'side by side at 100%');
      final half = tile(0).width;

      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tile(0).width, greaterThan(half * 1.8), reason: 'one across');
    });
  });
}
