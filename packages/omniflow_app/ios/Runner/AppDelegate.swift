import CoreLocation
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  private var geofences: GeofenceBridge?

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "GeofenceBridge") {
      geofences = GeofenceBridge(messenger: registrar.messenger())
    }
  }
}

/// A place's area on the map through region monitoring, on the same
/// channels as GeofenceBridge.kt on Android: `watch {places}` on
/// omniflow/geofence, and enter, leave and one location fix on
/// omniflow/geofence_events. iOS watches at most 20 regions per app.
final class GeofenceBridge: NSObject, CLLocationManagerDelegate, FlutterStreamHandler {
  private static let prefix = "omniflow."
  private let manager = CLLocationManager()
  private var sink: FlutterEventSink?
  /// What arrived before the engine listened, newest per place.
  private var pending: [String: [String: Any]] = [:]

  init(messenger: FlutterBinaryMessenger) {
    super.init()
    manager.delegate = self
    let methods = FlutterMethodChannel(name: "omniflow/geofence", binaryMessenger: messenger)
    methods.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return }
      switch call.method {
      case "watch":
        let args = call.arguments as? [String: Any]
        result(self.watch(args?["places"] as? [[String: Any]] ?? []))
      case "fix":
        self.manager.requestLocation()
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    FlutterEventChannel(name: "omniflow/geofence_events", binaryMessenger: messenger)
      .setStreamHandler(self)
  }

  private func watch(_ places: [[String: Any]]) -> [String: Any] {
    for region in manager.monitoredRegions where region.identifier.hasPrefix(Self.prefix) {
      manager.stopMonitoring(for: region)
    }
    let status = manager.authorizationStatus
    if status == .notDetermined {
      manager.requestAlwaysAuthorization()
    }
    guard status == .authorizedAlways || status == .authorizedWhenInUse,
      CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self)
    else {
      return ["watching": 0, "reason": "no_location"]
    }
    var count = 0
    for place in places.prefix(20) {
      guard let id = place["id"] as? String,
        let lat = (place["latitude"] as? NSNumber)?.doubleValue,
        let lon = (place["longitude"] as? NSNumber)?.doubleValue,
        let radius = (place["radiusM"] as? NSNumber)?.doubleValue
      else { continue }
      let region = CLCircularRegion(
        center: CLLocationCoordinate2D(latitude: lat, longitude: lon),
        radius: min(radius, manager.maximumRegionMonitoringDistance),
        identifier: Self.prefix + id)
      region.notifyOnEntry = true
      region.notifyOnExit = true
      manager.startMonitoring(for: region)
      manager.requestState(for: region)
      count += 1
    }
    if count > 0 { manager.requestLocation() }
    return ["watching": count, "background": status == .authorizedAlways]
  }

  private func report(_ region: CLRegion, entered: Bool) {
    guard region.identifier.hasPrefix(Self.prefix) else { return }
    let zone = String(region.identifier.dropFirst(Self.prefix.count))
    let reading: [String: Any] = [
      "kind": "geofence", "zone": zone, "event": entered ? "entered" : "exited",
    ]
    if let sink = sink {
      sink(reading)
    } else {
      pending[zone] = reading
    }
  }

  func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
    report(region, entered: true)
  }

  func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
    report(region, entered: false)
  }

  func locationManager(
    _ manager: CLLocationManager, didDetermineState state: CLRegionState, for region: CLRegion
  ) {
    if state == .inside { report(region, entered: true) }
    if state == .outside { report(region, entered: false) }
  }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    guard let fix = locations.last, let sink = sink else { return }
    sink([
      "kind": "location", "latitude": fix.coordinate.latitude,
      "longitude": fix.coordinate.longitude, "accuracyM": fix.horizontalAccuracy,
    ])
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink)
    -> FlutterError?
  {
    sink = events
    for reading in pending.values { events(reading) }
    pending.removeAll()
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    sink = nil
    return nil
  }
}
