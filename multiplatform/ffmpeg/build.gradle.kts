import org.gradle.kotlin.dsl.support.serviceOf

plugins { `java-library` }

/** The computer this build is for. Every system builds its own package. */
val platform: String = run {
    val system = System.getProperty("os.name").lowercase()
    val isArm = System.getProperty("os.arch") in setOf("aarch64", "arm64")
    when {
        system.startsWith("mac") -> if (isArm) "macosx-arm64" else "macosx-x86_64"
        system.startsWith("windows") -> if (isArm) "windows-arm64" else "windows-x86_64"
        else -> if (isArm) "linux-arm64" else "linux-x86_64"
    }
}

val natives = configurations.create("natives") { isTransitive = false }

dependencies {
    natives("org.bytedeco:ffmpeg:${libs.versions.ffmpeg.get()}:$platform")
    natives("org.bytedeco:javacpp:${libs.versions.javacpp.get()}:$platform")
}

// Only the four libraries that read and decode music. Video filters, cameras and the command line tools stay out.
tasks.jar {
    archiveClassifier = platform
    val archives: FileCollection = natives
    val open = serviceOf<ArchiveOperations>()
    from(provider { archives.map(open::zipTree) }) {
        include("org/bytedeco/*/$platform/*")
        exclude("**/*avdevice*", "**/*avfilter*", "**/*swscale*", "**/ffmpeg", "**/ffprobe", "**/*.exe", "**/*.lib", "**/*.a")
    }
}
