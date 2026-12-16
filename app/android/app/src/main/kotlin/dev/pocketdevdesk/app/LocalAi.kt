package dev.pocketdevdesk.app

import android.app.DownloadManager
import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.google.ai.edge.litertlm.Backend
import com.google.ai.edge.litertlm.ConversationConfig
import com.google.ai.edge.litertlm.Engine
import com.google.ai.edge.litertlm.EngineConfig
import com.google.ai.edge.litertlm.ExperimentalApi
import com.google.ai.edge.litertlm.ThinkingConfig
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
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeout
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.zip.ZipFile

/** One native library of the model engine, inside a package on Google's Maven. */
private class EnginePart(path: String, val sha256: String, val lib: String) {
    val url = "https://dl.google.com/android/maven2/$path"
    val entry = "jni/arm64-v8a/$lib"
}

// The engine's native code is downloaded when the person first wants an open model, so the
// app stays small. These must be the versions build.gradle.kts compiles against: bump both.
private const val ENGINE_DIR = "litert-engine-0.20.1"
private val ENGINE = listOf(
    EnginePart(
        "com/google/ai/edge/litert/litert/2.4.1/litert-2.4.1.aar",
        "0d49ab9546289cba4fd3124fcb4fdec000b782735e666bed4941968e26e73373",
        "libLiteRt.so",
    ),
    EnginePart(
        "com/google/ai/edge/litert/litert-gpu/2.4.1/litert-gpu-2.4.1.aar",
        "6364a5376c5e5634730dd3b937fc15826e3942ef5ceb7587be2a8b4b06fe6481",
        "libLiteRtClGlAccelerator.so",
    ),
    EnginePart(
        "com/google/ai/edge/litertlm/litertlm-android/0.20.1/litertlm-android-0.20.1.aar",
        "39aadcadd85b1e3b21059b283b91f27bd61e0c27554ef224f97378523f927c6d",
        "liblitertlm_jni.so",
    ),
)

/**
 * On-phone LLM bridge for Flutter (`dev.pocketdevdesk/local_ai`).
 *
 * Supports Gemini Nano via Android ML Kit GenAI (AICore) and a user-imported LiteRT-LM
 * model (`.litertlm` / `.task`) on `arm64-v8a`. All inference runs on [Dispatchers.IO]
 * and the LiteRT engine unloads automatically after idle to respect phone RAM/battery.
 */
private const val TAG = "LocalAi"
private const val TOO_LONG = "The model took too long to answer. Try a smaller model or a shorter question."

