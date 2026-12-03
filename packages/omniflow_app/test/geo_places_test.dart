import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omniflow_app/api/engine_calls.dart';
import 'package:omniflow_app/service/place_geofences.dart';
import 'package:omniflow_app/state/device_features.dart';
import 'package:omniflow_app/ui/design/design.dart';
import 'package:omniflow_app/ui/settings/geo_place_page.dart';
import 'package:omniflow_app/ui/settings/home_location_page.dart';
import 'package:omniflow_app/ui/settings/phone_access.dart';
import 'package:omniflow_app/ui/settings/places_page.dart';
import 'package:omniflow_app/ui/shell/links.dart';

import 'fake_engine.dart';
import 'home_redesign_test.dart' show FakeLocation;
import 'screen_harness.dart';

const _lat = 52.3731;
const _lon = 4.8926;

Json _homeZone({bool geo = false}) => {
  'id': 'home',
  'name': 'Home',
  'place': 'home',
  'inside': false,
  'wifi': {
    'ssids': ['HomeNet'],
    'bssids': <String>[],
    'required': false,
  },
  if (geo) 'geo': {'latitude': _lat, 'longitude': _lon, 'radiusM': 150},
};

Json _person(String id, String name, {Object? place, bool home = false}) => {
  'id': id,
  'name': name,
  'driver': 'person',
  'state': {'home': home, 'place': place, 'homeSource': 'gps'},
  'capabilities': const <Object?>[],
};

Json _phone(String id, String name, String person) => {
  'id': id,
  'name': name,
  'driver': 'phone',
  'settings': {'person': person},
  'state': const <String, Object?>{},
  'capabilities': const <Object?>[],
};

FakeEngine _engine({bool geo = false}) => FakeEngine()
  ..answers['zone.list'] = {
    'ok': true,
    'zones': [_homeZone(geo: geo)],
    'needGeo': [if (geo) 'home'],
  }
  ..answers['device.list'] = {
    'ok': true,
    'devices': [
      _person('jade', 'Jade', place: 'home', home: true),
      _person('asha', 'Asha', place: 'office'),
      {
        'id': 'office',
        'name': 'Office',
        'driver': 'place',
        'state': {
          'inside': true,
          'people': ['asha'],
        },
        'capabilities': const <Object?>[],
      },
      _phone('phone', 'Phone', 'jade'),
      _phone('asha_phone', 'Asha\'s phone', 'asha'),
    ],
  }
  ..answers['home.location'] = {'ok': true, 'location': null};

List<Json> _saved(FakeEngine engine) => [
  for (final (c, a) in engine.calls)
    if (c == 'zone.save') Map<String, Object?>.from(a['zone'] as Map),
];

