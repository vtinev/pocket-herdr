import java.util.Base64

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// versionCode from the version name: 1.2.3 -> 1_002_003. It only ever grows with the version,
// and Android refuses an update whose versionCode is not higher.
val versionParts = flutter.versionName.substringBefore('+').split('.').map { it.toInt() }
val releaseVersionCode = versionParts[0] * 1_000_000 + versionParts[1] * 1_000 + versionParts[2]

val signingEnv = listOf("ANDROID_KEYSTORE_B64", "ANDROID_KEYSTORE_PASSWORD", "ANDROID_KEY_ALIAS", "ANDROID_KEY_PASSWORD")
    .associateWith { System.getenv(it) }
val canSignRelease = signingEnv.values.all { !it.isNullOrBlank() }

android {
    // LiteRT-LM's native code is downloaded on demand (LocalAi.kt, ENGINE), so the APK
    // carries none of it; the app itself is ARM only.
    packaging {
        jniLibs {
            excludes += listOf(
                "lib/*/libLiteRt.so",
                "lib/*/liblitert_jni.so",
                "lib/*/liblitertlm_jni.so",
                "lib/*/libLiteRtClGlAccelerator.so",
                "lib/x86_64/**",
                "lib/x86/**",
            )
        }
    }

    namespace = "dev.pocketdevdesk.app"
    // flutter_local_notifications and androidx.core 1.19 compile against 37; targetSdk is unchanged.
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // flutter_local_notifications uses java.time on older Android versions.
        isCoreLibraryDesugaringEnabled = true
    }

    // AGP 9's lint needs a Java 21 runtime (List.removeLast) and crashed on JDK 17
    // while linting image_picker_android in the release build. Builds and CI use 17.
    lint {
        checkReleaseBuilds = false
    }

    defaultConfig {
        applicationId = "dev.pocketdevdesk.app"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = releaseVersionCode
        versionName = flutter.versionName.substringBefore('+')
        // One universal ARM APK: phones are arm64, older ones arm32. No x86.
        ndk {
            abiFilters += listOf("arm64-v8a", "armeabi-v7a")
        }
    }

    signingConfigs {
        if (canSignRelease) {
            create("release") {
                val keystore = layout.buildDirectory.file("release.jks").get().asFile
                keystore.parentFile.mkdirs()
                keystore.writeBytes(Base64.getDecoder().decode(signingEnv.getValue("ANDROID_KEYSTORE_B64")!!.trim()))
                storeFile = keystore
                storePassword = signingEnv.getValue("ANDROID_KEYSTORE_PASSWORD")
                keyAlias = signingEnv.getValue("ANDROID_KEY_ALIAS")
                keyPassword = signingEnv.getValue("ANDROID_KEY_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            // Never the debug keys: a release signed with them could not update the real app.
            if (canSignRelease) {
                signingConfig = signingConfigs.getByName("release")
            }
        }
    }
}

// A release build without the signing secrets fails, instead of producing an APK nobody can update.
gradle.taskGraph.whenReady {
    val building = allTasks.any { it.name.contains("Release") && (it.name.startsWith("assemble") || it.name.startsWith("package") || it.name.startsWith("bundle")) }
    if (building && !canSignRelease) {
        throw GradleException("Release signing needs ${signingEnv.keys.joinToString()} in the environment.")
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
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    implementation("androidx.core:core-ktx:1.13.1")
    implementation("com.google.mlkit:genai-prompt:1.0.0")
    // Its native libraries come from LocalAi.kt ENGINE: bump both together.
    implementation("com.google.ai.edge.litertlm:litertlm-android:0.20.1")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.10.1")
}
