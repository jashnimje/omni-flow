package com.jashnm.omniflow_app

import android.Manifest
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import com.pravera.flutter_foreground_task.FlutterForegroundTaskLifecycleListener
import com.pravera.flutter_foreground_task.FlutterForegroundTaskStarter
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/**
 * The phone's own geofencing for places with an area on the map, on the
 * foreground service's Flutter engine. The Dart side (place_geofences.dart)
 * calls `watch` on omniflow/geofence with the places, each `{id, latitude,
 * longitude, radiusM}`. Each becomes a proximity alert of the platform
 * location manager (no other library), whose enter and leave arrive at
 * [GeofenceReceiver] and go out on omniflow/geofence_events as
 * `{"kind": "geofence", "zone", "event": "entered" | "exited"}`.
 *
 * After each `watch` one location fix is read and sent as `{"kind":
 * "location", latitude, longitude, accuracyM}`, so a place the phone is
 * already in counts at once. The engine keeps only which places a fix is
 * in, never the position.
 *
 * Without location access nothing is registered and `watch` answers
 * `{"watching": 0, "reason": "no_location"}`. Without location all the time
 * the alerts still register but Android delivers them only while OmniFlow
 * is on screen, which `watch` says as `"background": false`.
 */
class GeofenceBridge(context: Context) : FlutterForegroundTaskLifecycleListener {
    private val app = context.applicationContext
    private val main = Handler(Looper.getMainLooper())
    private val manager = app.getSystemService(Context.LOCATION_SERVICE) as LocationManager
    private var methods: MethodChannel? = null
    private var events: EventChannel? = null
    private var sink: EventChannel.EventSink? = null
    private val watched = mutableMapOf<String, PendingIntent>()

