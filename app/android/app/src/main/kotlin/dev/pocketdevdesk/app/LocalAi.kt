package dev.pocketdevdesk.app

import android.app.DownloadManager
import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import com.google.ai.edge.litertlm.Backend
import com.google.ai.edge.litertlm.Engine
import com.google.ai.edge.litertlm.EngineConfig
import com.google.mlkit.genai.common.DownloadStatus
import com.google.mlkit.genai.common.FeatureStatus
import com.google.mlkit.genai.prompt.Generation
import com.google.mlkit.genai.prompt.GenerativeModel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeout
import java.io.File

/**
 * On-phone LLM bridge for Flutter (`dev.pocketdevdesk/local_ai`).
 *
 * Supports Gemini Nano via Android ML Kit GenAI (AICore) and a user-imported LiteRT-LM
 * model (`.litertlm` / `.task`) on `arm64-v8a`. All inference runs on [Dispatchers.IO]
 * and the LiteRT engine unloads automatically after idle to respect phone RAM/battery.
 */
class LocalAiBridge(private val context: Context) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val main = Handler(Looper.getMainLooper())

    private var nanoModel: GenerativeModel? = null
    private val liteRtMutex = Mutex()
    private var liteRtEngine: Engine? = null
    private var liteRtLoadedPath: String? = null
    private var idleUnloadJob: Job? = null

    private fun isArm64(): Boolean = Build.SUPPORTED_ABIS.contains("arm64-v8a")

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        // Gemini Nano and LiteRT-LM need Android 8: below it neither is touched.
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            when (call.method) {
                "status" -> result.success(mapOf("nano" to "unavailable", "litertSupported" to false))
                "modelsDir" -> result.success(null)
                else -> result.error("unavailable", "On-phone models need Android 8 or newer.", null)
            }
            return
        }
        when (call.method) {
            "modelsDir" -> result.success(modelsDir()?.absolutePath)
            "download" -> {
                val url = call.argument<String>("url") ?: ""
                val name = call.argument<String>("name") ?: ""
                // Only the model files the app lists, under a plain file name.
                if (!url.startsWith("https://huggingface.co/") || !Regex("[A-Za-z0-9._-]+").matches(name)) {
                    result.error("bad_request", "Not a model the app offers.", null)
                    return
                }
                val request = DownloadManager.Request(Uri.parse(url))
                    .setTitle(name)
                    .setDescription("On-phone model for PocketDevDesk")
                    .setDestinationInExternalFilesDir(context, "models", name)
                    .setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE_NOTIFY_COMPLETED)
                    // Gigabytes: Wi-Fi only, and the system resumes it when the network returns.
                    .setAllowedOverMetered(false)
                result.success(downloads().enqueue(request))
            }
            "downloadStatus" -> {
                val id = call.argument<Number>("id")?.toLong() ?: -1L
                downloads().query(DownloadManager.Query().setFilterById(id)).use { c ->
                    if (!c.moveToFirst()) {
                        result.success(null)
                        return
                    }
                    fun long(col: String) = c.getLong(c.getColumnIndexOrThrow(col))
                    result.success(
                        mapOf(
                            "status" to when (c.getInt(c.getColumnIndexOrThrow(DownloadManager.COLUMN_STATUS))) {
                                DownloadManager.STATUS_SUCCESSFUL -> "done"
                                DownloadManager.STATUS_FAILED -> "failed"
                                DownloadManager.STATUS_PAUSED -> "paused"
                                else -> "running"
                            },
                            "reason" to long(DownloadManager.COLUMN_REASON),
                            "bytes" to long(DownloadManager.COLUMN_BYTES_DOWNLOADED_SO_FAR),
                            "total" to long(DownloadManager.COLUMN_TOTAL_SIZE_BYTES),
                        ),
                    )
                }
            }
            "cancelDownload" -> {
                val id = call.argument<Number>("id")?.toLong() ?: -1L
                downloads().remove(id)
                result.success(null)
            }
            "status" -> scope.launch {
                val nano = checkNanoStatus()
                replyOk(
                    result,
                    mapOf(
                        "nano" to nano,
                        "litertSupported" to isArm64(),
                    ),
                )
            }
            "downloadNano" -> scope.launch {
                try {
                    val model = nano()
                    var failed: String? = null
                    model.download().collect { status ->
                        if (status is DownloadStatus.DownloadFailed) {
                            failed = status.e.message ?: "Download failed"
                        }
                    }
                    if (failed != null) {
                        replyErr(result, "download_failed", failed!!)
                    } else {
                        replyOk(result, true)
                    }
                } catch (e: Throwable) {
                    replyErr(result, "download_failed", e.message ?: "Gemini Nano download failed")
                }
            }
            "prompt" -> {
                val backend = call.argument<String>("backend") ?: "nano"
                val system = call.argument<String>("system") ?: ""
                val user = call.argument<String>("user") ?: ""
                val modelPath = call.argument<String>("modelPath")
                scope.launch {
                    try {
                        // An open model on the CPU loads and reads a long prompt slower than Nano.
                        val text = withTimeout(if (backend == "litert") 180_000L else 90_000L) {
                            when (backend) {
                                "nano" -> runNano(system, user)
                                "litert" -> runLiteRt(modelPath, system, user)
                                else -> throw IllegalArgumentException("Unknown backend: $backend")
                            }
                        }
                        replyOk(result, text)
                    } catch (e: Throwable) {
                        replyErr(result, "inference_failed", e.message ?: "On-phone model failed")
                    }
                }
            }
            "unload" -> {
                unloadLiteRt()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun downloads() = context.getSystemService(Context.DOWNLOAD_SERVICE) as DownloadManager

    /** Downloaded and imported models: app-only storage, removed with the app. */
    private fun modelsDir(): File? = context.getExternalFilesDir("models")?.also { it.mkdirs() }

    private fun nano(): GenerativeModel {
        nanoModel?.let { return it }
        return Generation.getClient().also { nanoModel = it }
    }

    private suspend fun checkNanoStatus(): String {
        return try {
            when (nano().checkStatus()) {
                FeatureStatus.AVAILABLE -> "available"
                FeatureStatus.DOWNLOADABLE, FeatureStatus.DOWNLOADING -> "downloadable"
                else -> "unavailable"
            }
        } catch (_: Throwable) {
            "unavailable"
        }
    }

    private suspend fun runNano(system: String, user: String): String {
        val status = checkNanoStatus()
        if (status != "available") {
            throw IllegalStateException(
                if (status == "downloadable") {
                    "Gemini Nano needs to be downloaded in Settings > AI first."
                } else {
                    "Gemini Nano is not supported on this phone."
                },
            )
        }
        val combined = buildPrompt(system, user, maxChars = 10_000)
        val response = nano().generateContent(combined)
        return response.candidates.firstOrNull()?.text?.trim().orEmpty()
    }

    private fun ensureLiteRtLocked(path: String): Engine {
        if (!isArm64()) {
            throw IllegalStateException("Local LiteRT models require a 64-bit (arm64) phone.")
        }
        val file = File(path)
        if (!file.isFile) {
            throw IllegalStateException("The model file is gone. Download or import one in Settings > AI.")
        }
        if (liteRtEngine != null && liteRtLoadedPath == path) {
            return liteRtEngine!!
        }
        closeLiteRtLocked()
        val config = EngineConfig(
            modelPath = file.absolutePath,
            backend = Backend.CPU(),
            cacheDir = context.cacheDir.absolutePath,
        )
        val engine = Engine(config)
        engine.initialize()
        liteRtEngine = engine
        liteRtLoadedPath = path
        return engine
    }

    private suspend fun runLiteRt(modelPath: String?, system: String, user: String): String {
        val path = modelPath?.takeIf { it.isNotBlank() }
            ?: throw IllegalStateException("No model on this phone yet. Download or import one in Settings > AI.")
        val combined = buildPrompt(system, user, maxChars = 12_000)
        return liteRtMutex.withLock {
            idleUnloadJob?.cancel()
            val engine = ensureLiteRtLocked(path)
            val conversation = engine.createConversation()
            try {
                conversation.sendMessage(combined).toString().trim()
            } finally {
                runCatching { conversation.close() }
                scheduleIdleUnload()
            }
        }
    }

    private fun buildPrompt(system: String, user: String, maxChars: Int): String {
        val clippedUser = if (user.length > maxChars) user.takeLast(maxChars) else user
        return if (system.isBlank()) clippedUser else "$system\n\n$clippedUser"
    }

    private fun scheduleIdleUnload() {
        idleUnloadJob?.cancel()
        idleUnloadJob = scope.launch {
            delay(120_000L)
            liteRtMutex.withLock { closeLiteRtLocked() }
        }
    }

    private fun closeLiteRtLocked() {
        idleUnloadJob?.cancel()
        idleUnloadJob = null
        runCatching { liteRtEngine?.close() }
        liteRtEngine = null
        liteRtLoadedPath = null
    }

    fun unloadLiteRt() {
        scope.launch { liteRtMutex.withLock { closeLiteRtLocked() } }
    }

    fun close() {
        closeLiteRtLocked()
        runCatching { nanoModel?.close() }
        nanoModel = null
        scope.cancel()
    }

    private fun replyOk(result: MethodChannel.Result, value: Any?) {
        main.post { result.success(value) }
    }

    private fun replyErr(result: MethodChannel.Result, code: String, message: String) {
        main.post { result.error(code, message, null) }
    }
}
