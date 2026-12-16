package dev.pocketdevdesk.app

import android.os.Build
import android.os.Handler
import android.os.Looper
import com.google.mlkit.genai.common.DownloadStatus
import com.google.mlkit.genai.common.FeatureStatus
import com.google.mlkit.genai.prompt.Generation
import com.google.mlkit.genai.prompt.GenerativeModel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeout

/**
 * On-phone LLM bridge for Flutter (`dev.pocketdevdesk/local_ai`).
 *
 * Gemini Nano via Android ML Kit GenAI (AICore): nothing is bundled; AICore downloads
 * the model only when the person asks for it. Inference runs on [Dispatchers.IO].
 */
class LocalAiBridge {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val main = Handler(Looper.getMainLooper())

    private var nanoModel: GenerativeModel? = null

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        // Gemini Nano's library needs Android 8: below it nothing of it is touched.
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            if (call.method == "status") {
                result.success(mapOf("nano" to "unavailable"))
            } else {
                result.error("unavailable", "Gemini Nano is not supported on this phone.", null)
            }
            return
        }
        when (call.method) {
            "status" -> scope.launch {
                val nano = checkNanoStatus()
                replyOk(result, mapOf("nano" to nano))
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
                scope.launch {
                    try {
                        val text = withTimeout(90_000L) {
                            when (backend) {
                                "nano" -> runNano(system, user)
                                                else -> throw IllegalArgumentException("Unknown backend: $backend")
                            }
                        }
                        replyOk(result, text)
                    } catch (e: Throwable) {
                        replyErr(result, "inference_failed", e.message ?: "On-phone model failed")
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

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

    private fun buildPrompt(system: String, user: String, maxChars: Int): String {
        val clippedUser = if (user.length > maxChars) user.takeLast(maxChars) else user
        return if (system.isBlank()) clippedUser else "$system\n\n$clippedUser"
    }

    fun close() {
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