    override fun onEngineCreate(flutterEngine: FlutterEngine?) {
        val messenger = flutterEngine?.dartExecutor?.binaryMessenger ?: return
        methods = MethodChannel(messenger, METHOD_CHANNEL).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "watch" -> result.success(watch(call.argument<List<Map<String, Any?>>>("places") ?: emptyList()))
                    "fix" -> {
                        readFix()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        events = EventChannel(messenger, EVENT_CHANNEL).apply {
            setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, sink: EventChannel.EventSink) {
                    this@GeofenceBridge.sink = sink
                    active = this@GeofenceBridge
                    flushPending(app)
                }

                override fun onCancel(arguments: Any?) {
                    sink = null
                }
            })
        }
    }

    override fun onTaskStart(starter: FlutterForegroundTaskStarter) {}

    override fun onTaskRepeatEvent() {}

    override fun onTaskDestroy() {}

    override fun onEngineWillDestroy() {
        if (active === this) active = null
        sink = null
        methods?.setMethodCallHandler(null)
        events?.setStreamHandler(null)
        methods = null
        events = null
    }

    private fun granted(permission: String) =
        app.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

    private fun backgroundAllowed() =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.Q ||
            granted(Manifest.permission.ACCESS_BACKGROUND_LOCATION)

    /** Makes [places] the watched set: old alerts go, new ones are added. */
    private fun watch(places: List<Map<String, Any?>>): Map<String, Any?> {
        for (intent in watched.values) {
            try {
                manager.removeProximityAlert(intent)
            } catch (_: SecurityException) {
            }
            intent.cancel()
        }
        watched.clear()
        if (!granted(Manifest.permission.ACCESS_FINE_LOCATION)) {
            return mapOf("watching" to 0, "reason" to "no_location")
        }
        for (place in places) {
            val id = place["id"] as? String ?: continue
            val lat = (place["latitude"] as? Number)?.toDouble() ?: continue
            val lon = (place["longitude"] as? Number)?.toDouble() ?: continue
            val radius = (place["radiusM"] as? Number)?.toFloat() ?: continue
            val intent = Intent(app, GeofenceReceiver::class.java).putExtra(EXTRA_ZONE, id)
            // Mutable: the location manager adds whether the phone entered.
            val pending = PendingIntent.getBroadcast(
                app,
                id.hashCode(),
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or
                    (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0),
            )
            try {
                manager.addProximityAlert(lat, lon, radius, -1, pending)
                watched[id] = pending
            } catch (_: SecurityException) {
                pending.cancel()
            } catch (_: IllegalArgumentException) {
                pending.cancel()
            }
        }
        if (watched.isNotEmpty()) readFix()
        return mapOf("watching" to watched.size, "background" to backgroundAllowed())
    }

    /**
     * One fix: a fresh one where Android 11 and later can give it, else the
     * newest any provider kept within the last ten minutes.
     */
    private fun readFix() {
        if (!granted(Manifest.permission.ACCESS_FINE_LOCATION)) return
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val provider = when {
                    Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                        manager.isProviderEnabled(LocationManager.FUSED_PROVIDER) -> LocationManager.FUSED_PROVIDER
                    manager.isProviderEnabled(LocationManager.NETWORK_PROVIDER) -> LocationManager.NETWORK_PROVIDER
                    else -> LocationManager.GPS_PROVIDER
                }
                manager.getCurrentLocation(provider, null, app.mainExecutor) { location ->
                    if (location != null) sendFix(location) else sendLastKnown()
                }
            } else {
                sendLastKnown()
            }
        } catch (_: SecurityException) {
        } catch (_: IllegalArgumentException) {
            sendLastKnown()
        }
    }

    private fun sendLastKnown() {
        val best = try {
            manager.getProviders(true)
                .mapNotNull { manager.getLastKnownLocation(it) }
                .maxByOrNull { it.elapsedRealtimeNanos }
        } catch (_: SecurityException) {
            null
        } ?: return
        val ageMs = (SystemClock.elapsedRealtimeNanos() - best.elapsedRealtimeNanos) / 1_000_000
        if (ageMs <= FIX_MAX_AGE_MS) sendFix(best)
    }

    private fun sendFix(location: Location) {
        send(
            mapOf(
                "kind" to "location",
                "latitude" to location.latitude,
                "longitude" to location.longitude,
                "accuracyM" to (if (location.hasAccuracy()) location.accuracy.toDouble() else null),
            ),
        )
    }

    private fun send(reading: Map<String, Any?>) {
        main.post { sink?.success(reading) }
    }

    companion object {
        private const val METHOD_CHANNEL = "omniflow/geofence"
        private const val EVENT_CHANNEL = "omniflow/geofence_events"
        const val EXTRA_ZONE = "zone"
        private const val FIX_MAX_AGE_MS = 10 * 60 * 1000L
        private const val PREFS = "omniflow_geofence"
        private const val PENDING = "pending"

        @Volatile private var active: GeofenceBridge? = null

        /**
         * An enter or leave for [zone]. With the engine listening it goes
         * straight on. Otherwise the latest one per place is kept until the
         * service's engine listens again, so a leave while the service was
         * restarting is not lost.
         */
        fun report(context: Context, zone: String, entered: Boolean) {
            val bridge = active
            val reading = mapOf("kind" to "geofence", "zone" to zone, "event" to if (entered) "entered" else "exited")
            if (bridge?.sink != null) {
                bridge.send(reading)
                return
            }
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val kept = prefs.getStringSet(PENDING, emptySet())!!.filterNot { it.startsWith("$zone=") }.toMutableSet()
            kept.add("$zone=${if (entered) "entered" else "exited"}")
            prefs.edit().putStringSet(PENDING, kept).apply()
        }

        private fun flushPending(context: Context) {
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val kept = prefs.getStringSet(PENDING, emptySet())!!
            if (kept.isEmpty()) return
            prefs.edit().remove(PENDING).apply()
            for (entry in kept) {
                val zone = entry.substringBefore('=')
                active?.send(mapOf("kind" to "geofence", "zone" to zone, "event" to entry.substringAfter('=')))
            }
        }
    }
}

/**
 * Where the location manager's proximity alerts land. Not exported: only
 * the system, through OmniFlow's own pending intents, reaches it.
 */
class GeofenceReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val zone = intent.getStringExtra(GeofenceBridge.EXTRA_ZONE) ?: return
        if (!intent.hasExtra(LocationManager.KEY_PROXIMITY_ENTERING)) return
        val entered = intent.getBooleanExtra(LocationManager.KEY_PROXIMITY_ENTERING, false)
        GeofenceBridge.report(context, zone, entered)
    }
}
