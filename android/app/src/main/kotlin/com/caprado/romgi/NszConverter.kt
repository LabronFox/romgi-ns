package com.caprado.romgi

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/**
 * Turns downloaded .nsz files into plain .nsp on the device.
 *
 * The heavy lifting is done by `libnszdec.so`, a stripped aarch64 build of
 * the Rust `nsz-rs` decompressor (streaming zstd, multi-threaded), shipped
 * in jniLibs and executed from the extracted native library directory.
 * Decompression is keyless: each NCZ carries its own AES-CTR key.
 */
class NszConverter(private val context: Context) :
    MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    @Volatile
    private var sink: EventChannel.EventSink? = null

    @Volatile
    private var process: Process? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isAvailable" -> result.success(binaryOrNull() != null)
            "decompress" -> {
                val input = call.argument<String>("input")
                val output = call.argument<String>("output")
                if (input.isNullOrEmpty() || output.isNullOrEmpty()) {
                    result.error("ARG", "input and output are required", null)
                    return
                }
                executor.execute {
                    try {
                        val map = runDecompress(input, output)
                        mainHandler.post { result.success(map) }
                    } catch (t: Throwable) {
                        mainHandler.post { result.error("NSZ_FAILED", t.message ?: "decompress failed", null) }
                    }
                }
            }
            "cancel" -> {
                process?.destroy()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun binaryOrNull(): File? {
        val file = File(context.applicationInfo.nativeLibraryDir, BINARY_NAME)
        return if (file.isFile && file.canExecute()) file else null
    }

    private fun runDecompress(input: String, output: String): Map<String, Any?> {
        val bin = binaryOrNull()
            ?: throw IllegalStateException("nsz decoder not bundled (expected $BINARY_NAME)")
        if (!File(input).isFile) throw IllegalArgumentException("input not found: $input")
        // Work on a .part file so an interrupted run never leaves a
        // truncated .nsp that looks finished.
        val part = "$output.part"
        File(part).delete()

        val proc = ProcessBuilder(bin.absolutePath, input, part)
            .redirectErrorStream(true)
            .start()
        process = proc

        var doneBytes = -1L
        var failure: String? = null
        proc.inputStream.bufferedReader().useLines { lines ->
            lines.forEach { raw ->
                val line = raw.trim()
                when {
                    line.startsWith("PROGRESS ") -> {
                        line.removePrefix("PROGRESS ").trim().toIntOrNull()?.let { pct ->
                            mainHandler.post { sink?.success(pct) }
                        }
                    }
                    line.startsWith("DONE ") -> {
                        doneBytes = line.removePrefix("DONE ").trim().toLongOrNull() ?: -1L
                    }
                    line.startsWith("ERROR ") -> failure = line.removePrefix("ERROR ").trim()
                    line.startsWith("ERROR") -> failure = line.removePrefix("ERROR").trim()
                }
            }
        }
        val code = proc.waitFor()
        process = null

        if (code != 0 || doneBytes < 0 || failure != null) {
            File(part).delete()
            throw RuntimeException(failure ?: "nszdec exited with code $code")
        }

        val outFile = File(output)
        if (outFile.exists()) outFile.delete()
        val partFile = File(part)
        if (!partFile.renameTo(outFile)) {
            partFile.delete()
            throw RuntimeException("could not move decoded file into place: $output")
        }
        mainHandler.post { sink?.success(100) }
        return mapOf("output" to output, "size" to outFile.length())
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        sink = events
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }

    companion object {
        private const val BINARY_NAME = "libnszdec.so"
    }
}
