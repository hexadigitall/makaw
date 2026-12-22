import java.util.Properties

plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.hexadigitall.makaw"
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.hexadigitall.makaw"
        manifestPlaceholders["makawLabel"] = "Makaw"
        minSdk = flutter.minSdkVersion
        targetSdk = 34
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    val keystorePropertiesFile = rootProject.file("key.properties")
    val keystoreProperties = Properties()
    if (keystorePropertiesFile.exists()) {
        keystoreProperties.load(keystorePropertiesFile.inputStream())
    }

    signingConfigs {
        create("release") {
            storeFile = file(keystoreProperties["storeFile"] as String)
            storePassword = keystoreProperties["storePassword"] as String
            keyAlias = keystoreProperties["keyAlias"] as String
            keyPassword = keystoreProperties["keyPassword"] as String
            @Suppress("DEPRECATION")
            isV1SigningEnabled = true
            @Suppress("DEPRECATION")
            isV2SigningEnabled = true
        }
    }

    buildTypes {
        // Opt-in test identity: install alongside a user's Makaw workspace.
        debug {
            if (providers.gradleProperty("ex1Gate").orNull == "true") {
                applicationIdSuffix = ".qa.ex1"
                manifestPlaceholders["makawLabel"] = "Makaw EX1 QA"
            }
        }
        // Profiling is a different install from both production and EX1 QA.
        // Flutter creates this build type; never change the release identity.
        getByName("profile") {
            if (providers.gradleProperty("modelsGate").orNull == "true") {
                require(providers.gradleProperty("tb1Gate").orNull != "true") { "Choose one QA profile identity" }
                applicationIdSuffix = ".qa.models"
                manifestPlaceholders["makawLabel"] = "Makaw Models QA"
            }
            if (providers.gradleProperty("tb1Gate").orNull == "true") {
                applicationIdSuffix = ".qa.tb1"
                manifestPlaceholders["makawLabel"] = "Makaw Tab QA"
            }
        }
        release {
            signingConfig = signingConfigs.getByName("release")
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }

    applicationVariants.all {
        outputs.all {
            val output = this as com.android.build.gradle.internal.api.BaseVariantOutputImpl
            val abi = if (outputFileName.contains("arm64")) "arm64"
                      else if (outputFileName.contains("armeabi")) "arm"
                      else if (outputFileName.contains("x86_64")) "x86_64"
                      else "universal"
            output.outputFileName = "makaw-${versionName}-${abi}.apk"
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
