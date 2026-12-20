import java.security.MessageDigest

import java.util.Properties

// 正式签名：用与现役应用同一套密钥（~/.hazel，不在仓库里）。没有密钥时退回调试签名。
val hgKeyDir = File(System.getProperty("user.home"), ".hazel")
val hgKeyProps = Properties().apply {
    val f = File(hgKeyDir, "keystore.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.aimesh.player"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // 榛子 Hazel：和 iPhone 版同一个标识
        applicationId = "com.aimesh.player"
        // 测试包：gradle.properties 里写 hazelIdSuffix=.nt 就能和正式版并排安装（换包名和桌面上的名字）
        val idSuffix = (project.findProperty("hazelIdSuffix") as String?) ?: ""
        if (idSuffix.isNotEmpty()) applicationIdSuffix = idSuffix
        manifestPlaceholders["appLabel"] = if (idSuffix.isNotEmpty()) "Hazel 直连测试" else "@string/app_name"
        // You can update the following values to match your application needs.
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
        if (hgKeyProps.isNotEmpty()) {
            create("hg") {
                storeFile = File(hgKeyDir, "release.keystore")
                storePassword = hgKeyProps.getProperty("storePassword")
                keyAlias = hgKeyProps.getProperty("keyAlias")
                keyPassword = hgKeyProps.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("hg") ?: signingConfigs.getByName("debug")
        }
    }

    // 应用商店版：-PhazelStore=true（或环境变量 ORG_GRADLE_PROJECT_hazelStore=true），配合 --dart-define=HAZEL_STORE=true
    if ((project.findProperty("hazelStore") as String?) == "true") {
        sourceSets.getByName("release").manifest.srcFile("src/store/AndroidManifest.xml")
    }
}

// 播放内核 libmpv 用我们自己编的（FFmpeg 7.1 + mpv 0.40，scripts/libmpv/android/build.sh），盖掉 media_kit 自带的 2023 年旧版（FFmpeg 6.0）。
// 库文件不进 git（四种架构共 60MB），放在 src/main/jniLibs/<架构>/libmpv.so；libmpv.sha256 记着验证过的那一版，
// 缺了或者对不上就不让打包——否则会悄悄打进旧内核
android.packaging.jniLibs.pickFirsts += "lib/*/libmpv.so"
tasks.named("preBuild") {
    doFirst {
        file("libmpv.sha256").readLines().filter { it.isNotBlank() }.forEach { line ->
            val (sum, rel) = line.trim().split(Regex("\\s+"), 2)
            val f = file("src/main/jniLibs/$rel")
            if (!f.exists()) throw GradleException("缺少播放内核 ${f.path}：用 scripts/libmpv/android/build.sh 编，或从 ~/.hazel/libmpv-android/ 拷回来")
            val got = MessageDigest.getInstance("SHA-256").digest(f.readBytes()).joinToString("") { b -> "%02x".format(b) }
            if (got != sum) throw GradleException("播放内核 ${f.path} 和 libmpv.sha256 里记的不是同一版")
        }
    }
}

// 只打 arm64 时（发版脚本用 --target-platform android-arm64），把插件自带的其他架构小库也去掉。
// 要是留着，支持这些架构的设备会按它们来装，却找不到对应的 libflutter.so，一打开就闪退（1.4.0 的问题）
if (project.findProperty("target-platform") == "android-arm64") {
    android.packaging.jniLibs.excludes += listOf("lib/armeabi-v7a/**", "lib/x86_64/**", "lib/x86/**")
    // 上面那条管不到本工程自己 jniLibs 目录里的库（我们编的 libmpv.so），这些要靠 abiFilters 去掉
    android.defaultConfig.ndk.abiFilters.clear()
    android.defaultConfig.ndk.abiFilters += "arm64-v8a"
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
    implementation("androidx.core:core-ktx:1.13.1")
}
