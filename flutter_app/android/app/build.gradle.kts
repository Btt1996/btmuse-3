plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.ahmed.btmu"
    // Explicit 36: flutter_plugin_android_lifecycle (via file_picker) requires
    // compiling against Android API 36+; flutter.compileSdkVersion resolves lower here.
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.ahmed.btmu"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = 36
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // 3.2 permanent release signing. The keystore and its passwords
    // arrive ONLY through environment variables (CI decodes them from
    // GitHub secrets; see 3.2-ci/SIGNING-STEPS.md). No keystore, no
    // password and no key.properties is ever committed to this repo.
    //
    // Why: release used to sign with the debug key, and every CI runner
    // mints a new debug key — so each new APK was a stranger to the
    // installed app and Android refused to install it over the library.
    // One permanent keystore ends that, from the first 3.2 install on.
    val keystorePath = System.getenv("BTMUS_KEYSTORE_PATH")
    val keystorePassword = System.getenv("BTMUS_KEYSTORE_PASSWORD")
    val keyAliasName = System.getenv("BTMUS_KEY_ALIAS")
    val keyPasswordValue = System.getenv("BTMUS_KEY_PASSWORD")
    val signingValues = listOf(
        keystorePath, keystorePassword, keyAliasName, keyPasswordValue
    )
    val hasReleaseSigning = signingValues.all { !it.isNullOrBlank() }
    if (!hasReleaseSigning && signingValues.any { !it.isNullOrBlank() }) {
        // Half a signing setup must never fall back silently: that is
        // how a debug-signed APK gets shipped as a release.
        throw GradleException(
            "Partial Btmus release signing environment: set all of " +
                "BTMUS_KEYSTORE_PATH, BTMUS_KEYSTORE_PASSWORD, " +
                "BTMUS_KEY_ALIAS and BTMUS_KEY_PASSWORD, or none of them."
        )
    }

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                storeFile = file(keystorePath!!)
                storePassword = keystorePassword
                keyAlias = keyAliasName
                keyPassword = keyPasswordValue
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (hasReleaseSigning) {
                signingConfigs.getByName("release")
            } else {
                // !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!
                // DEBUG-SIGNED FALLBACK — LOCAL BUILDS ONLY, NEVER SHIP.
                // No BTMUS_KEYSTORE_* environment was present, so this
                // release APK carries this machine's throwaway debug
                // key. It will NOT install over a real Btmus release,
                // and a real release will not install over it. CI must
                // provide the secrets and verify the certificate
                // fingerprint before publishing anything.
                // !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!
                logger.warn(
                    "Btmus: BTMUS_KEYSTORE_* not set — release build is " +
                        "DEBUG-SIGNED and must not be shipped."
                )
                signingConfigs.getByName("debug")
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
