package com.caprado.romgi

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Installs a downloaded APK (in-app updater).
 *
 * distinct from the generic "open with" channel: this checks the
 * "install unknown apps" permission first and sends the user to the right
 * Settings screen when it is missing, instead of silently doing nothing.
 */
class UpdateInstaller(private val context: Context) : MethodChannel.MethodCallHandler {

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "canInstall" -> result.success(canInstall())
            "openInstallSettings" -> {
                try {
                    openSettings()
                    result.success(true)
                } catch (t: Throwable) {
                    result.error("SETTINGS_FAILED", t.message, null)
                }
            }
            "installApk" -> {
                val path = call.argument<String>("path")
                if (path.isNullOrEmpty()) {
                    result.error("ARG", "path is required", null)
                    return
                }
                try {
                    if (!canInstall()) {
                        openSettings()
                        result.success(false)
                        return
                    }
                    install(path)
                    result.success(true)
                } catch (t: Throwable) {
                    result.error("INSTALL_FAILED", t.message, null)
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun canInstall(): Boolean {
        return try {
            context.packageManager.canRequestPackageInstalls()
        } catch (_: Throwable) {
            true // pre-Oreo: always allowed
        }
    }

    private fun openSettings() {
        val intent = Intent(
            Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
            Uri.parse("package:${context.packageName}"),
        ).apply { addFlags(Intent.FLAG_ACTIVITY_NEW_TASK) }
        context.startActivity(intent)
    }

    private fun install(path: String) {
        val file = File(path)
        if (!file.isFile) throw IllegalStateException("APK not found: $path")
        val uri = FileProvider.getUriForFile(
            context,
            "${context.packageName}.fileprovider",
            file,
        )
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        context.startActivity(intent)
    }
}
