package app.backwater

import androidx.compose.ui.ImageComposeScene
import androidx.compose.ui.graphics.toComposeImageBitmap
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.unit.Density
import app.backwater.app.AppModel
import app.backwater.app.CoverSize
import app.backwater.app.DemoLibrary
import app.backwater.app.DesktopPlatform
import app.backwater.app.Platform
import app.backwater.app.ThemeChoice
import app.backwater.audio.AudioEngine
import app.backwater.audio.Equalizer
import app.backwater.audio.SilentEngine
import app.backwater.core.AlbumSortKey
import app.backwater.core.ArtistSortKey
import app.backwater.core.LibraryKind
import app.backwater.core.ListenCounts
import app.backwater.core.SortChoice
import app.backwater.ui.BackwaterApp
import app.backwater.ui.PlayerPanel
import app.backwater.ui.Question
import app.backwater.ui.Router
import app.backwater.ui.SettingsPage
import java.io.File
import java.nio.file.Files
import java.util.Locale
import kotlin.test.Test
import kotlin.test.assertTrue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import org.jetbrains.skiko.MainUIDispatcher

/**
 * Draws every screen with an invented library, without a window. The pictures are in build/screens.
 * It draws on the thread of the user interface like the app, because timers of Compose run there and change the same lists.
 */
class ScreensTest {
    private class TestPlatform(base: DesktopPlatform, private val scope: CoroutineScope, override val isPhone: Boolean) : Platform by base {
        override fun makeEngine(): AudioEngine = SilentEngine(scope)
    }

    private class Shape(val name: String, val width: Int, val height: Int, val density: Float, val isPhone: Boolean)

    private val phone = Shape("phone", 390, 844, 2f, true)
    private val desktop = Shape("desktop", 1240, 800, 1.5f, false)

    private fun draw(name: String, shape: Shape, theme: ThemeChoice = ThemeChoice.Light, language: String = "en", frames: Int = 50, isSignedIn: Boolean = true, scrollTo: Int = 0, set: AppModel.(Router) -> Unit = {}) = runBlocking(MainUIDispatcher) {
        val before = Locale.getDefault()
        Locale.setDefault(Locale.forLanguageTag(language))
        val folder = Files.createTempDirectory("screens").toFile()
        val job = Job(coroutineContext[Job])
        val scope = CoroutineScope(coroutineContext + job)
        try {
            val model = AppModel(TestPlatform(DesktopPlatform("1.0.0", scope, File(folder, "data"), File(folder, "cache")), scope, shape.isPhone), scope, isDemo = true)
            val router = Router(model)
            if (isSignedIn) DemoLibrary.fill(model) else model.showSignIn()
            model.change { it.copy(theme = theme) }
            model.set(router)
            val density = shape.density
            val scene = ImageComposeScene((shape.width * density).toInt(), (shape.height * density).toInt(), Density(density), coroutineContext + job) { BackwaterApp(model, router) }
            try {
                var image = scene.render(0)
                for (frame in 1..frames) {
                    delay(12)
                    image.close()
                    // The list has to be there first.
                    if (frame == frames / 2 && scrollTo > 0) router.library.requestScrollToItem(scrollTo)
                    image = scene.render(frame * 33_000_000L)
                }
                val file = File("build/screens/$name.png")
                file.parentFile.mkdirs()
                file.writeBytes(image.encodeToData()!!.bytes)
                val pixels = image.toComposeImageBitmap().toPixelMap()
                val colors = (0 until pixels.width * pixels.height step 37).map { pixels[it % pixels.width, it / pixels.width] }.toSet()
                assertTrue(colors.size > 8, "$name is empty")
            } finally {
                scene.close()
            }
        } finally {
            job.cancel()
            scope.cancel()
            folder.deleteRecursively()
            Locale.setDefault(before)
        }
    }

