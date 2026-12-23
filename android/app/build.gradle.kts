import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// The key that proves an update comes from the same maker. Kept out of the
// repository: android/key.properties here, environment variables in CI.
val keyFile = rootProject.file("key.properties")
val key = Properties().apply { if (keyFile.exists()) keyFile.inputStream().use { load(it) } }
fun signing(name: String, env: String): String? = key.getProperty(name) ?: System.getenv(env)?.takeIf { it.isNotEmpty() }
val storePath = signing("storeFile", "YFDM_KEYSTORE")

android {
    namespace = "io.github.qap1.yfdm"
    // The notifications plugin needs 37, which is newer than Flutter's default.
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "io.github.qap1.yfdm"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Release lint crashes inside a plugin's Kotlin analysis; the app is linted in CI instead.
    lint {
        checkReleaseBuilds = false
        abortOnError = false
    }

    signingConfigs {
        if (storePath != null) {
            create("release") {
                storeFile = file(storePath)
                storePassword = signing("storePassword", "YFDM_KEYSTORE_PASSWORD")
                keyAlias = signing("keyAlias", "YFDM_KEY_ALIAS") ?: "yfdm"
                keyPassword = signing("keyPassword", "YFDM_KEY_PASSWORD") ?: signing("storePassword", "YFDM_KEYSTORE_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            // Without the key, a build signed with this machine's debug key still
            // installs, but can't update one that was signed with another key.
            signingConfig = signingConfigs.getByName(if (storePath != null) "release" else "debug")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}

flutter {
    source = "../.."
}
