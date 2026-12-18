import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.plugin.compose")
}

// Upload key lives outside git: android/keystore.properties + the .jks it points to (CI writes both from secrets).
// Without it release builds come out unsigned.
val keys = Properties().apply { rootProject.file("keystore.properties").takeIf { it.exists() }?.inputStream()?.use { load(it) } }

android {
    namespace = "com.borodutch.raincity"
    compileSdk = 36
    defaultConfig {
        applicationId = "com.borodutch.raincity"
        minSdk = 26
        targetSdk = 36
        versionCode = 1
        versionName = "1.0.0"
        // -Papi=http://10.0.2.2:8080 points a build at a local backend.
        buildConfigField("String", "API", "\"${project.findProperty("api") ?: "https://raincitytransit.com"}\"")
    }
    signingConfigs {
        if (keys.isNotEmpty()) create("upload") {
            storeFile = rootProject.file(keys.getProperty("storeFile"))
            storePassword = keys.getProperty("storePassword")
            keyAlias = keys.getProperty("keyAlias")
            keyPassword = keys.getProperty("keyPassword")
        }
    }
    buildFeatures { buildConfig = true }
    dependenciesInfo { includeInApk = false }
    testOptions { unitTests.isReturnDefaultValues = true }
    // MapLibre's native code is most of the APK. Play splits the AAB per ABI; the release APK carries these three.
    // (No ABI split APKs: AGP can't build them in the same run as the bundle, issuetracker 402800800.)
    defaultConfig.ndk.abiFilters += listOf("arm64-v8a", "armeabi-v7a", "x86_64")
    // Compress libmaplibre.so in the APK (13 MB stored → ~5 MB): smaller download for sideloads and F-Droid.
    packaging.jniLibs.useLegacyPackaging = true
    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            signingConfig = signingConfigs.findByName("upload")
                ?: if (project.hasProperty("debugSign")) signingConfigs.getByName("debug") else null // -PdebugSign: installable release build without the upload key
        }
    }
}

dependencies {
    implementation(platform("androidx.compose:compose-bom:2025.12.01"))
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.activity:activity-compose:1.13.0")
    implementation("org.maplibre.gl:android-sdk:13.8.0")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20250517")
}
