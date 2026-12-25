package app.backwater.android

import androidx.media3.session.MediaBrowser
import androidx.media3.session.SessionToken
import android.content.ComponentName
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import app.backwater.core.RepeatMode
import java.util.concurrent.TimeUnit
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/** Two parts with a new start of the app in between. tools/try-closed-app.sh runs them, and more tests from outside. */
@RunWith(AndroidJUnit4::class)
class ClosedAppTest : PhoneTest() {
    private fun assumePart(name: String) = assumeTrue(InstrumentationRegistry.getArguments().getString("part") == name)

    /** Leaves an account, the album on the device and a queue that has come to its second song. The server is gone afterwards. */
    @Test
    fun leavesSomethingBehind() {
        assumePart("before")
        newServer().use { server ->
            openTheApp()
            signIn(server)
            val album = onMain { app.model.visibleAlbums.first() }
            onMain { app.model.download(album) }
            until("the album") { app.model.downloads.isDownloaded(album) }
            onMain {
                app.model.play(album)
                app.model.player.setRepeat(RepeatMode.All)
            }
            until("the second song") { app.model.player.currentSong?.id == "s2" && app.model.player.position > 0.5 }
            onMain { app.model.player.pause() }
            // The queue and the list of downloads are written a moment later.
            Thread.sleep(3_000)
        }
    }

    /** A car connects first, without a screen of the app and without the server. */
    @Test
    fun aCarFindsTheDownloadsWithoutTheApp() {
        assumePart("after")
        val browser = MediaBrowser.Builder(context, SessionToken(context, ComponentName(context, PlaybackService::class.java))).buildAsync().get(20, TimeUnit.SECONDS)
        fun inside(id: String) = onMain { browser.getChildren(id, 0, 100, null) }.get(30, TimeUnit.SECONDS).value!!.map { it.mediaId to it.mediaMetadata.title.toString() }
        assertEquals(listOf("Albums", "Artists", "Playlists"), inside(onMain { browser.getLibraryRoot(null) }.get(20, TimeUnit.SECONDS).value!!.mediaId).map { it.second })
        val (album, title) = inside("albums").single()
        assertEquals("Two Halves", title)
        assertEquals(listOf("Shuffle", "First half", "Second half"), inside(album).map { it.second })
        assertFalse(app.isVisible)

        // The queue of the last time, at the place where it stopped.
        onMain { browser.play() }
        until("the music") { app.model.player.isPlaying && app.model.player.isLoaded && app.model.player.currentSong?.id == "s2" }
        assertEquals(listOf("s1", "s2"), onMain { app.model.player.queue.items.map { it.song.id } })
        onMain { browser.release() }
    }
}
