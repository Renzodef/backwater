plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
}

android {
    namespace = "app.backwater.android"
    compileSdk = libs.versions.android.compile.get().toInt()

    defaultConfig {
        applicationId = "app.backwater.music"
        minSdk = libs.versions.android.min.get().toInt()
        targetSdk = libs.versions.android.target.get().toInt()
        versionName = providers.gradleProperty("backwater.version").get()
        versionCode = providers.gradleProperty("backwater.versionCode").get().toInt()
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildFeatures.buildConfig = true

    // There is no key for the store yet. The key that every Android SDK makes for itself lets people install the app.
    buildTypes.named("release") { signingConfig = signingConfigs.getByName("debug") }

    // The smoke test plays the same recordings, from the same small server, as the tests of the desktop.
    sourceSets["androidTest"].kotlin.directories += "../shared/src/testServer/kotlin"
    sourceSets["androidTest"].assets.directories += "../shared/src/desktopTest/resources"

    packaging.resources.excludes += "/META-INF/{AL2.0,LGPL2.1,versions/**}"
}

dependencies {
    implementation(project(":shared"))
    implementation(libs.activity.compose)
    implementation(libs.core.ktx)
    implementation(libs.coroutines.android)
    androidTestImplementation(libs.androidx.junit)
    androidTestImplementation(libs.androidx.runner)
    androidTestImplementation(libs.uiautomator)
}
