package com.caprado.romgi.seven_zip

import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import org.apache.commons.compress.archivers.sevenz.SevenZArchiveEntry
import org.apache.commons.compress.archivers.sevenz.SevenZFile
import org.apache.commons.compress.archivers.zip.ZipArchiveInputStream
import java.io.BufferedInputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors

private const val TAG = "SevenZipService"

class SevenZipServiceImpl(
    binaryMessenger: BinaryMessenger,
    private val nativeLibDir: String? = null,
) : SevenZipHostApi {

    private val events = SevenZipEvents(binaryMessenger)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val executor = Executors.newSingleThreadExecutor { r ->
        Thread(r, "7z-extract").apply { isDaemon = true }
    }
    private val canceledPaths: MutableSet<String> = ConcurrentHashMap.newKeySet()

    override fun extract(
        archivePath: String,
        outputDir: String,
        callback: (Result<String>) -> Unit,
    ) {
        val archiveFile = File(archivePath)
        if (!archiveFile.exists()) {
            callback(Result.failure(Exception("Archive not found: $archivePath")))
            return
        }

        canceledPaths.remove(archivePath)

        executor.execute {
            try {
                val result = doExtract(archiveFile, File(outputDir))
                mainHandler.post { callback(Result.success(result)) }
            } catch (e: Exception) {
                Log.e(TAG, "extraction failed: $archivePath", e)
                mainHandler.post { callback(Result.failure(e)) }
            }
        }
    }

    override fun cancel(archivePath: String) {
        canceledPaths.add(archivePath)
    }

    private fun doExtract(archiveFile: File, outputDir: File): String {
        // Fast path: the bundled 7-Zip console (lib7zz.so). Apache Commons
        // Compress stays as the fallback for anything it can't handle.
        try {
            val native = doExtractNative(archiveFile, outputDir)
            if (native != null) {
                canceledPaths.remove(archiveFile.absolutePath)
                return native
            }
            Log.i(TAG, "lib7zz.so unavailable — using Commons Compress")
        } catch (e: Exception) {
            if (canceledPaths.contains(archiveFile.absolutePath)) throw e
            Log.w(TAG, "lib7zz.so failed for ${archiveFile.name}; falling back to Commons Compress", e)
            outputDir.listFiles()?.forEach { it.deleteRecursively() }
            outputDir.mkdirs()
        }
        val name = archiveFile.name.lowercase()
        return when {
            name.endsWith(".zip") -> doExtractZip(archiveFile, outputDir)
            else -> doExtract7z(archiveFile, outputDir)
        }
    }

    /**
     * Extracts with `lib7zz.so` — the official 7-Zip 26.00 console built from
     * source for aarch64-linux-android. Returns the main extracted path, or
     * null when the binary is not bundled/executable (fallback signal).
     */
    private fun doExtractNative(archiveFile: File, outputDir: File): String? {
        val libDir = nativeLibDir ?: return null
        val bin = File(libDir, "lib7zz.so")
        if (!bin.isFile || !bin.canExecute()) return null

        outputDir.mkdirs()
        val archivePath = archiveFile.absolutePath

        // Uncompressed total straight from the archive header (no payload read).
        val totalBytes = try {
            val listing = runTool(bin, libDir, listOf("l", "-slt", archivePath))
            var sum = 0L
            for (line in listing.lines()) {
                val t = line.trim()
                if (t.startsWith("Size = ")) {
                    sum += t.removePrefix("Size = ").trim().toLongOrNull() ?: 0L
                }
            }
            sum
        } catch (_: Exception) {
            0L
        }

        val proc = ProcessBuilder(
            bin.absolutePath, "x", "-y", "-p-", "-bsp1", "-bse1", "-bb0",
            "-o${outputDir.absolutePath}", archivePath,
        )
            .directory(outputDir)
            .redirectErrorStream(true)
            .apply { environment()["LD_LIBRARY_PATH"] = libDir }
            .start()

        var lastEmit = 0L
        val pctRe = Regex("(\\d{1,3})%")
        proc.inputStream.bufferedReader().useLines { lines ->
            for (raw in lines) {
                if (canceledPaths.contains(archivePath)) {
                    proc.destroy()
                    throw Exception("Extraction canceled")
                }
                for (m in pctRe.findAll(raw)) {
                    val pct = m.groupValues[1].toIntOrNull() ?: continue
                    if (pct !in 0..100) continue
                    val now = System.currentTimeMillis()
                    if (now - lastEmit < 200 && pct < 100) continue
                    lastEmit = now
                    val done = if (totalBytes > 0) totalBytes * pct / 100 else 0L
                    mainHandler.post {
                        events.onProgress(
                            ExtractionProgress(
                                archivePath = archivePath,
                                bytesExtracted = done,
                                totalBytes = if (totalBytes > 0) totalBytes else -1L,
                            )
                        ) { }
                    }
                }
            }
        }
        val code = proc.waitFor()
        if (code != 0) throw Exception("7zz exited with $code")

        val extracted = outputDir.walkTopDown().filter { it.isFile }.toList()
        if (extracted.isEmpty()) throw Exception("7zz extracted nothing")
        val result = if (extracted.size == 1) {
            extracted.first().absolutePath
        } else {
            extracted.maxByOrNull { it.length() }?.absolutePath ?: outputDir.absolutePath
        }
        Log.i(TAG, "7zz extracted ${extracted.size} file(s) -> $result")
        return result
    }

    private fun runTool(bin: File, libDir: String, args: List<String>): String {
        val p = ProcessBuilder(listOf(bin.absolutePath) + args)
            .redirectErrorStream(true)
            .apply { environment()["LD_LIBRARY_PATH"] = libDir }
            .start()
        val text = p.inputStream.bufferedReader().readText()
        p.waitFor()
        return text
    }

    private fun doExtractZip(archiveFile: File, outputDir: File): String {
        outputDir.mkdirs()
        val archivePath = archiveFile.absolutePath

        // First pass: compute total uncompressed size for progress.
        var totalBytes: Long = 0
        ZipArchiveInputStream(BufferedInputStream(FileInputStream(archiveFile))).use { zis ->
            var entry = zis.nextEntry
            while (entry != null) {
                if (!entry.isDirectory && entry.size > 0) {
                    totalBytes += entry.size
                }
                entry = zis.nextEntry
            }
        }

        Log.i(TAG, "extracting zip $archivePath totalBytes=$totalBytes")

        // Second pass: extract.
        var bytesExtracted: Long = 0
        var lastProgressTime = 0L
        val extractedFiles = mutableListOf<String>()

        ZipArchiveInputStream(BufferedInputStream(FileInputStream(archiveFile))).use { zis ->
            val buffer = ByteArray(64 * 1024)
            var entry = zis.nextEntry

            while (entry != null) {
                if (canceledPaths.contains(archivePath)) {
                    throw Exception("Extraction canceled")
                }

                val outFile = File(outputDir, entry.name)

                // Guard against zip-slip.
                if (!outFile.canonicalPath.startsWith(outputDir.canonicalPath + File.separator)) {
                    entry = zis.nextEntry
                    continue
                }

                if (entry.isDirectory) {
                    outFile.mkdirs()
                } else {
                    outFile.parentFile?.mkdirs()
                    FileOutputStream(outFile).use { fos ->
                        var len: Int
                        while (zis.read(buffer).also { len = it } > 0) {
                            if (canceledPaths.contains(archivePath)) {
                                throw Exception("Extraction canceled")
                            }
                            fos.write(buffer, 0, len)
                            bytesExtracted += len

                            val now = System.currentTimeMillis()
                            if (now - lastProgressTime >= 200) {
                                lastProgressTime = now
                                val progress = ExtractionProgress(
                                    archivePath = archivePath,
                                    bytesExtracted = bytesExtracted,
                                    totalBytes = totalBytes,
                                )
                                mainHandler.post {
                                    events.onProgress(progress) { }
                                }
                            }
                        }
                    }
                    extractedFiles.add(outFile.absolutePath)
                }
                entry = zis.nextEntry
            }
        }

        mainHandler.post {
            events.onProgress(
                ExtractionProgress(
                    archivePath = archivePath,
                    bytesExtracted = totalBytes,
                    totalBytes = totalBytes,
                )
            ) { }
        }

        canceledPaths.remove(archivePath)

        // Prefer the files we just wrote (handles re-extraction where
        // files already existed before extraction started).
        val result = when {
            extractedFiles.size == 1 -> extractedFiles.first()
            extractedFiles.isNotEmpty() -> {
                extractedFiles.maxByOrNull { File(it).length() } ?: outputDir.absolutePath
            }
            else -> outputDir.absolutePath
        }

        Log.i(TAG, "zip extraction complete: $result (${extractedFiles.size} files)")
        return result
    }

    private fun doExtract7z(archiveFile: File, outputDir: File): String {
        outputDir.mkdirs()
        val archivePath = archiveFile.absolutePath

        // First pass: compute total uncompressed size for progress.
        var totalBytes: Long = 0
        SevenZFile.builder().setFile(archiveFile).get().use { szf ->
            var entry: SevenZArchiveEntry? = szf.nextEntry
            while (entry != null) {
                if (!entry.isDirectory) {
                    totalBytes += entry.size
                }
                entry = szf.nextEntry
            }
        }

        Log.i(TAG, "extracting $archivePath totalBytes=$totalBytes")

        // Second pass: extract.
        var bytesExtracted: Long = 0
        var lastProgressTime = 0L
        val extractedFiles = mutableListOf<String>()

        SevenZFile.builder().setFile(archiveFile).get().use { szf ->
            val buffer = ByteArray(64 * 1024)
            var entry: SevenZArchiveEntry? = szf.nextEntry

            while (entry != null) {
                if (canceledPaths.contains(archivePath)) {
                    throw Exception("Extraction canceled")
                }

                val outFile = File(outputDir, entry.name)

                // Guard against zip-slip.
                if (!outFile.canonicalPath.startsWith(outputDir.canonicalPath + File.separator)) {
                    entry = szf.nextEntry
                    continue
                }

                if (entry.isDirectory) {
                    outFile.mkdirs()
                } else {
                    outFile.parentFile?.mkdirs()
                    FileOutputStream(outFile).use { fos ->
                        var len: Int
                        while (szf.read(buffer).also { len = it } > 0) {
                            if (canceledPaths.contains(archivePath)) {
                                throw Exception("Extraction canceled")
                            }
                            fos.write(buffer, 0, len)
                            bytesExtracted += len

                            // Throttle progress updates to every 200ms.
                            val now = System.currentTimeMillis()
                            if (now - lastProgressTime >= 200) {
                                lastProgressTime = now
                                val progress = ExtractionProgress(
                                    archivePath = archivePath,
                                    bytesExtracted = bytesExtracted,
                                    totalBytes = totalBytes,
                                )
                                mainHandler.post {
                                    events.onProgress(progress) { }
                                }
                            }
                        }
                    }
                    extractedFiles.add(outFile.absolutePath)
                }
                entry = szf.nextEntry
            }
        }

        // Send final 100% progress.
        mainHandler.post {
            events.onProgress(
                ExtractionProgress(
                    archivePath = archivePath,
                    bytesExtracted = totalBytes,
                    totalBytes = totalBytes,
                )
            ) { }
        }

        canceledPaths.remove(archivePath)

        // Prefer the files we just wrote (handles re-extraction where
        // files already existed before extraction started).
        val result = when {
            extractedFiles.size == 1 -> extractedFiles.first()
            extractedFiles.isNotEmpty() -> {
                extractedFiles.maxByOrNull { File(it).length() } ?: outputDir.absolutePath
            }
            else -> outputDir.absolutePath
        }

        Log.i(TAG, "extraction complete: $result (${extractedFiles.size} files)")
        return result
    }
}
