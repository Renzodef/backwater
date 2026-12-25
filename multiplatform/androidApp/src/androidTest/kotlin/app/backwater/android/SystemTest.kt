package app.backwater.android

import android.app.NotificationManager
import android.app.SearchManager
import android.app.job.JobScheduler
import android.appwidget.AppWidgetHost
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.media.MediaMetadata
import android.media.browse.MediaBrowser
import android.media.session.MediaController
import android.media.session.PlaybackState
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Bundle
import android.provider.MediaStore
import android.view.View
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.TextView
import androidx.media3.session.SessionToken
import androidx.media3.session.legacy.MediaBrowserCompat
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.uiautomator.By
import androidx.test.uiautomator.Until
import app.backwater.core.RepeatMode
import java.io.File
import java.util.concurrent.CompletableFuture
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.TimeUnit
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/** What a car, an assistant, the home screen and the download manager of Android do with the app. */
@RunWith(AndroidJUnit4::class)
class SystemTest : PhoneTest() {
    private interface Library {
        val root: String
        val token: android.media.session.MediaSession.Token
        fun subscribe(id: String, answer: CompletableFuture<List<MediaBrowser.MediaItem>>)
        fun unsubscribe(id: String)
        fun disconnect()
    }

    /** The classes of Android itself. */
    private inner class SystemLibrary(connected: CompletableFuture<Unit>) : Library {
        private val browser = onMain {
            MediaBrowser(
                context, ComponentName(context, PlaybackService::class.java),
                object : MediaBrowser.ConnectionCallback() {
                    override fun onConnected() {
                        connected.complete(Unit)
                    }

                    override fun onConnectionFailed() {
                        connected.completeExceptionally(IllegalStateException("No connection"))
                    }
                },
                null,
            ).also { it.connect() }
        }
        override val root get() = browser.root
        override val token get() = browser.sessionToken

        override fun subscribe(id: String, answer: CompletableFuture<List<MediaBrowser.MediaItem>>) = browser.subscribe(
            id,
            object : MediaBrowser.SubscriptionCallback() {
                override fun onChildrenLoaded(parentId: String, children: MutableList<MediaBrowser.MediaItem>) {
                    answer.complete(children)
                }

                override fun onError(parentId: String) {
                    answer.completeExceptionally(IllegalStateException("Nothing in $parentId"))
                }
            },
        )

        override fun unsubscribe(id: String) = browser.unsubscribe(id)
        override fun disconnect() = browser.disconnect()
    }

    /** The classes that apps bring along for old versions of Android. They say who is asking, which Android itself does only since version 9. */
    private inner class OlderLibrary(connected: CompletableFuture<Unit>) : Library {
        private val browser = onMain {
            MediaBrowserCompat(
                context, ComponentName(context, PlaybackService::class.java),
                object : MediaBrowserCompat.ConnectionCallback() {
                    override fun onConnected() {
                        connected.complete(Unit)
                    }

                    override fun onConnectionFailed() {
                        connected.completeExceptionally(IllegalStateException("No connection"))
                    }
                },
                null,
            ).also { it.connect() }
        }
        override val root get() = browser.root
        override val token get() = browser.sessionToken.token

        override fun subscribe(id: String, answer: CompletableFuture<List<MediaBrowser.MediaItem>>) = browser.subscribe(
            id, Bundle(),
            object : MediaBrowserCompat.SubscriptionCallback() {
                override fun onChildrenLoaded(parentId: String?, children: MutableList<MediaBrowserCompat.MediaItem>?) {
                    answer.complete(children.orEmpty().map { MediaBrowser.MediaItem(it.description.mediaDescription, it.flags) })
                }

                override fun onChildrenLoaded(parentId: String?, children: MutableList<MediaBrowserCompat.MediaItem>?, options: Bundle?) = onChildrenLoaded(parentId, children)

                override fun onError(parentId: String?) {
                    answer.completeExceptionally(IllegalStateException("Nothing in $parentId"))
                }

                override fun onError(parentId: String?, options: Bundle?) = onError(parentId)
            },
        )

        override fun unsubscribe(id: String) = browser.unsubscribe(id)
        override fun disconnect() = browser.disconnect()
    }

