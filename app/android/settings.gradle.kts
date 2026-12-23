pluginManagement {
    val flutterSdkPath =
        run {
            val properties = java.util.Properties()
            val local = file("local.properties")
            // Flutter writes UTF-8 paths, but the Android/Flutter plugins read ISO-8859-1.
            val raw = local.readText()
            raw.reader().use { properties.load(it) }
            if (raw.any { it.code > 127 }) {
                local.outputStream().use { properties.store(it, null) }
            }
            val flutterSdkPath = properties.getProperty("flutter.sdk")
            require(flutterSdkPath != null) { "flutter.sdk not set in local.properties" }
            flutterSdkPath
        }

    includeBuild("$flutterSdkPath/packages/flutter_tools/gradle")

    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "8.9.1" apply false
    id("org.jetbrains.kotlin.android") version "2.1.0" apply false
}

include(":app")
