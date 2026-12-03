import 'engine_calls.dart' show Json;

/// The calls for a place's area on the map, with their argument shapes and
/// the fields read back, so a change in shape is made here only. Each
/// follows the engine's handler of the same name.
abstract final class GeoPlaceCalls {
  /// `{zone, event: entered | exited, phone?}`: the phone's own geofence.
  static const phoneGeofence = 'phone.geofence';

  /// `{latitude, longitude, accuracyM?, phone?}`: a location fix, kept
  /// only as which places it is inside.
  static const phoneLocation = 'phone.location';

  static Json geofenceArgs(String zone, {required bool entered}) => {
    'zone': zone,
    'event': entered ? 'entered' : 'exited',
  };

  static Json locationArgs(
    double latitude,
    double longitude, {
    double? accuracyM,
  }) => {'latitude': latitude, 'longitude': longitude, 'accuracyM': ?accuracyM};

  /// The ids of the places to register geofences for, from `zone.list`.
  static List<String> needGeo(Json zoneList) => [
    for (final id in zoneList['needGeo'] as List? ?? const [])
      if (id is String) id,
  ];

  /// A zone's area on the map, from a `zone.list` row, or null.
  static GeoArea? areaOf(Json zone) {
    final geo = zone['geo'];
    if (geo is! Map) return null;
    final lat = geo['latitude'];
    final lon = geo['longitude'];
    final radius = geo['radiusM'];
    if (lat is! num || lon is! num) return null;
    return GeoArea(
      lat.toDouble(),
      lon.toDouble(),
      radius is num ? radius.toDouble() : GeoArea.defaultRadiusM,
    );
  }
}

/// A circle around a place: its centre and how wide it is.
class GeoArea {
  const GeoArea(this.latitude, this.longitude, this.radiusM);

  /// The engine's limits for the radius, in metres.
  static const minRadiusM = 50.0;
  static const maxRadiusM = 5000.0;
  static const defaultRadiusM = 150.0;

  final double latitude;
  final double longitude;
  final double radiusM;

  Json toJson() => {
    'latitude': latitude,
    'longitude': longitude,
    'radiusM': radiusM.round(),
  };
}
