package com.jashnm.omniflow_app

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothSocket
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import com.pravera.flutter_foreground_task.FlutterForegroundTaskLifecycleListener
import com.pravera.flutter_foreground_task.FlutterForegroundTaskStarter
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.util.UUID
import java.util.concurrent.Executors

/**
 * Classic Bluetooth serial boards (an HC-05, an ESP32 running
 * BluetoothSerial) the phone is paired with, on the foreground service's
 * engine, so the serial terminal reaches them the way it reaches a USB
 * board. omniflow/bt lists the paired boards as `bt:<address>`, connects
 * to their serial port profile, writes and closes. omniflow/bt_data
 * carries each board's bytes and its closing.
 *
 * Pairing itself stays in the phone's Bluetooth settings: Android shows its
 * own PIN prompt there.
 */
class BluetoothSerialBridge(context: Context) : FlutterForegroundTaskLifecycleListener {
    private val app = context.applicationContext
    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newCachedThreadPool()
    private var sink: EventChannel.EventSink? = null
    private val open = java.util.concurrent.ConcurrentHashMap<String, BluetoothSocket>()

    private val adapter: BluetoothAdapter?
        get() = (app.getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager?)?.adapter

    override fun onEngineCreate(flutterEngine: FlutterEngine?) {
        val messenger = flutterEngine?.dartExecutor?.binaryMessenger ?: return
        MethodChannel(messenger, METHODS).setMethodCallHandler { call, result ->
            val path = call.argument<String>("path")
            when (call.method) {
                "ports" -> io.execute { reply(result) { ports() } }
                "open" -> io.execute { reply(result) { connect(path!!); null } }
                "write" -> io.execute {
                    reply(result) {
                        val socket = open[path!!] ?: throw IllegalStateException("$path is not open")
                        socket.outputStream.write(call.argument<ByteArray>("bytes")!!)
                        socket.outputStream.flush()
                        null
                    }
                }
                "close" -> io.execute { reply(result) { close(path!!); null } }
                else -> result.notImplemented()
            }
        }
        EventChannel(messenger, EVENTS).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                sink = events
            }

            override fun onCancel(arguments: Any?) {
                sink = null
            }
        })
    }

    private fun allowed(): Boolean = Build.VERSION.SDK_INT < 31 ||
        app.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED

    /** The paired boards, or nothing when Bluetooth is off or not allowed. */
    @SuppressLint("MissingPermission")
    private fun ports(): List<Map<String, Any?>> {
        val adapter = adapter ?: return emptyList()
        if (!allowed() || !adapter.isEnabled) return emptyList()
        return adapter.bondedDevices
            // Classic or dual mode: a BLE-only device has no serial port.
            .filter { it.type != android.bluetooth.BluetoothDevice.DEVICE_TYPE_LE }
            .map {
                mapOf(
                    "path" to "bt:${it.address}",
                    "kind" to "bluetooth",
                    "name" to (it.name ?: it.address),
                    "open" to open.containsKey("bt:${it.address}"),
                )
            }
    }

    @SuppressLint("MissingPermission")
    private fun connect(path: String) {
        close(path)
        if (!allowed()) throw SecurityException("OmniFlow may not use Bluetooth yet: allow Nearby devices first")
        val adapter = adapter ?: throw IllegalStateException("this phone has no Bluetooth")
        if (!adapter.isEnabled) throw IllegalStateException("Bluetooth is off")
        val device = adapter.getRemoteDevice(path.removePrefix("bt:"))
        // Discovery slows a connection down, and nothing here needs it.
        adapter.cancelDiscovery()
        val socket = try {
            device.createRfcommSocketToServiceRecord(SPP).also { it.connect() }
        } catch (e: Exception) {
            // Boards that pair without a PIN often take only the insecure link.
            device.createInsecureRfcommSocketToServiceRecord(SPP).also { it.connect() }
        }
        open[path] = socket
        io.execute { read(path, socket) }
    }

    private fun read(path: String, socket: BluetoothSocket) {
        val buffer = ByteArray(1024)
        try {
            val input = socket.inputStream
            while (true) {
                val n = input.read(buffer)
                if (n < 0) break
                if (n > 0) emit(mapOf("event" to "data", "path" to path, "bytes" to buffer.copyOf(n)))
            }
        } catch (_: Exception) {
            // Closed by us, or the board went out of range.
        }
        if (open.remove(path, socket)) {
            try {
                socket.close()
            } catch (_: Exception) {
            }
        }
        emit(mapOf("event" to "closed", "path" to path))
    }

    private fun close(path: String) {
        val socket = open.remove(path) ?: return
        try {
            socket.close()
        } catch (_: Exception) {
        }
    }

    private fun emit(event: Map<String, Any?>) {
        main.post { sink?.success(event) }
    }

    private fun reply(result: MethodChannel.Result, work: () -> Any?) {
        try {
            val value = work()
            main.post { result.success(value) }
        } catch (e: Exception) {
            main.post { result.error("device_error", e.message ?: e.javaClass.simpleName, null) }
        }
    }

    override fun onTaskStart(starter: FlutterForegroundTaskStarter) {}

    override fun onTaskRepeatEvent() {}

    override fun onTaskDestroy() {
        for (path in open.keys.toList()) close(path)
    }

    override fun onEngineWillDestroy() {}

    private companion object {
        const val METHODS = "omniflow/bt"
        const val EVENTS = "omniflow/bt_data"

        /** The serial port profile every Bluetooth serial board offers. */
        val SPP: UUID = UUID.fromString("00001101-0000-1000-8000-00805F9B34FB")
    }
}
