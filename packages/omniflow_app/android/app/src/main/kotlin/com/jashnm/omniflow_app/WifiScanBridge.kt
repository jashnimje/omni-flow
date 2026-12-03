package com.jashnm.omniflow_app

import android.Manifest
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.location.LocationManager
import android.net.wifi.ScanResult
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * The Wi-Fi networks in reach, on omniflow/wifi_scan, for the channel view.
 * "scan" asks for a fresh scan and answers with the results once Android
 * has them, or with the last results when Android throttles scans (four in
 * two minutes for a foreground app). Android lists networks only with the
 * location permission and location switched on, and the answer says which
 * is missing. The engine reads the list for channels and the quietest one.
 */
class WifiScanBridge(context: Context, messenger: BinaryMessenger) {
    private val app = context.applicationContext
    private val wifi = app.getSystemService(Context.WIFI_SERVICE) as WifiManager
    private val main = Handler(Looper.getMainLooper())

    init {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            if (call.method != "scan") return@setMethodCallHandler result.notImplemented()
            scan(result)
        }
    }

    private fun scan(result: MethodChannel.Result) {
        if (app.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED) {
            return result.success(mapOf("state" to "denied"))
        }
        val location = app.getSystemService(Context.LOCATION_SERVICE) as LocationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && !location.isLocationEnabled) {
            return result.success(mapOf("state" to "location_off"))
        }
        if (!wifi.isWifiEnabled) return result.success(mapOf("state" to "wifi_off"))
        var answered = false
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(c: Context, intent: Intent) {
                if (answered) return
                answered = true
                try {
                    app.unregisterReceiver(this)
                } catch (e: IllegalArgumentException) {
                    // Already gone.
                }
                result.success(results("ok"))
            }
        }
        app.registerReceiver(receiver, IntentFilter(WifiManager.SCAN_RESULTS_AVAILABLE_ACTION))
        @Suppress("DEPRECATION")
        val started = try {
            wifi.startScan()
        } catch (e: SecurityException) {
            false
        }
        val wait = if (started) 8000L else 0L
        main.postDelayed({
            if (answered) return@postDelayed
            answered = true
            try {
                app.unregisterReceiver(receiver)
            } catch (e: IllegalArgumentException) {
                // Already gone.
            }
            result.success(results(if (started) "ok" else "throttled"))
        }, wait)
    }

    private fun results(state: String): Map<String, Any?> {
        val list: List<ScanResult> = try {
            wifi.scanResults ?: emptyList()
        } catch (e: SecurityException) {
            return mapOf("state" to "denied")
        }
        @Suppress("DEPRECATION")
        val current = try {
            wifi.connectionInfo?.bssid
        } catch (e: SecurityException) {
            null
        }
        return mapOf(
            "state" to state,
            "networks" to list.map { r ->
                @Suppress("DEPRECATION")
                val name = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    r.wifiSsid?.toString()?.trim('"') ?: ""
                } else {
                    r.SSID ?: ""
                }
                mapOf(
                    "ssid" to name,
                    "bssid" to r.BSSID,
                    "frequency" to r.frequency,
                    "level" to r.level,
                    "width" to widthOf(r),
                    "current" to (current != null && current.equals(r.BSSID, ignoreCase = true)),
                )
            },
        )
    }

    private fun widthOf(r: ScanResult): Int? = when (r.channelWidth) {
        ScanResult.CHANNEL_WIDTH_20MHZ -> 20
        ScanResult.CHANNEL_WIDTH_40MHZ -> 40
        ScanResult.CHANNEL_WIDTH_80MHZ -> 80
        ScanResult.CHANNEL_WIDTH_160MHZ -> 160
        else -> null
    }

    companion object {
        const val CHANNEL = "omniflow/wifi_scan"
    }
}
