import java.util.Properties

plugins {
    id("com.android.application")
    // AGP 9: do not apply the Kotlin Gradle plugin here. The Flutter Gradle
    // plugin applies it (android.builtInKotlin=false); it must come after AGP.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystorePropsFile = rootProject.file("keystore.properties")
val keystoreProps = Properties()
if (keystorePropsFile.exists()) {
    keystoreProps.load(keystorePropsFile.inputStream())
}

fun envOrProp(envKey: String, propKey: String): String {
    return System.getenv(envKey)?.takeIf { it.isNotEmpty() }
        ?: keystoreProps.getProperty(propKey, "")
}

val unsignedCandidate = System.getenv("JXU_UNSIGNED_CANDIDATE") == "true"
val releaseKeystorePath = envOrProp("KEYSTORE_FILE", "storeFile")
val releaseSigningInputs = mapOf(
    "KEYSTORE_FILE/storeFile" to releaseKeystorePath,
    "KEYSTORE_PASSWORD/storePassword" to envOrProp("KEYSTORE_PASSWORD", "storePassword"),
    "KEY_ALIAS/keyAlias" to envOrProp("KEY_ALIAS", "keyAlias"),
    "KEY_PASSWORD/keyPassword" to envOrProp("KEY_PASSWORD", "keyPassword"),
)

android {
    namespace = "edu.zjxu.jxucampushub"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "edu.zjxu.jxucampushub"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            if (releaseKeystorePath.isNotEmpty()) {
                storeFile = file(releaseKeystorePath)
                storePassword = releaseSigningInputs.getValue("KEYSTORE_PASSWORD/storePassword")
                keyAlias = releaseSigningInputs.getValue("KEY_ALIAS/keyAlias")
                keyPassword = releaseSigningInputs.getValue("KEY_PASSWORD/keyPassword")
            }
        }
    }

    buildTypes {
        debug {
            // 与 release 包名隔离，便于在真机上与正式版共存并测试微信跳转。
            applicationIdSuffix = ".dev"
            val ksFilePath = envOrProp("KEYSTORE_FILE", "storeFile")
            if (ksFilePath.isNotEmpty()) {
                signingConfig = signingConfigs.getByName("release")
            }
        }

        // 独立 .profile 包名后缀，可与正式版及 debug (.dev) 并存；AOT 构建，体积更小、帧率接近正式版。
        val profileBuildType = maybeCreate("profile")
        profileBuildType.initWith(getByName("debug"))
        profileBuildType.applicationIdSuffix = ".profile"

        release {
            if (releaseKeystorePath.isNotEmpty()) {
                signingConfig = signingConfigs.getByName("release")
            }
        }
    }

    sourceSets {
        // debug 与 profile 均带 .dev 后缀，共用同一套 dev 图标覆盖（蓝色背景）。
        getByName("debug").res.srcDir("src/dev/res")
        maybeCreate("profile").res.srcDir("src/dev/res")
    }

    testOptions {
        unitTests {
            // 本地 JVM 单测需要构造/抛出 android.jar 里的异常类型
            // （ActivityNotFoundException/SecurityException）来模拟启动失败分支。
            isReturnDefaultValues = true
        }
    }
}

// Keep debug builds usable without private signing material, but fail closed as
// soon as a release task is actually requested. An unsigned or debug-signed APK
// cannot replace an installed production build and must never be published.
gradle.taskGraph.whenReady {
    val requestsReleaseBuild = allTasks.any { task ->
        task.project == project && task.name.contains("Release", ignoreCase = true)
    }
    if (requestsReleaseBuild && unsignedCandidate && releaseSigningInputs.values.any { it.isNotBlank() }) {
        throw GradleException("Unsigned candidate requires an environment without signing credentials")
    }
    if (requestsReleaseBuild && !unsignedCandidate) {
        val missingInputs = releaseSigningInputs
            .filterValues { it.isBlank() }
            .keys
            .sorted()
        if (missingInputs.isNotEmpty()) {
            throw GradleException(
                "Release signing is required; missing: ${missingInputs.joinToString()}",
            )
        }
        val keystoreFile = file(releaseKeystorePath)
        if (!keystoreFile.isFile) {
            throw GradleException("Release signing keystore does not exist: ${keystoreFile.path}")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

// Check the working tree, including uncommitted Flutter and Prism edits.
val checkUiCopy by tasks.registering(Exec::class) {
    val sdk = Properties().apply {
        rootProject.file("local.properties").inputStream().use { load(it) }
    }.getProperty("flutter.sdk")
    val windows = System.getProperty("os.name").startsWith("Windows")
    val dart = File(sdk, "bin/cache/dart-sdk/bin/" + if (windows) "dart.exe" else "dart")
    workingDir(rootProject.projectDir.parentFile)
    commandLine(dart.absolutePath, "tool/check_ui_copy.dart")
}
tasks.matching { it.name == "preBuild" || it.name.startsWith("compileFlutterBuild") }.configureEach {
    dependsOn(checkUiCopy)
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    testImplementation("junit:junit:4.13.2")
    testImplementation("com.squareup.okhttp3:mockwebserver:4.12.0")
}
