import org.jetbrains.compose.desktop.application.dsl.TargetFormat

plugins {
    alias(libs.plugins.kotlin.jvm)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.compose)
}

val appVersion = providers.gradleProperty("backwater.version").get()
val isWindows = System.getProperty("os.name").startsWith("Windows")

/** The library for the media keys of Windows. Without the C++ tools of Visual Studio the app is built without it. */
val mediaControls = tasks.register<Exec>("mediaControls") {
    val source = layout.projectDirectory.dir("windows")
    val result = layout.buildDirectory.dir("media-controls")
    inputs.dir(source)
    outputs.dir(result)
    onlyIf { isWindows }
    environment("JAVA_HOME", System.getProperty("java.home"))
    commandLine("cmd", "/c", source.file("build.cmd").asFile.path, result.get().asFile.path)
    // The build server has the tools, and a package without the library must not come from there.
    isIgnoreExitValue = System.getenv("CI") == null
}

/** What goes along with the app as files: the licenses of FFmpeg, and the library above. */
val appFiles = tasks.register<Sync>("appFiles") {
    from("files")
    from(mediaControls) { into("windows-x64") }
    into(layout.buildDirectory.dir("app-files"))
}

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
            appResourcesRootDir = layout.dir(appFiles.map { it.destinationDir })
            modules("java.instrument", "java.management", "jdk.accessibility", "jdk.crypto.ec", "jdk.security.auth", "jdk.unsupported")
            // Reads the certificates that Windows trusts.
            if (isWindows) modules("jdk.crypto.mscapi")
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

tasks.matching { it.name == "prepareAppResources" }.configureEach { dependsOn(appFiles) }

tasks.test {
    if (isWindows) {
        dependsOn(mediaControls)
        systemProperty("backwater.media", layout.buildDirectory.file("media-controls/backwater-media.dll").get().asFile.path)
        systemProperty("backwater.tools", rootProject.file("tools").path)
    }
}
