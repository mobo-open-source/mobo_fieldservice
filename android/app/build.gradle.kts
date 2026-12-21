import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing details live in android/key.properties (git-ignored, never
// commit it or the .jks it points to).
val keyProperties = Properties()
val keyPropertiesFile = rootProject.file("key.properties")
val hasKeyProperties = keyPropertiesFile.exists()
if (hasKeyProperties) {
    keyPropertiesFile.inputStream().use { keyProperties.load(it) }
}

android {
    namespace = "com.cybrosys.mobo_feild_service"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // Needed by flutter_local_notifications (running-timer notification).
        isCoreLibraryDesugaringEnabled = true
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.cybrosys.mobo_feild_service"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        // Only declared when key.properties exists, so a machine without it
        // can still run debug builds.
        if (hasKeyProperties) {
            create("release") {
                keyAlias = keyProperties["keyAlias"] as String
                keyPassword = keyProperties["keyPassword"] as String
                storeFile = rootProject.file(keyProperties["storeFile"] as String)
                storePassword = keyProperties["storePassword"] as String
            }
        }
    }

    buildTypes {
        release {
            // Signed only with the upload key from key.properties. There is
            // deliberately no fallback to the debug key: a release signed with
            // the public debug key would install fine but can't be trusted or
            // updated, and a CI job missing the key would produce one silently.
            // The check below fails the build instead.
            if (hasKeyProperties) {
                signingConfig = signingConfigs.getByName("release")
            }

            // R8 shrinks and obfuscates the Android (Java/Kotlin) code. The
            // Flutter Gradle plugin already turns this on for release builds;
            // it is spelled out so it can't be lost silently. Dart code is
            // obfuscated by the build command (see README, Release Signing).
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
            )
        }
    }
}

// Stop any release build (apk, appbundle, `flutter run --release`) when
// android/key.properties is missing, instead of producing an unsigned or
// debug-signed artifact. Debug and profile builds are unaffected.
gradle.taskGraph.whenReady {
    val buildsRelease = allTasks.any {
        it.project == project && it.name.contains("Release")
    }
    if (buildsRelease && !hasKeyProperties) {
        throw GradleException(
            "Release builds must be signed with your upload key, but " +
                "android/key.properties was not found. Copy " +
                "android/key.properties.example to android/key.properties and " +
                "fill it in (see README, Release Signing). Use a debug or " +
                "profile build for local testing."
        )
    }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}

flutter {
    source = "../.."
}
