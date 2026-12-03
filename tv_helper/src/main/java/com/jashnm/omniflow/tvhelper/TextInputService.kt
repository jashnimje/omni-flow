package com.jashnm.omniflow.tvhelper

import android.inputmethodservice.InputMethodService
import android.net.LocalServerSocket
import android.net.LocalSocket
import android.net.LocalSocketAddress
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.View
import android.widget.TextView
import org.json.JSONException
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.IOException

/**
 * A keyboard that types what OmniFlow sends, in any language, into the
 * field in focus. `input text` over ADB types only plain ASCII, so for
 * anything else OmniFlow makes this the TV's keyboard for a moment, sends
 * the text on the abstract socket [SOCKET] and puts the TV's own keyboard
 * back. Like the pointer, only the ADB shell (uid 2000) and root may
 * connect, and the helper has no network permission.
 */
class TextInputService : InputMethodService() {

    private val main = Handler(Looper.getMainLooper())

    @Volatile
    private var running = false
    private var server: LocalServerSocket? = null

    override fun onCreate() {
        super.onCreate()
        running = true
        Thread({ listen() }, "omniflow-text").start()
    }

    override fun onDestroy() {
        running = false
        try {
            LocalSocket().use { it.connect(LocalSocketAddress(SOCKET)) }
        } catch (e: IOException) {
            // Already gone.
        }
        try {
            server?.close()
        } catch (e: IOException) {
            // Nothing to do.
        }
        super.onDestroy()
    }

    override fun onCreateInputView(): View = TextView(this).apply {
        text = "Typing from OmniFlow"
        setPadding(24, 12, 24, 12)
    }

    private fun listen() {
        val listening = try {
            LocalServerSocket(SOCKET)
        } catch (e: IOException) {
            Log.e(TAG, "cannot listen on @$SOCKET", e)
            return
        }
        server = listening
        while (running) {
            val client = try {
                listening.accept()
            } catch (e: IOException) {
                break
            }
            if (!running) {
                client.close()
                break
            }
            val uid = try {
                client.peerCredentials.uid
            } catch (e: IOException) {
                -1
            }
            if (uid != SHELL_UID && uid != ROOT_UID) {
                Log.w(TAG, "refused a connection from uid $uid")
                client.close()
                continue
            }
            serve(client)
        }
    }

    /** Reads one JSON object a line and types each `text`. */
    private fun serve(client: LocalSocket) {
        try {
            val input = client.inputStream
            val line = ByteArrayOutputStream()
            val buffer = ByteArray(1024)
            while (running) {
                val n = input.read(buffer)
                if (n < 0) break
                for (i in 0 until n) {
                    val b = buffer[i]
                    if (b == '\n'.code.toByte()) {
                        type(line.toString(Charsets.UTF_8.name()))
                        line.reset()
                    } else if (line.size() < MAX_LINE) {
                        line.write(b.toInt())
                    }
                }
            }
        } catch (e: IOException) {
            // The phone went away.
        } finally {
            try {
                client.close()
            } catch (e: IOException) {
                // Nothing to do.
            }
        }
    }

    private fun type(line: String) {
        val text = try {
            JSONObject(line).optString("text", "")
        } catch (e: JSONException) {
            ""
        }
        if (text.isEmpty() || text.length > MAX_TEXT) return
        main.post { currentInputConnection?.commitText(text, 1) }
    }

    companion object {
        private const val TAG = "OmniFlowText"
        const val SOCKET = "omniflow_text"
        private const val SHELL_UID = 2000
        private const val ROOT_UID = 0
        private const val MAX_LINE = 16 * 1024
        private const val MAX_TEXT = 1000
    }
}
