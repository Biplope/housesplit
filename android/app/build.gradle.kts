plugins {
    id("com.android.application") // Kotlin support is built into the Android plugin
}

android {
    namespace = "app.housesplit"
    compileSdk = 37

    defaultConfig {
        applicationId = "app.housesplit"
        minSdk = 28 // Android 9 and newer
        targetSdk = 37
        versionCode = 1
        versionName = "1.0"
        // Real Android phones use ARM chips; leaving out the PC-chip copies halves the download.
        ndk { abiFilters += listOf("arm64-v8a", "armeabi-v7a") }
    }

    buildTypes {
        release {
            isMinifyEnabled = true // shrink unused code
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            // Signed with the debug key so friends can install the .apk directly (not for the Play Store).
            signingConfig = signingConfigs.getByName("debug")
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    // The app shows the same page as the website and the iPhone app: ../index.html, ../config.js, ../icon.svg
    sourceSets["main"].assets.directories.add("build/generated/web")
}

val copyWeb by tasks.registering(Copy::class) {
    from(rootProject.file("../index.html"), rootProject.file("../config.js"), rootProject.file("../icon.svg"))
    into(layout.buildDirectory.dir("generated/web"))
}
tasks.named("preBuild") { dependsOn(copyWeb) }

dependencies {
    implementation("androidx.core:core-ktx:1.19.1")
    implementation("androidx.activity:activity-ktx:1.13.0")
    implementation("androidx.webkit:webkit:1.18.0")
    implementation("com.google.mlkit:text-recognition:16.0.1") // on-device receipt reading, works offline
}