class LocalAiBridge private constructor(private val context: Context) {
    companion object {
        @Volatile
        private var instance: LocalAiBridge? = null

        /** One bridge, so one LiteRT engine, for the whole process: activities come and go. */
        fun get(context: Context): LocalAiBridge =
            instance ?: synchronized(this) {
                instance ?: LocalAiBridge(context.applicationContext).also { instance = it }
            }
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val main = Handler(Looper.getMainLooper())

    private var nanoModel: GenerativeModel? = null
    private val liteRtMutex = Mutex()
    private var liteRtEngine: Engine? = null
    private var liteRtLoadedPath: String? = null
    private var idleUnloadJob: Job? = null
    private var engineLoaded = false
    private val engineMutex = Mutex()

    /** Model paths that run on the CPU: untested on the GPU, or their GPU start failed. */
    private val gpuFailed = mutableSetOf<String>()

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
            "installEngine" -> scope.launch {
                try {
                    engineMutex.withLock { installEngine() }
                    replyOk(result, true)
                } catch (e: Throwable) {
                    replyErr(result, "engine_failed", e.message ?: "Could not get the model engine")
                }
            }
            "removeEngine" -> scope.launch {
                engineMutex.withLock { File(context.filesDir, ENGINE_DIR).deleteRecursively() }
                replyOk(result, null)
            }
            "warm" -> {
                // Load the model while the machine gathers the prompt: the two overlap.
                val path = call.argument<String>("modelPath")
                val gpu = call.argument<Boolean>("gpu") == true
                if (path != null && isArm64() && engineReady()) {
                    scope.launch {
                        runCatching {
                            liteRtMutex.withLock {
                                idleUnloadJob?.cancel()
                                ensureLiteRtLocked(path, gpu)
                                scheduleIdleUnload()
                            }
                        }
                    }
                }
                result.success(null)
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
                        "engineReady" to engineReady(),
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
                val gpu = call.argument<Boolean>("gpu") == true
                scope.launch {
                    try {
                        // An open model on the CPU loads and reads a long prompt slower than Nano.
                        // LiteRT blocks in native code, which a timeout cannot interrupt: it has
                        // its own watchdog that cancels the generation.
                        val text = when (backend) {
                            "nano" -> withTimeout(90_000L) { runNano(system, user) }
                            "litert" -> runLiteRt(modelPath, gpu, system, user)
                            else -> throw IllegalArgumentException("Unknown backend: $backend")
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

    private fun ensureLiteRtLocked(path: String, gpu: Boolean): Engine {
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
        loadEngineLibraries()
        val started = System.currentTimeMillis()
        fun start(backend: Backend) = Engine(
            EngineConfig(modelPath = file.absolutePath, backend = backend, cacheDir = context.cacheDir.absolutePath),
        ).also { it.initialize() }
        // The GPU reads a long prompt several times faster; not every model or phone has it.
        if (!gpu) gpuFailed += path
        val engine = if (path in gpuFailed) {
            start(Backend.CPU())
        } else {
            try {
                start(Backend.GPU())
            } catch (e: Throwable) {
                Log.i(TAG, "GPU unavailable for ${file.name}, using the CPU: ${e.message}")
                gpuFailed += path
                start(Backend.CPU())
            }
        }
        Log.i(TAG, "loaded ${file.name} on ${if (path in gpuFailed) "CPU" else "GPU"} in ${System.currentTimeMillis() - started} ms")
        liteRtEngine = engine
        liteRtLoadedPath = path
        return engine
    }

    private fun engineReady(): Boolean = ENGINE.all { File(File(context.filesDir, ENGINE_DIR), it.lib).isFile }

    /** Downloads each package, checks its pinned hash, and keeps only the arm64 library. */
    private fun installEngine() {
        if (!isArm64()) throw IllegalStateException("Open models need a 64-bit phone.")
        val dir = File(context.filesDir, ENGINE_DIR).apply { mkdirs() }
        // Engines of other versions are dead weight once this one is in.
        context.filesDir.listFiles { f -> f.name.startsWith("litert-engine-") && f.name != ENGINE_DIR }
            ?.forEach { it.deleteRecursively() }
        for (part in ENGINE) {
            val lib = File(dir, part.lib)
            if (lib.isFile) continue
            val aar = File(context.cacheDir, "${part.lib}.aar")
            try {
                val conn = URL(part.url).openConnection() as HttpURLConnection
                conn.connectTimeout = 15_000
                conn.readTimeout = 30_000
                if (conn.responseCode != 200) throw IllegalStateException("The engine download failed (HTTP ${conn.responseCode}).")
                val digest = MessageDigest.getInstance("SHA-256")
                conn.inputStream.use { input ->
                    aar.outputStream().use { out ->
                        val buf = ByteArray(64 * 1024)
                        while (true) {
                            val n = input.read(buf)
                            if (n < 0) break
                            digest.update(buf, 0, n)
                            out.write(buf, 0, n)
                        }
                    }
                }
                val sha = digest.digest().joinToString("") { "%02x".format(it) }
                if (sha != part.sha256) throw IllegalStateException("The engine download did not match its checksum.")
                val tmp = File(dir, "${part.lib}.part")
                ZipFile(aar).use { zip ->
                    val entry = zip.getEntry(part.entry) ?: throw IllegalStateException("The engine package has no ${part.lib}.")
                    zip.getInputStream(entry).use { input -> tmp.outputStream().use { input.copyTo(it) } }
                }
                if (!tmp.renameTo(lib)) throw IllegalStateException("Could not save the engine.")
            } finally {
                aar.delete()
            }
        }
    }

    /** Loads the downloaded libraries in dependency order; the engine then finds them loaded. */
    private fun loadEngineLibraries() {
        if (engineLoaded) return
        if (!engineReady()) throw IllegalStateException("Get the model engine first, in Settings > AI > Model on this phone.")
        val dir = File(context.filesDir, ENGINE_DIR)
        for (part in ENGINE) System.load(File(dir, part.lib).absolutePath)
        engineLoaded = true
    }

    @OptIn(ExperimentalApi::class) // only for the timing log line
    private suspend fun runLiteRt(modelPath: String?, gpu: Boolean, system: String, user: String): String {
        val path = modelPath?.takeIf { it.isNotBlank() }
            ?: throw IllegalStateException("No model on this phone yet. Download or import one in Settings > AI.")
        // Prompt and answer must fit the model's window (4096 tokens for the listed models),
        // with room to spare: past it, they answer garbage.
        val combined = buildPrompt(system, user, maxChars = 8_000)
        return liteRtMutex.withLock {
            idleUnloadJob?.cancel()
            val engine = ensureLiteRtLocked(path, gpu)
            // No hidden reasoning before the answer (Qwen3 thinks by default), and a bounded answer.
            val conversation = engine.createConversation(
                ConversationConfig(thinkingConfig = ThinkingConfig(false), maxOutputToken = 512),
            )
            // Only the generation counts, not the wait for the engine above.
            var tookTooLong = false
            val watchdog = scope.launch {
                delay(180_000L)
                tookTooLong = true
                runCatching { conversation.cancelProcess() }
            }
            try {
                val started = System.currentTimeMillis()
                val text = try {
                    conversation.sendMessage(combined).toString().trim()
                } catch (e: Throwable) {
                    if (tookTooLong) throw IllegalStateException(TOO_LONG, e)
                    throw e
                }
                if (tookTooLong) throw IllegalStateException(TOO_LONG)
                val b = runCatching { conversation.getBenchmarkInfo() }.getOrNull()
                Log.i(
                    TAG,
                    "answered in ${System.currentTimeMillis() - started} ms: ${combined.length} chars in" +
                        (b?.let { ", prefill ${it.lastPrefillTokenCount} tok at ${it.lastPrefillTokensPerSecond.toInt()}/s, " +
                            "decode ${it.lastDecodeTokenCount} tok at ${it.lastDecodeTokensPerSecond.toInt()}/s" } ?: ""),
                )
                text
            } finally {
                watchdog.cancel()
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

    private fun replyOk(result: MethodChannel.Result, value: Any?) {
        main.post { result.success(value) }
    }

    private fun replyErr(result: MethodChannel.Result, code: String, message: String) {
        main.post { result.error(code, message, null) }
    }
}
