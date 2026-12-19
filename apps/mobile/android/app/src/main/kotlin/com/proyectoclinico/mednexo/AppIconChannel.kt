package com.proyectoclinico.mednexo

import android.app.Activity
import android.content.ComponentName
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Canal nativo Android para alternar entre los 3 iconos de launcher de MedNexo
 * (Opción A, Opción B, Opción C) usando `<activity-alias>` y reportar la versión
 * mayor de Android para telemetría sin PII.
 */
class AppIconChannel(private val activity: Activity) : MethodChannel.MethodCallHandler {
    companion object {
        const val channelName = "mednexo/app_icon"

        private val aliases = mapOf(
            "option_a" to ".LauncherIconA",
            "option_b" to ".LauncherIconB",
            "option_c" to ".LauncherIconC",
        )
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getActiveIcon" -> result.success(detectActiveIcon())
            "setActiveIcon" -> {
                val iconId = call.argument<String>("iconId")?.trim().orEmpty()
                if (!aliases.containsKey(iconId)) {
                    result.error("invalid_icon", "Icono no soportado: $iconId", null)
                    return
                }
                try {
                    applyIconAlias(iconId)
                    result.success(iconId)
                } catch (e: Exception) {
                    result.error("icon_error", e.message ?: "No se pudo cambiar el icono", null)
                }
            }
            "getAndroidOsMajor" -> {
                val release = Build.VERSION.RELEASE ?: ""
                val major = Regex("^(\\d{1,3})").find(release)?.groupValues?.get(1)
                    ?: Build.VERSION.SDK_INT.toString()
                result.success(major)
            }
            else -> result.notImplemented()
        }
    }

    private fun detectActiveIcon(): String {
        val pm = activity.packageManager
        for ((id, suffix) in aliases) {
            val cn = ComponentName(activity.packageName, "${activity.packageName}$suffix")
            val state = pm.getComponentEnabledSetting(cn)
            if (state == PackageManager.COMPONENT_ENABLED_STATE_ENABLED) {
                return id
            }
        }
        return "option_a"
    }

    private fun applyIconAlias(targetId: String) {
        val pm = activity.packageManager
        // Primero habilitar el alias objetivo, luego deshabilitar los demás para
        // evitar que el launcher pierda momentáneamente el icono de la app.
        val targetSuffix = aliases[targetId]!!
        val targetComponent = ComponentName(activity.packageName, "${activity.packageName}$targetSuffix")
        pm.setComponentEnabledSetting(
            targetComponent,
            PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
            PackageManager.DONT_KILL_APP,
        )
        for ((id, suffix) in aliases) {
            if (id == targetId) continue
            val cn = ComponentName(activity.packageName, "${activity.packageName}$suffix")
            pm.setComponentEnabledSetting(
                cn,
                PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                PackageManager.DONT_KILL_APP,
            )
        }
    }
}
