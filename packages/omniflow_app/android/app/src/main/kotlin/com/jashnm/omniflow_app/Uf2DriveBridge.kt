package com.jashnm.omniflow_app

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.storage.StorageManager
import android.os.storage.StorageVolume
import android.provider.DocumentsContract
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.util.concurrent.Executors

/**
 * Writes a UF2 to the drive a Raspberry Pi Pico W shows while BOOTSEL is
 * held, plugged in through a USB OTG adapter, on omniflow/uf2_drive:
 * "find" looks for a mounted removable drive named RPI-RP2, "pick" opens
 * the folder picker (ACTION_OPEN_DOCUMENT_TREE) at that drive and says
 * whether the folder picked holds the INFO_UF2.TXT of an RP2040 boot drive,
 * and "write" copies the bytes into it as omniflow.uf2.
 */
class Uf2DriveBridge(private val activity: Activity, messenger: BinaryMessenger) {
    private var waiting: MethodChannel.Result? = null
    private val io = Executors.newSingleThreadExecutor()
    private val mainThread = Handler(Looper.getMainLooper())

    init {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "find" -> result.success(find())
                "pick" -> pick(result)
                "write" -> {
                    val uri = call.argument<String>("uri")
                    val bytes = call.argument<ByteArray>("bytes")
                    if (uri == null || bytes == null) {
                        result.error("invalid", "uri and bytes are needed", null)
                    } else {
                        io.execute {
                            val error = try {
                                write(Uri.parse(uri), bytes)
                                null
                            } catch (e: IOException) {
                                e.message ?: "write failed"
                            } catch (e: SecurityException) {
                                e.message ?: "no access to the drive"
                            } catch (e: IllegalArgumentException) {
                                e.message ?: "not a drive"
                            }
                            mainThread.post {
                                if (error == null) result.success(true)
                                else result.error("write_failed", error, null)
                            }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun removableVolumes(): List<StorageVolume> {
        val storage = activity.getSystemService(StorageManager::class.java) ?: return emptyList()
        return storage.storageVolumes.filter {
            it.isRemovable && it.state == Environment.MEDIA_MOUNTED
        }
    }

    private fun picoVolume(): StorageVolume? = removableVolumes().firstOrNull {
        it.getDescription(activity).contains(DRIVE_NAME, ignoreCase = true)
    }

    private fun find(): Map<String, Any?> = mapOf(
        "found" to (picoVolume() != null),
        "drives" to removableVolumes().size,
    )

    /** A second pick answers the first one as closed. */
    private fun pick(result: MethodChannel.Result) {
        waiting?.success(null)
        waiting = result
        val volume = picoVolume()
        val intent = if (volume != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            volume.createOpenDocumentTreeIntent()
        } else {
            Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
        }
        intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
        try {
            activity.startActivityForResult(intent, PICK_REQUEST)
        } catch (_: ActivityNotFoundException) {
            waiting = null
            result.error("no_picker", "no folder picker", null)
        }
    }

    /** True when [requestCode] was this bridge's pick. */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != PICK_REQUEST) return false
        val result = waiting ?: return true
        waiting = null
        val tree = data?.data
        if (resultCode != Activity.RESULT_OK || tree == null) {
            result.success(null)
            return true
        }
        io.execute {
            val pico = try {
                isPicoDrive(tree)
            } catch (_: RuntimeException) {
                false
            }
            mainThread.post { result.success(mapOf("uri" to tree.toString(), "pico" to pico)) }
        }
        return true
    }

    /** The boot drive of an RP2040 holds INFO_UF2.TXT naming its board id. */
    private fun isPicoDrive(tree: Uri): Boolean {
        val resolver = activity.contentResolver
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(
            tree,
            DocumentsContract.getTreeDocumentId(tree),
        )
        val columns = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
        )
        resolver.query(children, columns, null, null, null)?.use { rows ->
            while (rows.moveToNext()) {
                if (!rows.getString(1).equals(INFO_FILE, ignoreCase = true)) continue
                val info = DocumentsContract.buildDocumentUriUsingTree(tree, rows.getString(0))
                val text = resolver.openInputStream(info)?.use { it.readBytes().toString(Charsets.UTF_8) } ?: return false
                return text.contains(DRIVE_NAME, ignoreCase = true)
            }
        }
        return false
    }

    /**
     * The Pico restarts as soon as it has the last block, so the drive can
     * go away before the stream closes. Once every byte is out, an error
     * from the close is that restart, not a failed write.
     */
    private fun write(tree: Uri, bytes: ByteArray) {
        val resolver = activity.contentResolver
        val parent = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
        val file = DocumentsContract.createDocument(resolver, parent, "application/octet-stream", FILE_NAME)
            ?: throw IOException("could not create $FILE_NAME")
        var written = 0
        try {
            resolver.openOutputStream(file, "w")?.use { out ->
                while (written < bytes.size) {
                    val n = minOf(CHUNK, bytes.size - written)
                    out.write(bytes, written, n)
                    written += n
                }
                out.flush()
            } ?: throw IOException("could not open $FILE_NAME")
        } catch (e: IOException) {
            if (written < bytes.size) throw e
        }
    }

    companion object {
        private const val CHANNEL = "omniflow/uf2_drive"
        private const val PICK_REQUEST = 7201
        private const val DRIVE_NAME = "RPI-RP2"
        private const val INFO_FILE = "INFO_UF2.TXT"
        private const val FILE_NAME = "omniflow.uf2"
        private const val CHUNK = 64 * 1024
    }
}