void main() {
  group('Places and people', () {
    testWidgets('shows the area row and where each person is', (tester) async {
      await pumpScreen(tester, _engine(geo: true), const PlacesPage());
      final area = find.byKey(const ValueKey('presence-geo'));
      expect(area, findsOneWidget);
      expect(
        find.descendant(
          of: area,
          matching: find.text('150 m around it, near Amsterdam'),
        ),
        findsOneWidget,
      );
      final jade = find.byKey(const ValueKey('person-jade'));
      expect(
        find.descendant(of: jade, matching: find.text('home')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: jade, matching: find.text('seen by this phone')),
        findsOneWidget,
      );
      final asha = find.byKey(const ValueKey('person-asha'));
      expect(
        find.descendant(of: asha, matching: find.text('at Office')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: asha, matching: find.text('seen by Asha\'s phone')),
        findsOneWidget,
      );
    });

    testWidgets('a place with no area offers to set one up', (tester) async {
      await pumpScreen(tester, _engine(), const PlacesPage());
      final area = find.byKey(const ValueKey('presence-geo'));
      expect(
        find.descendant(of: area, matching: find.text('Set up')),
        findsOneWidget,
      );
    });

    testWidgets('saving Wi-Fi keeps the area on the map', (tester) async {
      final engine = _engine(geo: true);
      await pumpScreen(tester, engine, const PlacesPage());
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('network-HomeNet')),
          matching: find.byType(Switch),
        ),
      );
      await tester.pumpAndSettle();
      expect(_saved(engine).single['geo'], {
        'latitude': _lat,
        'longitude': _lon,
        'radiusM': 150,
      });
    });

    testWidgets('the deep link opens Places and people', (tester) async {
      expect(
        ShellLink.parse('omniflow://open/settings/places'),
        const PlacesLink(),
      );
      expect(const PlacesLink().location, '/settings/places');
    });
  });

  group('Area on the map', () {
    testWidgets('a city and a radius make the circle, and Save sends it', (
      tester,
    ) async {
      final engine = _engine();
      await pumpScreen(
        tester,
        engine,
        GeoPlacePage(zone: _homeZone()),
        overrides: [phoneLocationProvider.overrideWithValue(FakeLocation())],
      );
      expect(find.text('Not picked yet'), findsOneWidget);
      expect(find.text('Pick where the circle goes first.'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('geo-city-search')),
        'Amster',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('geo-city-Amsterdam')));
      await tester.pumpAndSettle();
      expect(find.text('Circle near Amsterdam'), findsOneWidget);
      final slider = find.byKey(const ValueKey('geo-radius'));
      expect(
        find.descendant(of: slider, matching: find.text('150 m')),
        findsOneWidget,
      );
      tester.widget<OmniLabelledSlider>(slider).onChangeEnd!(
        radiusStop(1000).toDouble(),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: slider, matching: find.text('1 km')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('geo-save')));
      await tester.pumpAndSettle();
      final zone = _saved(engine).single;
      expect(zone['id'], 'home');
      expect(zone['wifi'], isNotNull, reason: 'the Wi-Fi stays');
      expect((zone['geo'] as Map)['radiusM'], 1000);
      expect((zone['geo'] as Map)['latitude'], closeTo(52.37, 0.05));
    });

    testWidgets('Use my current location takes the phone\'s fix', (
      tester,
    ) async {
      final engine = _engine();
      await pumpScreen(
        tester,
        engine,
        GeoPlacePage(zone: _homeZone()),
        overrides: [
          phoneLocationProvider.overrideWithValue(
            FakeLocation(fix: (latitude: 12.97, longitude: 77.59)),
          ),
        ],
      );
      await tester.tap(find.byKey(const ValueKey('geo-use-phone')));
      await tester.pumpAndSettle();
      expect(find.text('where this phone is now'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('geo-save')));
      await tester.pumpAndSettle();
      expect(_saved(engine).single['geo'], {
        'latitude': 12.97,
        'longitude': 77.59,
        'radiusM': 150,
      });
    });

    testWidgets('says why when location is refused or missing', (tester) async {
      await pumpScreen(
        tester,
        _engine(),
        GeoPlacePage(zone: _homeZone()),
        overrides: [
          phoneLocationProvider.overrideWithValue(FakeLocation(allowed: false)),
          phoneAccessStateProvider.overrideWith(
            (ref) async => const PhoneAccessState(locationAlways: false),
          ),
        ],
      );
      expect(find.byKey(const ValueKey('geo-needs-always')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('geo-use-phone')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('geo-problem')), findsOneWidget);
    });

    testWidgets('a saved area can be removed, keeping the Wi-Fi', (
      tester,
    ) async {
      final engine = _engine(geo: true);
      await pumpScreen(
        tester,
        engine,
        GeoPlacePage(zone: _homeZone(geo: true)),
        overrides: [phoneLocationProvider.overrideWithValue(FakeLocation())],
      );
      await tester.tap(find.text('Remove the area'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm')));
      await tester.pumpAndSettle();
      final zone = _saved(engine).single;
      expect(zone.containsKey('geo'), isFalse);
      expect(zone['wifi'], isNotNull);
    });

    testWidgets('a desktop says areas are for phones and offers no fix', (
      tester,
    ) async {
      await pumpScreen(
        tester,
        _engine(),
        GeoPlacePage(zone: _homeZone()),
        overrides: [
          deviceFeaturesProvider.overrideWithValue(DeviceFeatures.inApp),
          geoPlacesHereProvider.overrideWithValue(false),
        ],
      );
      expect(find.byKey(const ValueKey('geo-not-here')), findsOneWidget);
      expect(find.byKey(const ValueKey('geo-use-phone')), findsNothing);
    });

    testWidgets('holds at 200% text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpScreen(
        tester,
        _engine(),
        GeoPlacePage(zone: _homeZone(geo: true)),
        size: const Size(1080, 4000),
        overrides: [phoneLocationProvider.overrideWithValue(FakeLocation())],
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('the service\'s geofences', () {
    test('registers the places with an area and passes reports on', () async {
      final engine = _engine(geo: true);
      final channel = const MethodChannel('test/geofence');
      final watched = <Object?>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            watched.add(call.arguments);
            return {'watching': 1, 'background': true};
          });
      final reports = StreamController<Object?>();
      final geofences = PlaceGeofences(
        engine,
        channel: channel,
        reports: reports.stream,
        settle: Duration.zero,
      )..start();
      await pumpEventQueue();
      expect(watched.single, {
        'places': [
          {'id': 'home', 'latitude': _lat, 'longitude': _lon, 'radiusM': 150},
        ],
      });
      expect(geofences.lastWatch, {'watching': 1, 'background': true});

      reports
        ..add({'kind': 'geofence', 'zone': 'home', 'event': 'entered'})
        ..add({
          'kind': 'location',
          'latitude': 1.5,
          'longitude': 2,
          'accuracyM': 30,
        })
        ..add({'kind': 'geofence', 'zone': 'home', 'event': 'odd'});
      await pumpEventQueue();
      final sent = [
        for (final (c, a) in engine.calls)
          if (c.startsWith('phone.')) [c, a],
      ];
      expect(sent, [
        [
          'phone.geofence',
          {'zone': 'home', 'event': 'entered'},
        ],
        [
          'phone.location',
          {'latitude': 1.5, 'longitude': 2.0, 'accuracyM': 30.0},
        ],
      ]);

      // A change to places reads them again; the same set is not sent twice.
      engine.eventsOut.add({'event': 'device.changed', 'command': 'zone.save'});
      await pumpEventQueue();
      expect(watched, hasLength(1));
      engine.answers['zone.list'] = {
        'ok': true,
        'zones': const [],
        'needGeo': const [],
      };
      engine.eventsOut.add({'event': 'device.changed', 'command': 'zone.save'});
      await pumpEventQueue();
      expect(watched.last, {'places': const []});
      await geofences.stop();
      await reports.close();
    });
  });
}
