import org.jetbrains.compose.desktop.application.dsl.TargetFormat

plugins {
    alias(libs.plugins.kotlin.jvm)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.compose)
}

val appVersion = providers.gradleProperty("backwater.version").get()

dependencies {
    implementation(project(":shared"))
    runtimeOnly(project(":ffmpeg"))
    implementation(compose.desktop.currentOs)
    implementation(libs.coroutines.swing)
    implementation(libs.dbus.core)
    runtimeOnly(libs.dbus.transport)
    runtimeOnly(libs.slf4j.nop)
    testImplementation(kotlin("test"))
}

tasks.processResources {
    val version = appVersion
    inputs.property("version", version)
    filesMatching("app.properties") { expand("version" to version) }
}

compose.desktop {
    application {
        mainClass = "app.backwater.desktop.MainKt"
        jvmArgs += "-Xmx512m"

        nativeDistributions {
            targetFormats(TargetFormat.Deb, TargetFormat.Msi)
            packageName = "Backwater"
            packageVersion = appVersion
            description = "A quiet music player for Navidrome"
            licenseFile = rootProject.file("../LICENSE")
            // The licenses of FFmpeg go along as files.
            appResourcesRootDir = layout.projectDirectory.dir("files")
            modules("java.instrument", "java.management", "jdk.accessibility", "jdk.crypto.ec", "jdk.security.auth", "jdk.unsupported")
            linux {
                packageName = "backwater"
                debMaintainer = "Renzodef@users.noreply.github.com"
                menuGroup = "AudioVideo;Audio;Player"
                appCategory = "sound"
                shortcut = true
                iconFile = file("icons/backwater.png")
            }
            windows {
                menu = true
                menuGroup = "Backwater"
                shortcut = true
                perUserInstall = true
                // Tells the installer that a newer version replaces an older one. It must never change.
                upgradeUuid = "6f3c1c5e-6d0a-4c0b-9d5e-2f4b8e1a7c93"
                iconFile = file("icons/backwater.ico")
            }
        }
    }
}
