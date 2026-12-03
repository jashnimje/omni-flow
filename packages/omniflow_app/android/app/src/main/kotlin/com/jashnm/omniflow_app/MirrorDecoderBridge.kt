package com.jashnm.omniflow_app

import android.content.Context
import android.media.MediaCodec
import android.media.MediaFormat
import android.net.LocalSocket
import android.net.LocalSocketAddress
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.Surface
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.io.DataInputStream
import java.io.EOFException
import java.io.File
import java.io.IOException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * The live TV mirror's decoder, on omniflow/mirror. `open` connects to the
 * session's socket the engine made in the app's private files
 * (`files/omniflow/mirror/<random>.sock`, mode 0600 in a 0700 folder), sends
 * the session token first, and decodes the H.264 packets with MediaCodec
 * onto a Flutter texture the page draws with a Texture widget. Each packet
 * is one encoder output: a 13-byte header (u32 length, a flags byte with
 * bit 0 config and bit 1 key frame, u64 PTS in microseconds) and the Annex B
 * bytes. The config packet is split on its start codes into SPS and PPS, the
 * decoder's csd-0 and csd-1, and its u64 is the picture size from the SPS
 * (width high, height low), which sizes the texture. `close` ends it.
 * Events go back as `event` calls: `size` when the picture size changes
 * (a rotation), `ended` when the stream stops.
 */