    /** Asks the app as Android Auto does. */
    private inner class Car(isOlder: Boolean = Build.VERSION.SDK_INT < 28) : AutoCloseable {
        private val connected = CompletableFuture<Unit>()
        private val browser = if (isOlder) OlderLibrary(connected) else SystemLibrary(connected)
        val controls: MediaController
        /** A car shows them for a moment. */
        val errors = CopyOnWriteArrayList<String>()

        init {
            connected.get(20, TimeUnit.SECONDS)
            controls = onMain { MediaController(context, browser.token) }
            onMain {
                controls.registerCallback(object : MediaController.Callback() {
                    override fun onPlaybackStateChanged(state: PlaybackState?) {
                        state?.errorMessage?.let { errors += it.toString() }
                    }
                })
            }
        }

        fun inside(id: String = browser.root): List<MediaBrowser.MediaItem> {
            val answer = CompletableFuture<List<MediaBrowser.MediaItem>>()
            onMain { browser.subscribe(id, answer) }
            return answer.get(20, TimeUnit.SECONDS).also { onMain { browser.unsubscribe(id) } }
        }

        val title: String? get() = controls.metadata?.getString(MediaMetadata.METADATA_KEY_TITLE)

        override fun close() = onMain { browser.disconnect() }
    }

    private fun List<MediaBrowser.MediaItem>.named(title: String) = first { it.description.title == title }
    private val List<MediaBrowser.MediaItem>.titles get() = map { it.description.title.toString() }

    private val queue: List<String> get() = app.model.player.queue.items.map { it.song.id }

    private fun untilPlaying(song: String, songs: List<String>? = null) = until("$song plays, with $songs") {
        val player = app.model.player
        player.isPlaying && player.isLoaded && player.currentSong?.id == song && (songs == null || queue == songs)
    }

    /** The songs are short, and the tests are slow. */
    private fun repeats() = onMain { app.model.player.setRepeat(RepeatMode.One) }

    @Test
    fun aCarFindsAndPlaysTheLibrary() {
        assumeTrue(Build.VERSION.SDK_INT >= 28)
        findsAndPlaysTheLibrary(isOlder = false)
    }

    @Test
    fun aCarWithOlderClassesFindsAndPlaysTheLibrary() = findsAndPlaysTheLibrary(isOlder = true)

    private fun findsAndPlaysTheLibrary(isOlder: Boolean) = signedIn {
        Car(isOlder).use { car ->
            val sections = car.inside()
            assertEquals(listOf("Albums", "Artists", "Playlists"), sections.titles)
            assertTrue(sections.all { it.isBrowsable && !it.isPlayable })

            val album = car.inside(sections[0].mediaId!!).single()
            assertEquals("Two Halves", album.description.title)
            assertEquals("Marea Bassa", album.description.subtitle)
            val cover = context.contentResolver.openInputStream(album.description.iconUri!!)!!.use(BitmapFactory::decodeStream)
            assertTrue(cover.width > 0)
            assertFalse("The address of the server is private", "127.0.0.1" in album.description.iconUri.toString())

            val songs = car.inside(album.mediaId!!)
            assertEquals(listOf("Shuffle", "First half", "Second half"), songs.titles)
            repeats()
            onMain { car.controls.transportControls.playFromMediaId(songs.named("Second half").mediaId, null) }
            untilPlaying("s2", listOf("s1", "s2"))
            until("the title in the car") { car.title == "Second half" && car.controls.playbackState?.state == PlaybackState.STATE_PLAYING }

            val artist = car.inside(sections[1].mediaId!!).single()
            assertEquals(listOf("Two Halves"), car.inside(artist.mediaId!!).titles)

            val playlists = car.inside(sections[2].mediaId!!)
            assertEquals(listOf("Favorites", "Per lavorare"), playlists.titles)
            assertEquals(listOf("First half"), car.inside(playlists[0].mediaId!!).titles)
            val heart = context.contentResolver.openInputStream(playlists[0].description.iconUri!!)!!.use(BitmapFactory::decodeStream)
            assertTrue(heart.width > 0)
            val list = car.inside(playlists[1].mediaId!!)
            onMain { car.controls.transportControls.playFromMediaId(list.named("First half").mediaId, null) }
            untilPlaying("s1", listOf("s2", "s1"))
            onMain { car.controls.transportControls.skipToPrevious() }
            untilPlaying("s2")
            onMain { car.controls.transportControls.pause() }
            until("the pause") { !app.model.player.isPlaying && car.controls.playbackState?.state == PlaybackState.STATE_PAUSED }
        }
    }

