import 'dart:async';

import 'package:flutter/services.dart';
import 'package:omniflow_engine/omniflow_engine.dart' show OmniEngine;

import '../api/engine_calls.dart';
import '../api/engine_client.dart';
import '../api/geo_place_calls.dart';

/// Keeps the phone's geofences on the places with an area on the map, and
/// passes their reports to the engine, inside the service so it works with
/// the screen off. The phone side is GeofenceBridge.kt (and region
/// monitoring on iOS) on two channels:
///
/// - `omniflow/geofence`, method `watch {places: [{id, latitude,
///   longitude, radiusM}]}`, which answers `{watching, background?,
///   reason?}`
/// - `omniflow/geofence_events`, readings `{"kind": "geofence", "zone",
///   "event": "entered" | "exited"}` and `{"kind": "location", latitude,
///   longitude, accuracyM?}`
///
/// The places are read from `zone.list` when it starts and again after any
/// change to places, so a saved or removed area is watched at once.
class PlaceGeofences {
  PlaceGeofences(
    this._engine, {
    MethodChannel? channel,
    Stream<Object?>? reports,
    this.settle = const Duration(milliseconds: 500),
  }) : _channel = channel ?? const MethodChannel(methodChannel),
       _reports =
           reports ?? const EventChannel(eventChannel).receiveBroadcastStream();

  static const methodChannel = 'omniflow/geofence';
  static const eventChannel = 'omniflow/geofence_events';

  final EngineClient _engine;
  final MethodChannel _channel;
  final Stream<Object?> _reports;

  /// How long after a change it waits before reading the places again, so
  /// a burst of saves registers once.
  final Duration settle;

  StreamSubscription<Object?>? _reportSub;
  StreamSubscription<Json>? _eventSub;
  Timer? _again;
  String? _lastWatched;

  /// The last answer of `watch`, for tests and the status of the service.
  Json? get lastWatch => _lastWatch;
  Json? _lastWatch;

  void start() {
    _reportSub ??= _reports.listen(
      (r) => unawaited(_on(r)),
      onError: (Object _) {},
    );
    _eventSub ??= _engine.events.listen((e) {
      if (e['event'] == OmniEngine.deviceChangedEvent) {
        _again?.cancel();
        _again = Timer(settle, () => unawaited(sync()));
      }
    });
    unawaited(sync());
  }

  Future<void> stop() async {
    _again?.cancel();
    await _reportSub?.cancel();
    await _eventSub?.cancel();
    _reportSub = null;
    _eventSub = null;
  }

  /// Registers a geofence for every place that has an area on the map.
  Future<void> sync() async {
    final Json list;
    try {
      list = await _engine.call(EngineCalls.zoneList);
    } on Object {
      return;
    }
    if (list['ok'] == false) return;
    final wanted = GeoPlaceCalls.needGeo(list).toSet();
    final places = [
      for (final z in list['zones'] as List? ?? const [])
        if (z is Map && wanted.contains(z['id']))
          if (GeoPlaceCalls.areaOf(Map<String, Object?>.from(z))
              case final area?)
            {'id': z['id'], ...area.toJson()},
    ];
    final key = '$places';
    if (key == _lastWatched) return;
    try {
      final reply = await _channel.invokeMethod<Map<Object?, Object?>>(
        'watch',
        {'places': places},
      );
      _lastWatched = key;
      _lastWatch = reply == null
          ? null
          : {for (final e in reply.entries) '${e.key}': e.value};
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    }
  }

  Future<void> _on(Object? reading) async {
    if (reading is! Map) return;
    switch (reading['kind']) {
      case 'geofence':
        final zone = reading['zone'];
        final event = reading['event'];
        if (zone is! String || (event != 'entered' && event != 'exited')) {
          return;
        }
        await _send(
          GeoPlaceCalls.phoneGeofence,
          GeoPlaceCalls.geofenceArgs(zone, entered: event == 'entered'),
        );
      case 'location':
        final lat = reading['latitude'];
        final lon = reading['longitude'];
        final accuracy = reading['accuracyM'];
        if (lat is! num || lon is! num) return;
        await _send(
          GeoPlaceCalls.phoneLocation,
          GeoPlaceCalls.locationArgs(
            lat.toDouble(),
            lon.toDouble(),
            accuracyM: accuracy is num ? accuracy.toDouble() : null,
          ),
        );
    }
  }

  Future<void> _send(String command, Json args) async {
    try {
      await _engine.call(command, args);
    } on Object {
      return;
    }
  }
}