class MirrorDecoderBridge(
    context: Context,
    messenger: BinaryMessenger,
    private val textures: TextureRegistry,
) {
    private val folder = File(context.applicationContext.filesDir, "omniflow/mirror").canonicalPath
    private val channel = MethodChannel(messenger, CHANNEL)
    private val main = Handler(Looper.getMainLooper())
    private val sessions = mutableMapOf<Long, Session>()

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "open" -> {
                    val socket = call.argument<String>("socket")
                    val token = call.argument<String>("token")
                    val width = call.argument<Int>("width") ?: 0
                    val height = call.argument<Int>("height") ?: 0
                    if (socket == null || token == null || !inFolder(socket) || !TOKEN.matches(token) ||
                        width !in 1..MAX_SIDE || height !in 1..MAX_SIDE
                    ) {
                        return@setMethodCallHandler result.error("invalid", "Not a mirror session of this app", null)
                    }
                    val producer = textures.createSurfaceProducer()
                    producer.setSize(width, height)
                    val id = producer.id()
                    val session = Session(main, producer, socket, token, width, height) { event ->
                        main.post { channel.invokeMethod("event", event + ("texture" to id)) }
                    }
                    sessions[id] = session
                    session.start()
                    result.success(id)
                }
                "close" -> {
                    val id = call.argument<Number>("texture")?.toLong()
                    if (id != null) sessions.remove(id)?.close()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    /** Only a socket in the app's own mirror folder: the engine never names another. */
    private fun inFolder(path: String): Boolean {
        val file = File(path)
        return file.parentFile?.canonicalPath == folder && file.name.matches(SOCKET_NAME)
    }

    /** Ends every session, for the activity going away. */
    fun close() {
        sessions.values.forEach { it.close() }
        sessions.clear()
        channel.setMethodCallHandler(null)
    }

    private class Session(
        private val main: Handler,
        private val producer: TextureRegistry.SurfaceProducer,
        private val path: String,
        private val token: String,
        private var width: Int,
        private var height: Int,
        private val emit: (Map<String, Any?>) -> Unit,
    ) {
        private val lock = Object()
        private val socket = LocalSocket()
        private var codec: MediaCodec? = null
        private var sps: ByteArray? = null
        private var pps: ByteArray? = null

        /** Set when Flutter gave a new surface: the decoder starts again on it at the next key frame. */
        @Volatile private var surfaceChanged = false
        @Volatile private var running = true
        private val info = MediaCodec.BufferInfo()
        private var frames = 0L
        private val thread = Thread({ run() }, "omniflow-mirror")

        fun start() {
            producer.setCallback(object : TextureRegistry.SurfaceProducer.Callback {
                override fun onSurfaceAvailable() {
                    surfaceChanged = true
                }

                override fun onSurfaceCleanup() {
                    // The surface goes when the app is in the background:
                    // the decoder must stop drawing on it first.
                    synchronized(lock) { releaseCodec() }
                }
            })
            thread.start()
        }

        fun close() {
            running = false
            try {
                socket.shutdownInput()
            } catch (_: IOException) {
            }
            try {
                socket.close()
            } catch (_: IOException) {
            }
            thread.join(1000)
            synchronized(lock) { releaseCodec() }
            producer.release()
        }

        private fun run() {
            var why = "ended"
            try {
                socket.connect(LocalSocketAddress(path, LocalSocketAddress.Namespace.FILESYSTEM))
                socket.outputStream.write(token.toByteArray(Charsets.US_ASCII))
                socket.outputStream.flush()
                val input = DataInputStream(socket.inputStream.buffered(256 * 1024))
                val header = ByteArray(HEADER)
                while (running) {
                    input.readFully(header)
                    val length = u32(header, 0)
                    if (length < 0 || length > MAX_PACKET) throw IOException("a packet of $length bytes")
                    val flags = header[4].toInt()
                    val pts = u64(header, 5)
                    val payload = ByteArray(length)
                    input.readFully(payload)
                    synchronized(lock) { take(payload, flags and 1 != 0, flags and 2 != 0, pts) }
                }
            } catch (_: EOFException) {
                why = "ended"
            } catch (e: IOException) {
                why = if (running) "connection" else "closed"
            } catch (e: MediaCodec.CodecException) {
                why = "decoder"
            } catch (e: IllegalStateException) {
                why = if (running) "decoder" else "closed"
            }
            if (running) emit(mapOf("event" to "ended", "reason" to why, "frames" to frames))
        }

        private fun take(payload: ByteArray, config: Boolean, key: Boolean, ptsUs: Long) {
            if (config) {
                val units = splitAnnexB(payload)
                val newSps = units.firstOrNull { it.type == NAL_SPS }?.bytes
                val newPps = units.firstOrNull { it.type == NAL_PPS }?.bytes
                // A new SPS that differs is a rotation or a new size: the
                // decoder starts again with it at the key frame that follows.
                if (newSps != null && !newSps.contentEquals(sps)) releaseCodec()
                if (newSps != null) sps = newSps
                if (newPps != null) pps = newPps
                // On a config packet the engine puts the picture size where
                // the PTS would be.
                resize((ptsUs ushr 32).toInt(), (ptsUs and 0xffffffffL).toInt())
                return
            }
            var decoder = codec
            if (decoder != null && surfaceChanged) {
                surfaceChanged = false
                decoder = moveTo(decoder)
            }
            if (decoder == null) {
                if (!key) return
                surfaceChanged = false
                decoder = startCodec() ?: return
            }
            for (attempt in 0 until INPUT_TRIES) {
                val index = decoder.dequeueInputBuffer(INPUT_WAIT_US)
                if (index >= 0) {
                    val buffer = decoder.getInputBuffer(index) ?: return
                    buffer.clear()
                    if (buffer.capacity() < payload.size) {
                        decoder.queueInputBuffer(index, 0, 0, ptsUs, 0)
                        return
                    }
                    buffer.put(payload)
                    decoder.queueInputBuffer(index, 0, payload.size, ptsUs, 0)
                    break
                }
                drain(decoder)
            }
            drain(decoder)
        }

        /** Keeps decoding onto Flutter's new surface, so no key frame is needed. */
        private fun moveTo(decoder: MediaCodec): MediaCodec? {
            val surface = producer.surface
            return try {
                if (surface == null) throw IllegalStateException("no surface")
                decoder.setOutputSurface(surface)
                decoder
            } catch (_: RuntimeException) {
                releaseCodec()
                null
            }
        }

        /** Sizes the texture to the picture, on the main thread, before the key frame is drawn. */
        private fun resize(w: Int, h: Int) {
            if (w !in 1..MAX_SIDE || h !in 1..MAX_SIDE || (w == width && h == height)) return
            width = w
            height = h
            val done = CountDownLatch(1)
            main.post {
                producer.setSize(w, h)
                done.countDown()
            }
            done.await(1, TimeUnit.SECONDS)
            surfaceChanged = true
            emit(mapOf("event" to "size", "width" to w, "height" to h))
        }

        private fun startCodec(): MediaCodec? {
            val s = sps ?: return null
            val p = pps ?: return null
            val surface: Surface = producer.surface ?: return null
            val format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, width, height).apply {
                setByteBuffer("csd-0", java.nio.ByteBuffer.wrap(s))
                setByteBuffer("csd-1", java.nio.ByteBuffer.wrap(p))
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) setInteger(MediaFormat.KEY_LOW_LATENCY, 1)
                setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, MAX_INPUT)
            }
            val created = MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
            try {
                created.configure(format, surface, null, 0)
                created.start()
            } catch (e: RuntimeException) {
                created.release()
                throw e
            }
            codec = created
            return created
        }

        private fun drain(decoder: MediaCodec) {
            while (true) {
                val index = decoder.dequeueOutputBuffer(info, 0)
                when {
                    index >= 0 -> {
                        decoder.releaseOutputBuffer(index, true)
                        frames++
                    }
                    index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {}
                    else -> return
                }
            }
        }

        private fun releaseCodec() {
            val c = codec ?: return
            codec = null
            try {
                c.stop()
            } catch (_: IllegalStateException) {
            }
            c.release()
        }
    }

    private class Nal(val type: Int, val bytes: ByteArray)

    companion object {
        private const val CHANNEL = "omniflow/mirror"
        private const val HEADER = 13
        private const val MAX_PACKET = 16 * 1024 * 1024
        private const val MAX_INPUT = 4 * 1024 * 1024
        private const val MAX_SIDE = 8192
        private const val INPUT_WAIT_US = 20_000L
        private const val INPUT_TRIES = 10
        private const val NAL_SPS = 7
        private const val NAL_PPS = 8
        private val TOKEN = Regex("^[0-9a-f]{64}$")
        private val SOCKET_NAME = Regex("^[0-9a-f]{16}\\.sock$")

        private fun u32(b: ByteArray, at: Int): Int =
            ((b[at].toInt() and 0xff) shl 24) or ((b[at + 1].toInt() and 0xff) shl 16) or
                ((b[at + 2].toInt() and 0xff) shl 8) or (b[at + 3].toInt() and 0xff)

        private fun u64(b: ByteArray, at: Int): Long {
            var v = 0L
            for (i in 0 until 8) v = (v shl 8) or (b[at + i].toLong() and 0xff)
            return v
        }

        /** The NAL units of an Annex B buffer, each with a 4-byte start code. */
        private fun splitAnnexB(data: ByteArray): List<Nal> {
            val starts = mutableListOf<Pair<Int, Int>>()
            var i = 0
            while (i + 2 < data.size) {
                if (data[i].toInt() == 0 && data[i + 1].toInt() == 0 && data[i + 2].toInt() == 1) {
                    val from = if (i > 0 && data[i - 1].toInt() == 0) i - 1 else i
                    starts += from to i + 3
                    i += 3
                } else {
                    i++
                }
            }
            return starts.mapIndexedNotNull { n, (from, body) ->
                val end = if (n + 1 < starts.size) starts[n + 1].first else data.size
                if (body >= end) return@mapIndexedNotNull null
                val unit = byteArrayOf(0, 0, 0, 1) + data.copyOfRange(body, end)
                Nal(data[body].toInt() and 0x1f, unit)
            }
        }
    }
}
