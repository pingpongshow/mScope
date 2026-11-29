plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

// The UI and image pipeline are the shared web core in ../web, bundled as assets.
val webAssets = layout.buildDirectory.dir("generated/webAssets")
val copyWeb = tasks.register<Copy>("copyWeb") {
    from(rootProject.file("../web"))
    into(webAssets.map { it.dir("web") })
}

android {
    namespace = "local.mscope.android"
    compileSdk = 35
    defaultConfig {
        applicationId = "local.mscope.android"
        minSdk = 29
        targetSdk = 34
        versionCode = 1
        versionName = "1.0.0"
    }
    buildTypes {
        release { isMinifyEnabled = false; signingConfig = signingConfigs.getByName("debug") }
    }
    compileOptions { sourceCompatibility = JavaVersion.VERSION_17; targetCompatibility = JavaVersion.VERSION_17 }
    kotlinOptions { jvmTarget = "17" }
    sourceSets["main"].assets.srcDir(webAssets)
}

tasks.named("preBuild") { dependsOn(copyWeb) }

dependencies {
    implementation("androidx.webkit:webkit:1.12.1")
}
