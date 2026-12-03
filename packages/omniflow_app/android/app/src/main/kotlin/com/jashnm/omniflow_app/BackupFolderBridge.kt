package com.jashnm.omniflow_app

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import com.pravera.flutter_foreground_task.FlutterForegroundTaskLifecycleListener
import com.pravera.flutter_foreground_task.FlutterForegroundTaskStarter
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileNotFoundException
import java.io.IOException
import java.util.concurrent.Executors

/**
 * The folder on the phone that automatic backups are copied to, on
 * omniflow/backup_folder. The user picks it once in the system folder
 * picker ("pick", on the app's screen only), and OmniFlow keeps the
 * permission to write there across restarts. "copy" writes a backup file
 * into it and deletes the OmniFlow backups past the newest `keep`, "check"
 * says whether OmniFlow can still write there, and "release" gives the
 * permission back when the user picks another place.
 *
 * The service's engine has the same channel, so a backup written with the
 * screen off is copied at once. Only files named like OmniFlow's own
 * backups are ever deleted.
 */
class BackupFolderBridge(context: Context) : FlutterForegroundTaskLifecycleListener {
    private val app = context.applicationContext
    private val io = Executors.newSingleThreadExecutor()
    private val mainThread = Handler(Looper.getMainLooper())
    private var activity: Activity? = null
    private var waiting: MethodChannel.Result? = null

    /** The channel on the app's own engine, where [activity] opens the picker. */
    fun attach(messenger: BinaryMessenger, activity: Activity) {
        this.activity = activity
        listen(messenger)
    }

    override fun onEngineCreate(flutterEngine: FlutterEngine?) {
        val messenger = flutterEngine?.dartExecutor?.binaryMessenger ?: return
        listen(messenger)
    }

    override fun onTaskStart(starter: FlutterForegroundTaskStarter) {}

    override fun onTaskRepeatEvent() {}

    override fun onTaskDestroy() {}

    override fun onEngineWillDestroy() {}

    private fun listen(messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "pick" -> pick(result)
                "copy" -> {
                    val uri = call.argument<String>("uri")
                    val path = call.argument<String>("path")
                    val name = call.argument<String>("name")
                    val keep = call.argument<Int>("keep") ?: DEFAULT_KEEP
                    if (uri == null || path == null || name == null || !BACKUP_NAME.matches(name)) {
                        return@setMethodCallHandler result.error("invalid", "uri, path and a backup name are needed", null)
                    }
                    work(result) { copy(Uri.parse(uri), File(path), name, keep.coerceAtLeast(1)) }
                }
                "check" -> {
                    val uri = call.argument<String>("uri") ?: return@setMethodCallHandler result.success(false)
                    work(result) { canWrite(Uri.parse(uri)) }
                }
                "release" -> {
                    val uri = call.argument<String>("uri")
                    if (uri != null) {
                        try {
                            app.contentResolver.releasePersistableUriPermission(Uri.parse(uri), FLAGS)
                        } catch (_: SecurityException) {
                            // Already gone.
                        }
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    /** Runs [task] off the main thread and answers on it. */
    private fun work(result: MethodChannel.Result, task: () -> Any?) {
        io.execute {
            val answer: Pair<Any?, String?> = try {
                task() to null
            } catch (_: SecurityException) {
                null to "lost"
            } catch (_: FileNotFoundException) {
                null to "lost"
            } catch (_: IllegalArgumentException) {
                null to "lost"
            } catch (e: IOException) {
                null to (e.message ?: "write failed")
            }
            mainThread.post {
                val (value, error) = answer
                when (error) {
                    null -> result.success(value)
                    "lost" -> result.error("lost", "the folder permission is gone", null)
                    else -> result.error("failed", error, null)
                }
            }
        }
    }

    /** A second pick answers the first one as closed. */
    private fun pick(result: MethodChannel.Result) {
        val activity = activity ?: return result.error("no_screen", "the picker needs the app on screen", null)
        waiting?.success(null)
        waiting = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addFlags(
            FLAGS or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION,
        )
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
        try {
            app.contentResolver.takePersistableUriPermission(tree, FLAGS)
        } catch (_: SecurityException) {
            result.error("lost", "the folder cannot be kept", null)
            return true
        }
        result.success(mapOf("uri" to tree.toString(), "label" to labelOf(tree)))
        return true
    }

    /** "Download/OmniFlow" for the tree primary:Download/OmniFlow. */
    private fun labelOf(tree: Uri): String {
        val id = DocumentsContract.getTreeDocumentId(tree)
        val path = id.substringAfter(':', id)
        return path.ifEmpty { "the phone's storage" }
    }

    private fun held(tree: Uri): Boolean = app.contentResolver.persistedUriPermissions.any {
        it.uri == tree && it.isWritePermission
    }

    private fun canWrite(tree: Uri): Boolean {
        if (!held(tree)) return false
        val root = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
        app.contentResolver.query(root, arrayOf(DocumentsContract.Document.COLUMN_FLAGS), null, null, null)?.use {
            if (!it.moveToFirst()) return false
            return it.getInt(0) and DocumentsContract.Document.FLAG_DIR_SUPPORTS_CREATE != 0
        }
        return false
    }

    /** The backups already in the folder, by name, with their document. */
    private fun backups(tree: Uri): Map<String, Uri> {
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
        val columns = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
        )
        val found = mutableMapOf<String, Uri>()
        app.contentResolver.query(children, columns, null, null, null)?.use { rows ->
            while (rows.moveToNext()) {
                val name = rows.getString(1) ?: continue
                if (BACKUP_NAME.matches(name)) {
                    found[name] = DocumentsContract.buildDocumentUriUsingTree(tree, rows.getString(0))
                }
            }
        } ?: throw FileNotFoundException("the folder is gone")
        return found
    }

    /**
     * Writes [source] as [name] (over the file of the same day, when there
     * is one) and deletes the oldest backups past [keep]. Says how many
     * went.
     */
    private fun copy(tree: Uri, source: File, name: String, keep: Int): Map<String, Any?> {
        if (!held(tree)) throw SecurityException("no permission")
        val resolver = app.contentResolver
        val existing = backups(tree)
        val target = existing[name] ?: DocumentsContract.createDocument(
            resolver,
            DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree)),
            "application/json",
            name,
        ) ?: throw IOException("could not create $name")
        resolver.openOutputStream(target, "wt")?.use { out ->
            source.inputStream().use { it.copyTo(out) }
        } ?: throw IOException("could not open $name")
        var removed = 0
        val names = (existing.keys + name).sortedDescending()
        for (old in names.drop(keep)) {
            val doc = existing[old] ?: continue
            if (DocumentsContract.deleteDocument(resolver, doc)) removed++
        }
        return mapOf("removed" to removed)
    }

    companion object {
        private const val CHANNEL = "omniflow/backup_folder"
        private const val PICK_REQUEST = 7202
        private const val DEFAULT_KEEP = 14
        private const val FLAGS = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
        private val BACKUP_NAME = Regex("""omniflow-\d{4}-\d{2}-\d{2}\.json""")
    }
}
