import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

// Load signing config from key.properties
val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties()
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

val mnnArm64Only = providers
    .gradleProperty("mnn.arm64Only")
    .map(String::toBoolean)
    .orElse(true)
    .get()
val flutterTargetPlatforms = providers
    .gradleProperty("target-platform")
    .orElse("android-arm64")
    .get()
    .split(",")
    .map { it.trim() }
    .filter { it.isNotEmpty() }
val arm64OnlyFlutterTarget = flutterTargetPlatforms == listOf("android-arm64")
val x64OnlyFlutterTarget = flutterTargetPlatforms == listOf("android-x64")

if (mnnArm64Only && !flutterTargetPlatforms.contains("android-arm64")) {
    val mnnFlutterRunWarning = """
        |========== ReceiptTamer MNN LLM Run Warning ==========
        |ReceiptTamer local LLM requires an arm64 Flutter engine.
        |Current target-platform=${flutterTargetPlatforms.joinToString(",")}.
        |
        |Ordinary flutter run on an x86_64 AVD may pass android-x64.
        |That can start the app, but the arm64-only MNN LLM runtime will be skipped in an x86_64 process.
        |
        |If you want to use MNN LLM on an x86_64 AVD with ARM64 translation:
        |  1. flutter build apk --debug --target-platform android-arm64
        |  2. adb install -r build/app/outputs/flutter-apk/app-debug.apk
        |  3. adb shell am start -n com.acautomaton.receipt.tamer/.MainActivity
        |  4. Optional: flutter attach
        |
        |flutter run does not support --target-platform; build/install/attach instead.
        |=====================================================
    """.trimMargin()
    System.err.println(mnnFlutterRunWarning)
}

android {
    namespace = "com.acautomaton.receipt.tamer"
    compileSdk {
        version = release(37) { minorApiLevel = 2 }
    }
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.acautomaton.receipt.tamer"
        minSdk = 24
        targetSdk = 37
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        ndk {
            when {
                arm64OnlyFlutterTarget -> abiFilters += "arm64-v8a"
                x64OnlyFlutterTarget -> abiFilters += "x86_64"
            }
        }

        if ("android-arm64" in flutterTargetPlatforms) {
            externalNativeBuild {
                cmake {
                    abiFilters += "arm64-v8a"
                }
            }
        }
    }

    // MNN LLM NDK编译配置
    if ("android-arm64" in flutterTargetPlatforms) {
        externalNativeBuild {
            cmake {
                path = file("src/main/cpp/CMakeLists.txt")
                version = "3.18.1"
            }
        }
    }

    // 不压缩模型文件，允许通过fd直接访问
    androidResources {
        noCompress += listOf("mnn", "json", "txt", "weight")
    }

    packaging {
        jniLibs {
            // Compress native libraries in the APK; PackageManager extracts them
            // once during installation to reduce the distributed APK size.
            useLegacyPackaging = true

            if (x64OnlyFlutterTarget) {
                // Avoid selecting an incomplete translated ABI on x86_64 emulators.
                excludes += listOf("lib/arm64-v8a/**", "lib/armeabi-v7a/**", "lib/x86/**")
            } else if (mnnArm64Only && arm64OnlyFlutterTarget) {
                // MNN LLM runtime is arm64-only. If x86_64 libraries remain in an
                // arm64-target APK, Android may start a translated AVD process as x86_64
                // and fail to load the arm64 MNN libraries.
                excludes += listOf("lib/x86_64/**", "lib/armeabi-v7a/**")
            }
        }
    }

    signingConfigs {
        create("release") {
            keyAlias = keystoreProperties["keyAlias"] as String?
            keyPassword = keystoreProperties["keyPassword"] as String?
            storeFile = keystoreProperties["storeFile"]?.let { file(it) }
            storePassword = keystoreProperties["storePassword"] as String?
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    implementation("androidx.core:core:1.17.0")
    testImplementation("junit:junit:4.13.2")

    // RapidOCR 1.3.0 with 16 KB builds of the two 64-bit native runtimes.
    implementation(files("libs/OcrLibrary-1.3.0-release.aar"))

    // 图片处理
    implementation("androidx.exifinterface:exifinterface:1.3.6")
}

flutter {
    source = "../.."
}
