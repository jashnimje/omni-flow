package com.jashnm.omniflow_app

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Handler
import android.os.Looper
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/**
 * The microphone for music sync. On omniflow/mic_samples it records with
 * AudioRecord only while the Music sync page listens to the channel and the
 * microphone permission is granted, and sends 100 ms chunks of 16-bit
 * little-endian mono samples as {rate, samples}. Cancelling the stream, or
 * the activity stopping, closes the microphone. omniflow/mic answers
 * "granted". The sound is not analysed here: the engine does that, so every
 * platform behaves the same. The permission is asked for on
 * omniflow/permissions ("microphone").
 */
class MicLevelBridge(private val context: Context, messenger: BinaryMessenger) :
    EventChannel.StreamHandler {
    private val main = Handler(Looper.getMainLooper())
    private var record: AudioRecord? = null
    private var reader: Thread? = null

    @Volatile private var running = false

    init {
        EventChannel(messenger, SAMPLES_CHANNEL).setStreamHandler(this)
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "granted" -> result.success(granted())
                else -> result.notImplemented()
            }
        }
    }

    private fun granted(): Boolean = ContextCompat.checkSelfPermission(
        context,
        Manifest.permission.RECORD_AUDIO,
    ) == PackageManager.PERMISSION_GRANTED

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        if (!granted()) {
            events.error("needs_user", "Allow the microphone for music sync first", null)
            return
        }
        start(events)
    }

    override fun onCancel(arguments: Any?) = stop()

    /** 16 kHz is enough for the beat and is small to pass on; 44.1 kHz is
     * the one rate every phone records at. */
    private fun start(events: EventChannel.EventSink) {
        stop()
        for (rate in intArrayOf(16000, 44100)) {
            val min = AudioRecord.getMinBufferSize(
                rate,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
            )
            if (min <= 0) continue
            val chunk = rate / 10 * 2
            val opened = try {
                AudioRecord(
                    MediaRecorder.AudioSource.MIC,
                    rate,
                    AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT,
                    maxOf(min, chunk * 2),
                )
            } catch (e: SecurityException) {
                null
            } catch (e: IllegalArgumentException) {
                null
            }
            if (opened == null || opened.state != AudioRecord.STATE_INITIALIZED) {
                opened?.release()
                continue
            }
            record = opened
            running = true
            opened.startRecording()
            reader = Thread {
                val buffer = ByteArray(chunk)
                while (running) {
                    var got = 0
                    while (running && got < chunk) {
                        val n = opened.read(buffer, got, chunk - got)
                        if (n <= 0) break
                        got += n
                    }
                    if (!running) break
                    if (got < chunk) {
                        main.post { events.error("unavailable", "The microphone stopped", null) }
                        break
                    }
                    val samples = buffer.copyOf()
                    main.post { if (running) events.success(mapOf("rate" to rate, "samples" to samples)) }
                }
            }.apply {
                name = "omniflow-mic"
                start()
            }
            return
        }
        events.error("unavailable", "The microphone could not be opened", null)
    }

    /** Closes the microphone. Safe to call when it is not open. */
    fun stop() {
        running = false
        val r = record
        record = null
        try {
            r?.stop()
        } catch (e: IllegalStateException) {
            // It never started recording.
        }
        reader?.join(500)
        reader = null
        r?.release()
    }

    companion object {
        private const val CHANNEL = "omniflow/mic"
        private const val SAMPLES_CHANNEL = "omniflow/mic_samples"
    }
}
