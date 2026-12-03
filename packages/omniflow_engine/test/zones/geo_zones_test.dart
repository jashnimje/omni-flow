import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:test/test.dart';

final t0 = DateTime(2026, 12, 2, 18);
DateTime s(int seconds) => t0.add(Duration(seconds: seconds));

/// A house near the Dam square, and points a set distance north of it.
const homeLat = 52.3731;
const homeLon = 4.8926;

/// [metres] north of home, in degrees of latitude.
double north(double metres) => homeLat + metres / 111195;

ZoneSpec geoHome({Map<String, Object?>? wifi, num radius = 150}) =>
    ZoneSpec.parse({
      'id': 'home',
      'name': 'Home',
      'geo': {'latitude': homeLat, 'longitude': homeLon, 'radiusM': radius},
      'wifi': ?wifi,
    });

void main() {
  group('a place with an area on the map', () {
    test('parses, keeps its circle in its JSON, and checks the ranges', () {
      final zone = geoHome();
      expect(zone.geo!.radiusM, 150);
      expect(zone.toJson()['geo'], {
        'latitude': homeLat,
        'longitude': homeLon,
        'radiusM': 150.0,
      });
      expect(
        ZoneSpec.parse({
          'id': 'x',
          'geo': {'latitude': 1, 'longitude': 2},
        }).geo!.radiusM,
        GeoSettings.defaultRadiusM,
      );
      for (final (geo, path) in [
        ({'latitude': 91, 'longitude': 0}, r'$.geo.latitude'),
        ({'latitude': 0, 'longitude': -181}, r'$.geo.longitude'),
        ({'latitude': 0, 'longitude': 0, 'radiusM': 20}, r'$.geo.radiusM'),
        ({'latitude': 0, 'longitude': 0, 'radiusM': 6000}, r'$.geo.radiusM'),
        ({'latitude': '52', 'longitude': 0}, r'$.geo.latitude'),
        ({'latitude': 0, 'longitude': 0, 'size': 2}, r'$.geo.size'),
      ]) {
        expect(
          () => ZoneSpec.parse({'id': 'x', 'geo': geo}),
          throwsA(
            isA<ValidationException>().having(
              (e) => e.issues.map((i) => i.path),
              'paths',
              contains(path),
            ),
          ),
          reason: '$geo',
        );
      }
    });

    test('the distance helper reads metres', () {
      expect(
        geoDistanceM(homeLat, homeLon, north(100), homeLon),
        closeTo(100, 1),
      );
      expect(geoDistanceM(homeLat, homeLon, homeLat, homeLon), 0);
    });

    test('the phone\'s geofence moves it in and out', () {
      final tracker = ZoneTracker([geoHome()]);
      expect(
        tracker.geofence('home', true, s(0)).single.transition,
        ZoneTransition.entered,
      );
      expect(tracker.isInside('home'), isTrue);
      expect(tracker.geofence('home', true, s(1)), isEmpty);
      expect(
        tracker.geofence('home', false, s(2)).single.transition,
        ZoneTransition.exited,
      );
      expect(
        tracker.geofence('nowhere', true, s(3)),
        isEmpty,
        reason: 'an unknown place is ignored',
      );
    });

    test(
      'a location fix enters at the edge and leaves only past the margin',
      () {
        final tracker = ZoneTracker([geoHome()]);
        expect(tracker.location(north(400), homeLon, s(0)), isEmpty);
        expect(
          tracker.location(north(140), homeLon, s(1)).single.transition,
          ZoneTransition.entered,
        );
        // 30 m past the 150 m edge is inside the exit margin (30 m here).
        expect(tracker.location(north(175), homeLon, s(2)), isEmpty);
        expect(tracker.isInside('home'), isTrue);
        expect(
          tracker.location(north(200), homeLon, s(3)).single.transition,
          ZoneTransition.exited,
        );
        // Coming back to the same spot is not inside until within the radius.
        expect(tracker.location(north(170), homeLon, s(4)), isEmpty);
      },
    );

    test('a fix whose accuracy is wider than the circle says nothing', () {
      final tracker = ZoneTracker([geoHome(radius: 100)]);
      expect(tracker.location(homeLat, homeLon, s(0), accuracyM: 500), isEmpty);
      expect(tracker.isInside('home'), isFalse);
      expect(
        tracker.location(homeLat, homeLon, s(1), accuracyM: 40),
        hasLength(1),
      );
    });

    test('Wi-Fi and the circle are fused: inside while either says so', () {
      final tracker = ZoneTracker([
        geoHome(
          wifi: {
            'ssids': ['HomeNet'],
            'awayAfterMs': 0,
          },
        ),
      ]);
      // In the street: the circle says here before the Wi-Fi joins.
      expect(tracker.geofence('home', true, s(0)), hasLength(1));
      expect(tracker.wifi('HomeNet', null, s(1)), isEmpty);
      // Out of the circle on a far corner of the garden, still on the Wi-Fi.
      expect(tracker.geofence('home', false, s(2)), isEmpty);
      expect(tracker.isInside('home'), isTrue);
      // Off the Wi-Fi as well is leaving.
      expect(
        tracker.wifi('Cafe', null, s(3)).single.transition,
        ZoneTransition.exited,
      );
      // The Wi-Fi alone brings it back.
      expect(tracker.wifi('HomeNet', null, s(4)), hasLength(1));
      // Off the Wi-Fi while still in the circle stays inside.
      expect(tracker.geofence('home', true, s(5)), isEmpty);
      expect(tracker.wifi(null, null, s(6)), isEmpty);
      expect(tracker.isInside('home'), isTrue);
    });

    test('a restore puts the circle back inside, and a fix still exits', () {
      final tracker = ZoneTracker([geoHome()])..restore({'home': true}, s(0));
      expect(tracker.isInsideGeo('home'), isTrue);
      expect(tracker.location(north(10), homeLon, s(1)), isEmpty);
      expect(
        tracker.location(north(900), homeLon, s(2)).single.transition,
        ZoneTransition.exited,
      );
    });

    test('lists the places that need a geofence', () {
      final tracker = ZoneTracker([
        geoHome(),
        ZoneSpec.parse({
          'id': 'office',
          'wifi': {
            'ssids': ['Work'],
          },
        }),
      ]);
      expect([for (final z in tracker.geoZones) z.id], ['home']);
    });
  });
}