    @Test
    fun library() {
        draw("home-phone", phone)
        draw("home-phone-dark-it", phone, ThemeChoice.Dark, "it")
        draw("home-desktop", desktop)
        draw("home-desktop-dark", desktop, ThemeChoice.Dark)
        draw("artists-phone", phone) { change { it.copy(libraryKind = LibraryKind.Artists) } }
        draw("playlists-phone", phone, language = "it") { change { it.copy(libraryKind = LibraryKind.Playlists) } }
        draw("list-desktop", desktop) { change { it.copy(coverSize = CoverSize.List) } }
        draw("scale-phone", phone, scrollTo = 24)
        draw("scale-letters-phone-dark", phone, ThemeChoice.Dark, scrollTo = 24) { change { it.copy(albumOrder = SortChoice(AlbumSortKey.Title, true)) } }
        draw("scale-years-phone", phone, scrollTo = 24) { change { it.copy(albumOrder = SortChoice(AlbumSortKey.Year, false)) } }
        draw("scale-years-desktop", desktop, ThemeChoice.Dark, scrollTo = 10) { change { it.copy(albumOrder = SortChoice(AlbumSortKey.Year, false)) } }
        draw("artists-by-date-phone", phone) { change { it.copy(libraryKind = LibraryKind.Artists, artistOrder = SortChoice(ArtistSortKey.DateAdded, false)) } }
        draw("scale-desktop", desktop, scrollTo = 10)
        draw("wall-phone", phone) { change { it.copy(coverSize = CoverSize.Wall) } }
    }

    @Test
    fun pages() {
        draw("album-phone", phone) { it.open(library.albums.first()) }
        draw("album-desktop", desktop, ThemeChoice.Dark) { it.open(library.albums.first()) }
        draw("artist-phone", phone, ThemeChoice.Dark, "it") { it.open(library.artists.first()) }
        draw("artist-desktop", desktop) { it.open(library.artists.first()) }
        draw("playlist-phone", phone, language = "it") { it.open(library.playlists.first()) }
        draw("favorites-desktop", desktop) { it.open(favorites) }
        draw("search-phone", phone) { it.search("ti") }
        draw("search-desktop", desktop, ThemeChoice.Dark) { it.search("ha") }
    }

    @Test
    fun stars() {
        fun AppModel.show(router: Router, seed: ListenCounts? = null) {
            change { it.copy(showsPopularSongs = true) }
            val album = library.albums.first()
            seed?.let { library.seed("listens.${album.id}", it) }
            router.open(album)
        }
        draw("stars-phone", phone, language = "it") { show(it) }
        draw("stars-desktop", desktop, ThemeChoice.Dark) { show(it) }
        draw("stars-few-phone", phone, language = "it") { show(it, ListenCounts.now(DemoLibrary.songs(library.albums.first()).associate { song -> song.musicBrainzId!! to 3 })) }
        draw("stars-none-desktop", desktop) { show(it, ListenCounts.now(DemoLibrary.songs(library.albums.first()).associate { song -> song.musicBrainzId!! to 0 } + ListenCounts.nothing().listens)) }
    }

    @Test
    fun player() {
        draw("player-phone", phone) { it.openPlayer() }
        draw("lyrics-phone", phone, language = "it") { it.openPlayer(PlayerPanel.Lyrics); it.isAligning = true }
        draw("queue-phone", phone) { it.openPlayer(PlayerPanel.Queue) }
        draw("player-desktop", desktop) { it.openPlayer() }
    }

    @Test
    fun settings() {
        draw("settings-phone", phone, language = "it") { it.openSettings() }
        draw("settings-desktop", desktop) { it.openSettings() }
        draw("settings-whole", Shape("phone", 390, 1560, 2f, true), language = "it") { it.openSettings() }
        draw("equalizer-phone", phone, ThemeChoice.Dark) { it.openSettings(); setEqualizer(Equalizer(preset = Equalizer.Preset.MoreBass).choosing(Equalizer.Preset.Custom)) }
        draw("equalizer-desktop", desktop) { it.openSettings(); setEqualizer(Equalizer(preset = Equalizer.Preset.Voice).choosing(Equalizer.Preset.Custom)) }
        for (page in listOf(SettingsPage.Server, SettingsPage.Licenses)) {
            draw("settings-${page.name.lowercase()}", phone, language = "it") { it.openSettings(SettingsPage.Main, page) }
        }
        draw("question-phone", phone) { it.question = Question.NewPlaylist(emptyList()) }
        draw("signin-phone", phone, isSignedIn = false)
        draw("signin-desktop", desktop, ThemeChoice.Dark, "it", isSignedIn = false)
    }
}