    @Test
    fun aCarSearches() = signedIn {
        val token = SessionToken(context, ComponentName(context, PlaybackService::class.java))
        val browser = androidx.media3.session.MediaBrowser.Builder(context, token).buildAsync().get(20, TimeUnit.SECONDS)
        try {
            assertEquals(0, onMain { browser.search("second half", null) }.get(20, TimeUnit.SECONDS).resultCode)
            val found = onMain { browser.getSearchResult("second half", 0, 50, null) }.get(20, TimeUnit.SECONDS).value!!
            assertEquals(listOf("Second half"), found.map { it.mediaMetadata.title.toString() })
            val all = onMain { browser.getSearchResult("marea", 0, 50, null) }.get(20, TimeUnit.SECONDS).value!!
            assertEquals(listOf("Marea Bassa", "Two Halves", "First half", "Second half"), all.map { it.mediaMetadata.title.toString() })
            repeats()
            onMain {
                browser.setMediaItem(found.single())
                browser.prepare()
                browser.play()
            }
            untilPlaying("s2")
        } finally {
            onMain { browser.release() }
        }
    }

    @Test
    fun anAssistantPlaysWhatSomeoneSays() = signedIn {
        Car().use { car ->
            repeats()
            onMain { car.controls.transportControls.playFromSearch("second half", null) }
            untilPlaying("s2")
            val details = Bundle().apply {
                putString(MediaStore.EXTRA_MEDIA_FOCUS, MediaStore.Audio.Albums.ENTRY_CONTENT_TYPE)
                putString(MediaStore.EXTRA_MEDIA_ALBUM, "Two Halves")
                putString(MediaStore.EXTRA_MEDIA_ARTIST, "Marea Bassa")
            }
            onMain { car.controls.transportControls.playFromSearch("two halves by marea bassa", details) }
            untilPlaying("s1", listOf("s1", "s2"))

            onMain { car.controls.transportControls.playFromSearch("something that nobody has", null) }
            until("the answer") { car.errors.distinct() == listOf("No results for “something that nobody has”") }
            untilPlaying("s1", listOf("s1", "s2"))

            // No name at all: the music goes on.
            onMain { app.model.player.pause() }
            onMain { car.controls.transportControls.playFromSearch("", null) }
            untilPlaying("s1", listOf("s1", "s2"))
        }
    }

    @Test
    fun anAssistantOpensTheAppWithARequest() = signedIn {
        fun ask(words: String) = context.startActivity(
            Intent(MediaStore.INTENT_ACTION_MEDIA_PLAY_FROM_SEARCH).setPackage(context.packageName).putExtra(SearchManager.QUERY, words).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        )
        repeats()
        device.pressHome()
        ask("per lavorare")
        untilPlaying("s2", listOf("s2", "s1"))
        assertTrue(device.wait(Until.hasObject(By.text("Second half")), 10_000))
        onMain { app.model.player.pause() }
        ask("something that nobody has")
        assertTrue(device.wait(Until.hasObject(By.textContains("No results for")), 10_000))
    }

    // Downloads

    private val manager = context.getSystemService(NotificationManager::class.java)
    private val note get() = manager.activeNotifications.firstOrNull { it.id == DownloadKeeper.NOTIFICATION }?.notification
    private val progress get() = note?.extras?.getInt("android.progress") ?: 0

