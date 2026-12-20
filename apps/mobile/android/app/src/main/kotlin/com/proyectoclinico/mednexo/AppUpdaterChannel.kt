package com.proyectoclinico.mednexo

import android.app.Activity
import android.content.Intent
import android.content.pm.PackageInfo
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Canal nativo Android para actualizaciones OTA de APK desde un repositorio
 * público de GitHub Releases: consulta versión instalada, comprueba permiso
 * de instalación desde fuentes desconocidas e invoca el instalador del sistema
 * mediante [FileProvider] sin dependencias de terceros.
 */
class AppUpdaterChannel(private val activity: Activity) : MethodChannel.MethodCallHandler {
    companion object {
        const val channelName = "mednexo/app_updater"

        fun cleanupUpdatesDir(activity: Activity, maxAgeMs: Long = 24 * 60 * 60 * 1000L) {
            val updatesDir = File(activity.cacheDir, "updates")
            if (!updatesDir.exists() || !updatesDir.isDirectory) return
            val now = System.currentTimeMillis()
            updatesDir.listFiles()?.forEach { file ->
                if (maxAgeMs <= 0L || (now - file.lastModified()) >= maxAgeMs) {
                    file.delete()
                }
            }
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getInstalledVersion" -> handleGetInstalledVersion(result)
            "canRequestPackageInstalls" -> handleCanRequestPackageInstalls(result)
            "openUnknownSourcesSettings" -> handleOpenUnknownSourcesSettings(result)
            "installApk" -> handleInstallApk(call, result)
            "cleanupUpdates" -> {
                cleanupUpdatesDir(activity, maxAgeMs = 0L)
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    private fun handleGetInstalledVersion(result: MethodChannel.Result) {
        try {
            val pm = activity.packageManager
            val info: PackageInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.getPackageInfo(
                    activity.packageName,
                    android.content.pm.PackageManager.PackageInfoFlags.of(0)
                )
            } else {
                @Suppress("DEPRECATION")
                pm.getPackageInfo(activity.packageName, 0)
            }
            val versionName = info.versionName ?: "0.0.0"
            val buildNumber = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                info.longVersionCode
            } else {
                @Suppress("DEPRECATION")
                info.versionCode.toLong()
            }
            result.success(
                mapOf(
                    "versionName" to versionName,
                    "buildNumber" to buildNumber
                )
            )
        } catch (e: Exception) {
            result.error("version_error", e.message ?: "No se pudo leer la versión instalada", null)
        }
    }

    private fun handleCanRequestPackageInstalls(result: MethodChannel.Result) {
        val allowed = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            activity.packageManager.canRequestPackageInstalls()
        } else {
            true
        }
        result.success(allowed)
    }

    private fun handleOpenUnknownSourcesSettings(result: MethodChannel.Result) {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val intent = Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:${activity.packageName}")
                ).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                activity.startActivity(intent)
            }
            result.success(true)
        } catch (e: Exception) {
            result.error("settings_error", e.message ?: "No se pudieron abrir los ajustes", null)
        }
    }

    private fun handleInstallApk(call: MethodCall, result: MethodChannel.Result) {
        val filePath = call.argument<String>("filePath")?.trim().orEmpty()
        if (filePath.isEmpty()) {
            result.error("invalid_args", "filePath requerido", null)
            return
        }
        try {
            val file = File(filePath).canonicalFile
            val updatesDir = File(activity.cacheDir, "updates").canonicalFile
            if (!file.exists() || !file.isFile) {
                result.error("file_not_found", "El archivo APK no existe", null)
                return
            }
            if (!file.path.startsWith(updatesDir.path + File.separator)) {
                result.error("invalid_path", "La APK debe residir en cache/updates", null)
                return
            }
            val uri = FileProvider.getUriForFile(
                activity,
                "${activity.packageName}.fileprovider",
                file
            )
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            activity.startActivity(intent)
            result.success(true)
        } catch (e: Exception) {
            result.error("install_error", e.message ?: "No se pudo iniciar la instalación", null)
        }
    }
}
