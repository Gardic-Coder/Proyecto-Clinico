import java.io.File
import org.gradle.api.GradleException

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystorePath = System.getenv("KEYSTORE_PATH")?.trim().orEmpty()
val keystoreFile = keystorePath.takeIf { it.isNotEmpty() }?.let(::File)
val signingStorePassword = System.getenv("KEYSTORE_PASSWORD")?.trim().orEmpty()
val signingKeyAlias = System.getenv("KEY_ALIAS")?.trim().orEmpty()
val signingKeyPassword = System.getenv("KEY_PASSWORD")?.trim().orEmpty()
val releaseSigningAvailable =
    keystoreFile?.isFile == true &&
        signingStorePassword.isNotEmpty() &&
        signingKeyAlias.isNotEmpty() &&
        signingKeyPassword.isNotEmpty()

android {
    namespace = "com.proyectoclinico.mednexo"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.proyectoclinico.mednexo"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (releaseSigningAvailable) {
            create("release") {
                storeFile = requireNotNull(keystoreFile)
                storePassword = signingStorePassword
                this.keyAlias = signingKeyAlias
                this.keyPassword = signingKeyPassword
            }
        }
    }

    buildTypes {
        debug {
            // En CI, si KEYSTORE_PATH está presente (secret ANDROID_KEYSTORE_BASE64),
            // firmamos también la APK debug con el keystore fijo para mantener un
            // SHA-1 estable compatible con Google Sign-In / Credential Manager (#103).
            signingConfig = if (releaseSigningAvailable) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
        release {
            // Sin fallback a la clave debug: un release sin keystore debe fallar.
            if (releaseSigningAvailable) {
                signingConfig = signingConfigs.getByName("release")
            }
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }
}

// Bloquea solo las tareas de release. `whenReady` no afecta a los builds debug
// locales, que pueden seguir usando la clave debug.
gradle.taskGraph.whenReady {
    val releaseTasks = setOf("assembleRelease", "bundleRelease", "packageRelease")
    if (allTasks.any { it.name in releaseTasks } && !releaseSigningAvailable) {
        throw GradleException(
            "Build release bloqueado: define KEYSTORE_PATH, KEYSTORE_PASSWORD, " +
                "KEY_ALIAS y KEY_PASSWORD con el keystore de release (#125)."
        )
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
