pluginManagement {
    val flutterSdkPath =
        run {
            val properties = java.util.Properties()
            file("local.properties").let {
                if (it.exists()) it.inputStream().use { stream -> properties.load(stream) }
            }
            val path = properties.getProperty("flutter.sdk") ?: System.getenv("FLUTTER_ROOT")
            require(path != null && path.isNotEmpty()) {
                "Flutter SDK not found. Define location with flutter.sdk in local.properties or FLUTTER_ROOT env variable."
            }
            path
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
    id("com.android.application") version "9.0.1" apply false
    id("org.jetbrains.kotlin.android") version "2.3.20" apply false
}

include(":app")
