import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing: android/key.properties + android/dosenator-release.jks, both
// kept out of version control. Without them the build falls back to the debug
// key, which is fine for trying the app but not for handing out an APK.
val keyProps = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}

android {
    namespace = "id.kelompok1.dosenator"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        applicationId = "id.kelompok1.dosenator"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        // RWKV-V7 runs on the phone: 64-bit ARM devices, plus x86_64 for the emulator.
        ndk {
            abiFilters.clear()
            abiFilters += listOf("arm64-v8a", "x86_64")
        }
        externalNativeBuild {
            cmake {
                arguments += listOf("-DCMAKE_BUILD_TYPE=Release", "-DANDROID_STL=c++_static")
            }
        }
    }

    // Native engine: native/dosenator_llm.cpp + llama.cpp (see native/CMakeLists.txt)
    externalNativeBuild {
        cmake {
            path = file("../../native/CMakeLists.txt")
            version = "3.22.1"
        }
    }

    packaging {
        jniLibs {
            // ggml loads the best CPU variant (armv8.0 ... armv9.2) from the
            // extracted library directory at runtime.
            useLegacyPackaging = true
            // 32-bit ARM is not a target (no Flutter engine is packaged for it,
            // and RWKV would be too slow there).
            excludes += "lib/armeabi-v7a/**"
        }
    }

    signingConfigs {
        if (keyProps.isNotEmpty()) {
            create("release") {
                storeFile = rootProject.file(keyProps.getProperty("storeFile"))
                storePassword = keyProps.getProperty("storePassword")
                keyAlias = keyProps.getProperty("keyAlias")
                keyPassword = keyProps.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("release") ?: run {
                logger.warn("android/key.properties not found: signing the release build with the debug key")
                signingConfigs.getByName("debug")
            }
            ndk {
                debugSymbolLevel = "NONE"
            }
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    // PDF text extraction (Konteks → Upload PDF), Apache-2.0, pure Java.
    implementation("com.tom-roush:pdfbox-android:2.0.27.0")
}
