import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing credentials live in android/key.properties, which is
// gitignored and must never be committed (see CHANGES_AUDIT.md, "Phase 2
// signing setup", for how to create the keystore and this file). The file
// defines: storeFile, storePassword, keyAlias, keyPassword.
// storeFile is resolved relative to android/app/, so a keystore kept in
// android/ is referenced as "../upload-keystore.jks"; an absolute path
// (forward slashes on Windows) also works and is preferred.
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "com.unomaster.uno_game"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Unique application ID for UNO Master. Changing this after release
        // would make Android and Google Play treat it as a different app.
        applicationId = "com.unomaster.uno_game"
        // SDK levels follow the Flutter defaults for the installed SDK.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (keystorePropertiesFile.exists()) {
            create("release") {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    buildTypes {
        release {
            if (keystorePropertiesFile.exists()) {
                signingConfig = signingConfigs.getByName("release")
            } else {
                // WARNING: android/key.properties not found, so this release
                // build falls back to DEBUG signing. That keeps
                // `flutter run --release` working for local testing, but a
                // debug-signed build must NOT be published or shared as a
                // release: Google Play rejects it, and it cannot update (or
                // be updated by) a properly release-signed install. Create
                // the keystore + key.properties first — see
                // CHANGES_AUDIT.md, "Phase 2 signing setup".
                println(
                    "WARNING: android/key.properties not found - release build " +
                        "is DEBUG-signed and not suitable for distribution."
                )
                signingConfig = signingConfigs.getByName("debug")
            }
        }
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
