package dev.pocketdevdesk.app

import android.content.Context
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
        when (call.method) {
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
                        val text = withTimeout(90_000L) {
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

    private fun nano(): GenerativeModel {
        nanoModel?.let { return it }
        return Generation.getClient().also { nanoModel = it }
    }

    private suspend fun checkNanoStatus(): String {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return "unavailable"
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
            throw IllegalStateException("No local model imported. Import a .litertlm or .task file in Settings > AI.")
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
            ?: throw IllegalStateException("No local model imported. Import one in Settings > AI.")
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
