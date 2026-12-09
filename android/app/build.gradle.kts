plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "io.github.sanskar_singh111.tvsetup"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "io.github.sanskar_singh111.tvsetup"
        // Android 8: the oldest with the Keystore features, notification channels and foreground services used here.
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // The phone app's own release key, never the launcher's. tool/build_android_release.sh reads its password from the
    // macOS Keychain into the environment for one build; the key file lives outside every repository. Without those
    // variables (CI, a plain `flutter build`), release builds are signed with the debug key and can't update a phone
    // that has the real release installed.
    val releaseKey = System.getenv("TVSETUP_ANDROID_KEYSTORE")
    val releasePass = System.getenv("TVSETUP_ANDROID_KEYSTORE_PASS")
    signingConfigs {
        if (releaseKey != null && releasePass != null) {
            create("release") {
                storeFile = file(releaseKey)
                storeType = "PKCS12"
                storePassword = releasePass
                keyAlias = "tvsetup-android"
                keyPassword = releasePass
            }
        }
    }

    buildTypes {
        release {
            // Measuring builds (README, "Profiling on a phone") set TVSETUP_ANDROID_ID_SUFFIX=.measure: they install next
            // to the real app, signed with the debug key, never in its place.
            System.getenv("TVSETUP_ANDROID_ID_SUFFIX")?.let { applicationIdSuffix = it }
            // CI sets TVSETUP_ANDROID_UNSIGNED=1: its APKs are for checking only and carry no signature at all.
            signingConfig = if (System.getenv("TVSETUP_ANDROID_UNSIGNED") == "1") null
                else signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
        }
        // A profile build installs next to the release app (its own ID and data), so a phone can be profiled
        // without replacing or touching the app people use.
        getByName("profile") {
            applicationIdSuffix = ".profile"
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
