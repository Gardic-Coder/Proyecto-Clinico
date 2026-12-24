package com.proyectoclinico.mednexo

import android.app.Activity
import android.app.KeyguardManager
import android.content.Context
import android.content.pm.ApplicationInfo
import android.os.Build
import android.view.WindowManager
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Canal nativo de endurecimiento del dispositivo (SEC-17 / #138):
 * - Control de WindowManager.LayoutParams.FLAG_SECURE (bloquea capturas y thumbnails en recientes).
 * - Detección heurística de root/tamper para aviso y degradación segura.
 * - Consulta de disponibilidad de bloqueo de dispositivo (PIN/patrón/biometría).
 */
class DeviceSecurityChannel(private val activity: Activity) : MethodChannel.MethodCallHandler {
    companion object {
        const val channelName = "mednexo/device_security"

        private val rootPaths = listOf(
            "/system/app/Superuser.apk",
            "/sbin/su",
            "/system/bin/su",
            "/system/xbin/su",
            "/data/local/xbin/su",
            "/data/local/bin/su",
            "/system/sd/xbin/su",
            "/system/bin/failsafe/su",
            "/data/local/su",
            "/su/bin/su",
            "/magisk/.core"
        )
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "setFlagSecure" -> {
                val enabled = call.argument<Boolean>("enabled") ?: true
                activity.runOnUiThread {
                    if (enabled) {
                        activity.window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    } else {
                        activity.window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    }
                    result.success(enabled)
                }
            }
            "checkIntegrity" -> {
                val reasons = mutableListOf<String>()
                val tags = Build.TAGS
                if (tags != null && tags.contains("test-keys")) {
                    reasons.add("test_keys_build")
                }
                if (rootPaths.any { File(it).exists() }) {
                    reasons.add("su_binary_present")
                }
                val isDebuggable = (activity.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
                if (isDebuggable) {
                    reasons.add("debuggable_app")
                }
                val keyguard = activity.getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
                val deviceSecure = keyguard?.isDeviceSecure ?: false
                result.success(
                    mapOf(
                        "platform" to "android",
                        "compromised" to reasons.any { it != "debuggable_app" },
                        "reasons" to reasons,
                        "supportsFlagSecure" to true,
                        "supportsDeviceCredential" to deviceSecure
                    )
                )
            }
            else -> result.notImplemented()
        }
    }
}
