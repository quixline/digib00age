import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing details live in android/key.properties, which is gitignored
// (it holds the keystore password). See key.properties.example for the format.
val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties()
if (keystorePropertiesFile.exists()) {
    keystorePropertiesFile.inputStream().use { keystoreProperties.load(it) }
}

android {
    namespace = "com.digib00age.digib00age"
    // libarchive-android 1.1.7 (v2.9 Item 4) asks to be built against 37.2.
    // This changes what the app is built against, not which devices run it.
    compileSdk { version = release(37) { minorApiLevel = 2 } }
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.digib00age.digib00age"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (keystorePropertiesFile.exists()) {
            create("release") {
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                storeFile = file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
            }
        }
    }

    buildTypes {
        release {
            // Always the release key. A release build without key.properties is
            // stopped below rather than silently signed with the debug key.
            if (keystorePropertiesFile.exists()) {
                signingConfig = signingConfigs.getByName("release")
            }
            // The native libraries' symbols go in the app bundle, so that Google
            // Play's crash reports can be read (v2.17 Item 12). R8's mapping file
            // is put in the bundle without asking.
            ndk { debugSymbolLevel = "FULL" }
        }
    }
}

// Debug builds never need the key; any release task without it fails here.
gradle.taskGraph.whenReady {
    if (!keystorePropertiesFile.exists() &&
        allTasks.any { it.project == project && it.name.contains("Release") }
    ) {
        throw GradleException(
            "android/key.properties not found: release builds must be signed with the " +
                "release key. Copy key.properties.example to key.properties and fill it in."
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

dependencies {
    // Unpacks the pages of a CBR (RarUnpacker.kt). Its licence notices are in
    // assets/licences and the repo's NOTICE.
    implementation("me.zhanghai.android.libarchive:library:1.1.7")
}