    private fun allowNotifications() {
        if (Build.VERSION.SDK_INT >= 33) instrumentation.uiAutomation.grantRuntimePermission(context.packageName, "android.permission.POST_NOTIFICATIONS")
    }

    @Test
    fun downloadsGoOnBehindOtherAppsAndCanBeCancelled() = signedIn { server ->
        allowNotifications()
        server.songTime = 12_000
        val album = onMain { app.model.visibleAlbums.first() }
        onMain { app.model.download(album) }
        until("the notification") { progress > 5 }
        if (DownloadKeeper.hasTransfers) assertTrue(context.getSystemService(JobScheduler::class.java).getPendingJob(DownloadKeeper.TRANSFER)!!.isUserInitiated)
        device.pressHome()
        until("home") { !app.isVisible }
        device.openNotification()
        assertTrue(device.wait(Until.hasObject(By.text("Downloading")), 10_000))
        picture("download-notification")
        shell("cmd statusbar collapse")
        until("the album") { app.model.downloads.isDownloaded(album) }
        until("the end of the notification") { note == null }

        onMain { app.model.downloads.remove(album) }
        openTheApp()
        onMain { app.model.download(album) }
        until("the notification") { progress > 5 }
        note!!.actions.single().actionIntent.send()
        until("the end") { app.model.downloads.work == null && note == null }
        assertNull(onMain { app.model.downloads.file(app.model.library.starred.first()) })
    }

    private fun beforeAndroid14(test: () -> Unit) {
        DownloadKeeper.actsLikeAndroid13 = true
        try {
            test()
        } finally {
            DownloadKeeper.actsLikeAndroid13 = false
        }
    }

    @Test
    fun downloadsGoOnBeforeAndroid14() = beforeAndroid14 {
        signedIn { server ->
            allowNotifications()
            server.songTime = 8_000
            val album = onMain { app.model.visibleAlbums.first() }
            onMain { app.model.download(album) }
            until("the service") { DownloadService.isRunning && progress > 5 }
            device.pressHome()
            until("the album") { app.model.downloads.isDownloaded(album) }
            until("the end") { !DownloadService.isRunning && note == null }
        }
    }

    @Test
    fun downloadsUseMobileDataOnlyWhenTheyMayBeforeAndroid14() = beforeAndroid14(::downloadsUseMobileDataOnlyWhenTheyMay)

    @Test
    fun downloadsWaitForTheNetwork() = signedIn { server ->
        assumeTrue(DownloadKeeper.hasTransfers)
        allowNotifications()
        server.songTime = 25_000
        val album = onMain { app.model.visibleAlbums.first() }
        onMain { app.model.download(album) }
        until("the notification") { progress > 5 }
        try {
            shell("svc wifi disable")
            shell("svc data disable")
            until("the transfer stops") { note == null }
            assertNotNull(context.getSystemService(JobScheduler::class.java).getPendingJob(DownloadKeeper.TRANSFER))
        } finally {
            shell("svc wifi enable")
            shell("svc data enable")
        }
        until("the transfer goes on", 90) { note != null || app.model.downloads.isDownloaded(album) }
        until("the album", 60) { app.model.downloads.isDownloaded(album) }
    }

