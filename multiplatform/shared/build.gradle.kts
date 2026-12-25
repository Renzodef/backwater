import org.jetbrains.kotlin.gradle.ExperimentalKotlinGradlePluginApi
import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    alias(libs.plugins.kotlin.multiplatform)
    alias(libs.plugins.android.library)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.kotlin.serialization)
    alias(libs.plugins.compose)
}

kotlin {
    android {
        namespace = "app.backwater.shared"
        compileSdk = libs.versions.android.compile.get().toInt()
        minSdk = libs.versions.android.min.get().toInt()
        compilerOptions { jvmTarget = JvmTarget.JVM_17 }
        androidResources { enable = true }
        withHostTest {}
    }
    jvm("desktop") {
        compilerOptions { jvmTarget = JvmTarget.JVM_17 }
    }

    sourceSets {
        commonMain.dependencies {
            api(libs.compose.runtime)
            api(libs.compose.foundation)
            api(libs.compose.material3)
            api(libs.compose.ui)
            implementation(libs.compose.resources)
            api(libs.coroutines.core)
            implementation(libs.serialization.json)
            implementation(libs.datetime)
            api(libs.okio)
        }
        commonTest.dependencies {
            implementation(kotlin("test"))
            implementation(libs.coroutines.test)
        }
        // What Android and the desktop have in common because both run on a JVM.
        val jvmShared = create("jvmShared") {
            dependsOn(commonMain.get())
            dependencies { implementation(libs.okhttp) }
        }
        androidMain {
            dependsOn(jvmShared)
            dependencies {
                api(libs.media3.exoplayer)
                api(libs.media3.session)
                implementation(libs.coroutines.android)
                implementation(libs.core.ktx)
            }
        }
        getByName("desktopMain") {
            dependsOn(jvmShared)
            dependencies {
                implementation(libs.javacpp)
                implementation(libs.ffmpeg)
                implementation(libs.coroutines.swing)
            }
        }
        getByName("desktopTest") {
            kotlin.srcDir("src/testServer/kotlin")
            dependencies {
                runtimeOnly(project(":ffmpeg"))
                // Draws the screens into pictures, without a window.
                implementation(compose.desktop.currentOs)
                implementation(libs.compose.test)
            }
        }
    }
}

compose.resources {
    packageOfResClass = "app.backwater.resources"
}
