package com.jashnm.omniflow_app

import android.content.Context
import android.content.pm.PackageManager
import android.hardware.ConsumerIrManager
import android.os.Handler
import android.os.Looper
import com.pravera.flutter_foreground_task.FlutterForegroundTaskLifecycleListener
import com.pravera.flutter_foreground_task.FlutterForegroundTaskStarter
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * The omniflow/ir channel: the phone's IR blaster (ConsumerIrManager).
 *
 * `hasIrEmitter` is false on a phone without one and on the emulator.
 * `carrierFrequencies` gives `[[min, max], ...]` in Hz. `transmit` sends
 * one pattern, on and off times in microseconds starting with on, at a
 * carrier in Hz. The engine builds the pattern; nothing here decides what
 * to send. ConsumerIrManager.transmit blocks for as long as the pattern
 * lasts, so it runs off the main thread, one pattern at a time.
 *
 * It sits on the foreground service's engine, where the phone actions
 * run. It needs the TRANSMIT_IR permission, a normal permission granted at
 * install.
 */
class IrBlasterBridge(context: Context) : FlutterForegroundTaskLifecycleListener {
    private val app = context.applicationContext
    private val main = Handler(Looper.getMainLooper())
    private val sender = Executors.newSingleThreadExecutor()
    private var channel: MethodChannel? = null

    private val ir: ConsumerIrManager?
        get() = if (app.packageManager.hasSystemFeature(PackageManager.FEATURE_CONSUMER_IR)) {
            app.getSystemService(Context.CONSUMER_IR_SERVICE) as? ConsumerIrManager
        } else {
            null
        }

    override fun onEngineCreate(flutterEngine: FlutterEngine?) {
        val messenger = flutterEngine?.dartExecutor?.binaryMessenger ?: return
        attach(messenger)
    }

    /** Answers on [messenger], for an engine this bridge is not a listener of. */
    fun attach(messenger: BinaryMessenger) {
        channel?.setMethodCallHandler(null)
        channel = MethodChannel(messenger, CHANNEL).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "hasIrEmitter" -> result.success(ir?.hasIrEmitter() == true)
                    "carrierFrequencies" -> result.success(frequencies())
                    "transmit" -> transmit(call.argument<Int>("frequency"), call.argument<List<Int>>("pattern"), result)
                    else -> result.notImplemented()
                }
            }
        }
    }

    private fun frequencies(): List<List<Int>> {
        val manager = ir ?: return emptyList()
        if (!manager.hasIrEmitter()) return emptyList()
        return manager.carrierFrequencies?.map { listOf(it.minFrequency, it.maxFrequency) } ?: emptyList()
    }

    private fun transmit(frequency: Int?, pattern: List<Int>?, result: MethodChannel.Result) {
        val manager = ir
        if (manager == null || !manager.hasIrEmitter()) {
            result.error("no_emitter", "This phone has no IR blaster", null)
            return
        }
        if (frequency == null || frequency <= 0 || pattern.isNullOrEmpty() || pattern.any { it <= 0 }) {
            result.error("invalid", "That is not an infrared pattern", null)
            return
        }
        val times = pattern.toIntArray()
        sender.execute {
            try {
                manager.transmit(frequency, times)
                main.post { result.success(null) }
            } catch (e: SecurityException) {
                main.post { result.error("denied", "OmniFlow may not use the IR blaster", null) }
            } catch (e: IllegalArgumentException) {
                main.post { result.error("invalid", "The IR blaster refused that pattern", null) }
            } catch (e: RuntimeException) {
                main.post { result.error("failed", "The IR blaster could not send it", null) }
            }
        }
    }

    override fun onTaskStart(starter: FlutterForegroundTaskStarter) {}

    override fun onTaskRepeatEvent() {}

    override fun onTaskDestroy() {}

    override fun onEngineWillDestroy() {
        channel?.setMethodCallHandler(null)
        channel = null
    }

    companion object {
        const val CHANNEL = "omniflow/ir"
    }
}