    private fun hasMobileData(): Boolean {
        val networks = context.getSystemService(ConnectivityManager::class.java)
        repeat(60) {
            if (networks.getNetworkCapabilities(networks.activeNetwork)?.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) == true) return true
            Thread.sleep(500)
        }
        return false
    }

    @Test
    fun downloadsUseMobileDataOnlyWhenTheyMay() = signedIn { server ->
        allowNotifications()
        server.songTime = 15_000
        val album = onMain { app.model.visibleAlbums.first() }
        onMain { app.model.download(album) }
        until("the notification") { progress > 5 }
        try {
            shell("svc wifi disable")
            // Not every emulator has a second network to change to.
            assumeTrue(hasMobileData())
            until("mobile data") { app.model.isWaitingForWifi }
            until("the pause") { !app.model.downloads.isMoving && note == null }
            // Long enough for a transfer that ignores the setting.
            Thread.sleep(5_000)
            assertFalse(onMain { app.model.downloads.isMoving })
            onMain { app.model.change { it.copy(downloadsOnMobile = true) } }
            until("the transfer goes on") { app.model.downloads.isMoving && note != null }
            until("the album", 60) { app.model.downloads.isDownloaded(album) }
        } finally {
            shell("svc wifi enable")
            onMain { app.model.change { it.copy(downloadsOnMobile = false) } }
        }
    }

    // The home screen

    private fun View.all(): Sequence<View> = sequenceOf(this) + ((this as? android.view.ViewGroup)?.let { group -> (0 until group.childCount).asSequence().flatMap { group.getChildAt(it).all() } } ?: emptySequence())

    @Test
    fun theWidgetShowsAndStartsTheMusic() = signedIn {
        shell("appwidget grantbind --package ${context.packageName} --user 0")
        val host = AppWidgetHost(context, 7)
        val widgets = AppWidgetManager.getInstance(context)
        val id = host.allocateAppWidgetId()
        try {
            assertTrue(widgets.bindAppWidgetIdIfAllowed(id, ComponentName(context, NowPlayingWidget::class.java)))
            val info = widgets.getAppWidgetInfo(id)
            assertEquals("Now playing", info.loadLabel(context.packageManager))
            val frame = onMain { FrameLayout(context).also { frame -> frame.addView(host.createView(context, id, info)) } }
            onMain { host.startListening() }
            val density = context.resources.displayMetrics.density

            fun show(width: Int, height: Int): Bitmap = onMain {
                val view = frame.getChildAt(0) as android.appwidget.AppWidgetHostView
                view.setPadding(0, 0, 0, 0)
                if (Build.VERSION.SDK_INT >= 31) view.updateAppWidgetSize(Bundle(), listOf(android.util.SizeF(width.toFloat(), height.toFloat())))
                else @Suppress("DEPRECATION") view.updateAppWidgetSize(null, width, height, width, height)
                fun pixels(size: Int) = View.MeasureSpec.makeMeasureSpec((size * density).toInt(), View.MeasureSpec.EXACTLY)
                frame.measure(pixels(width), pixels(height))
                frame.layout(0, 0, frame.measuredWidth, frame.measuredHeight)
                Bitmap.createBitmap(frame.width, frame.height, Bitmap.Config.ARGB_8888).also { frame.draw(Canvas(it)) }
            }

            fun keep(name: String, width: Int, height: Int) {
                show(width, height)
                // Before Android 12 the app draws the widget again for another size.
                Thread.sleep(if (Build.VERSION.SDK_INT >= 31) 600 else 2_000)
                File(context.getExternalFilesDir(null), "$name.png").outputStream().use { show(width, height).compress(Bitmap.CompressFormat.PNG, 100, it) }
            }

            fun texts() = frame.all().filterIsInstance<TextView>().filter { it.visibility == View.VISIBLE }.map { it.text.toString() }.toList()
            fun button(name: String) = frame.all().filterIsInstance<ImageButton>().firstOrNull { it.contentDescription == name && it.visibility == View.VISIBLE }

            show(160, 160)
            until("the name of the app") { "Backwater" in texts() }
            keep("widget-empty-small", 160, 160)
            keep("widget-empty-medium", 330, 160)

            repeats()
            onMain { app.model.play(app.model.visibleAlbums.first()) }
            untilPlaying("s1")
            until("the song") { texts() == listOf("First half", "Marea Bassa") && button("Pause") != null }
            keep("widget-small", 160, 160)
            until("room for one button") { button("Next") == null }
            keep("widget-low", 280, 110)
            keep("widget-medium", 330, 160)
            until("two buttons") { button("Next") != null }
            onMain { button("Next")!!.performClick() }
            untilPlaying("s2")
            until("the next song") { "Second half" in texts() }
            onMain { button("Pause")!!.performClick() }
            until("the pause") { !app.model.player.isPlaying && button("Play") != null }
            onMain { button("Play")!!.performClick() }
            untilPlaying("s2")
        } finally {
            onMain { host.stopListening() }
            host.deleteAppWidgetId(id)
        }
    }
}
