package dev.pocketdevdesk.app

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.util.UUID
import java.util.concurrent.Executors

/**
 * Text and files shared to the app. Each share is copied into its own folder under
 * `files/shares` and described by a `receipt.json`; Dart reads the receipts and
 * acknowledges (deletes) them. Nothing is ever sent from here.
 */
object IncomingShare {
    const val MAX_FILE = 8L * 1024 * 1024
    const val MAX_FILES = 10
    const val MAX_TOTAL = 25L * 1024 * 1024

    private val ID = Regex("^[0-9a-f-]{36}$")

    /** One thread: copying never runs on the main thread, and shares queue in order. */
    private val worker = Executors.newSingleThreadExecutor()

    fun take(activity: Activity, intent: Intent?, done: () -> Unit) {
        if (intent == null) return
        val action = intent.action
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) return
        // A relaunch from Recents after the process died would deliver the same share again.
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        val text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
        val uris = LinkedHashMap<String, Uri>()
        fun add(uri: Uri?) {
            if (uri != null) uris.putIfAbsent(uri.toString(), uri)
        }
        if (action == Intent.ACTION_SEND) add(stream(intent))
        else streams(intent).forEach { add(it) }
        val clip = intent.clipData
        if (clip != null) for (i in 0 until clip.itemCount) add(clip.getItemAt(i).uri)
        // Taken: a recreated activity must not see this share again.
        intent.action = null
        val context = activity.applicationContext
        worker.execute {
            try {
                copy(context, text, uris.values.toList())
            } finally {
                activity.runOnUiThread(done)
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun stream(intent: Intent): Uri? =
        if (Build.VERSION.SDK_INT >= 33) intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        else intent.getParcelableExtra(Intent.EXTRA_STREAM)

    @Suppress("DEPRECATION")
    private fun streams(intent: Intent): List<Uri> =
        (if (Build.VERSION.SDK_INT >= 33) intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
        else intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)) ?: emptyList()

    private fun copy(context: Context, text: String?, uris: List<Uri>) {
        val id = UUID.randomUUID().toString()
        val dir = File(context.filesDir, "shares/$id").also { it.mkdirs() }
        val items = JSONArray()
        val rejected = JSONArray()
        var total = 0L
        fun reject(name: String, reason: String) {
            rejected.put(JSONObject().put("name", name).put("reason", reason))
        }
        uris.forEachIndexed { index, uri ->
            if (uri.scheme != "content") return@forEachIndexed reject("shared", "Not a shared file")
            val name = displayName(context, uri)
            if (index >= MAX_FILES) return@forEachIndexed reject(name, "More than 10 files")
            // The stored name is the index: shared text never becomes part of a path.
            val file = File(dir, index.toString())
            try {
                val size = stream(context, uri, file, MAX_TOTAL - total)
                when {
                    size > MAX_FILE -> { file.delete(); reject(name, "Over 8 MB") }
                    size < 0 -> { file.delete(); reject(name, "Over 25 MB in all") }
                    else -> {
                        total += size
                        items.put(
                            JSONObject().put("name", name)
                                .put("mime", context.contentResolver.getType(uri) ?: "application/octet-stream")
                                .put("path", file.absolutePath).put("size", size),
                        )
                    }
                }
            } catch (e: SecurityException) {
                file.delete(); reject(name, "Couldn't read it")
            } catch (e: IOException) {
                file.delete(); reject(name, "Couldn't read it")
            }
        }
        if (text.isNullOrEmpty() && items.length() == 0 && rejected.length() == 0) {
            dir.deleteRecursively()
            return
        }
        val receipt = JSONObject().put("id", id).put("text", text ?: JSONObject.NULL)
            .put("items", items).put("rejected", rejected).put("at", System.currentTimeMillis())
        // Atomic: a folder only counts as a receipt once receipt.json exists whole.
        val tmp = File(dir, "receipt.json.tmp")
        tmp.writeText(receipt.toString())
        if (!tmp.renameTo(File(dir, "receipt.json"))) dir.deleteRecursively()
    }

    /**
     * Copies the stream to [file]; returns its size, or -1 when [room] ran out. A file over
     * MAX_FILE stops early and reports a size just past it.
     */
    private fun stream(context: Context, uri: Uri, file: File, room: Long): Long {
        val input = context.contentResolver.openInputStream(uri) ?: throw IOException("no stream")
        var size = 0L
        input.use { src ->
            file.outputStream().use { out ->
                val buf = ByteArray(64 * 1024)
                while (true) {
                    val n = src.read(buf)
                    if (n < 0) break
                    size += n
                    if (size > MAX_FILE) return size
                    if (size > room) return -1
                    out.write(buf, 0, n)
                }
            }
        }
        return size
    }

    private fun displayName(context: Context, uri: Uri): String = try {
        context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) it.getString(0) else null
        }
    } catch (e: Exception) {
        null
    } ?: "shared"

    /** Every finished receipt as a JSON array, oldest first. */
    fun pending(context: Context): String {
        val root = File(context.filesDir, "shares")
        val found = ArrayList<JSONObject>()
        root.listFiles()?.forEach { dir ->
            val receipt = File(dir, "receipt.json")
            if (receipt.isFile) {
                try {
                    found.add(JSONObject(receipt.readText()))
                } catch (e: Exception) {
                    // Unreadable: leave it, it is not a receipt.
                }
            } else if (System.currentTimeMillis() - dir.lastModified() > 60 * 60 * 1000L) {
                // A copy that died with the process.
                dir.deleteRecursively()
            }
        }
        found.sortBy { it.optLong("at") }
        return JSONArray(found).toString()
    }

    fun acknowledge(context: Context, id: String) {
        if (!ID.matches(id)) return
        File(context.filesDir, "shares/$id").deleteRecursively()
    }
}
