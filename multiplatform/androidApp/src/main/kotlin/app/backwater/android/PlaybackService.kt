@file:androidx.annotation.OptIn(UnstableApi::class)

package app.backwater.android

import android.app.Notification
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Bundle
import androidx.annotation.DrawableRes
import androidx.compose.runtime.snapshotFlow
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.Player as SystemPlayer
import androidx.media3.common.util.BitmapLoader
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.CacheBitmapLoader
import androidx.media3.session.DefaultMediaNotificationProvider
import androidx.media3.session.LibraryResult
import androidx.media3.session.MediaConstants
import androidx.media3.session.MediaLibraryService
import androidx.media3.session.MediaSession
import androidx.media3.session.SessionError
import app.backwater.app.CoverDetail
import app.backwater.app.Phase
import app.backwater.app.SpokenMatch
import app.backwater.app.find
import app.backwater.app.isReadyForRequest
import app.backwater.app.play
import app.backwater.ui.Answers
import app.backwater.ui.LibraryFolders
import com.google.common.collect.ImmutableList
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import com.google.common.util.concurrent.SettableFuture
import java.io.IOException
import kotlin.coroutines.cancellation.CancellationException
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Keeps the music going without a screen, with the controls in the notification and on the lock screen.
 * A car and an assistant find the library here, also when the app has not been opened.
 */
class PlaybackService : MediaLibraryService() {
    private val app get() = application as BackwaterApplication
    private var session: MediaLibrarySession? = null
    private var watch: Job? = null
    private val cars = mutableSetOf<MediaSession.ControllerInfo>()

    override fun onCreate() {
        super.onCreate()
        app.start()
        // The invented library has no sound that could be controlled.
        if (app.isDemo) return
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        session = MediaLibrarySession.Builder(this, app.controls, Library()).setSessionActivity(open).setBitmapLoader(CacheBitmapLoader(Covers())).build()
        setMediaNotificationProvider(DefaultMediaNotificationProvider.Builder(this).build().apply { setSmallIcon(R.drawable.ic_notification) })
        watch = app.scope.launch {
            launch { snapshotFlow { app.model.run { listOf(phase, visibleAlbums, visibleArtists, visiblePlaylists, preferences.albumOrder, preferences.artistOrder) } }.drop(1).collectLatest { tellChange() } }
            snapshotFlow { app.model.player.notice }.collect { notice -> if (notice != null) tell(SessionError(SessionError.ERROR_IO, Answers.about(notice))) }
        }
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaLibrarySession? = session

    override fun onDestroy() {
        watch?.cancel()
        hold?.cancel()
        for (car in cars) app.setInUse(car, false)
        session?.release()
        session = null
        super.onDestroy()
    }

    // Starting without the app

    /** A button outside the app has started this service, which has to show itself before the music is there. */
    private var hold: Job? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            Intent.ACTION_MEDIA_BUTTON -> hold()
            PLAY_OR_PAUSE, NEXT -> {
                hold()
                app.scope.launch { app.press(intent.action == NEXT) }
            }
        }
        return super.onStartCommand(intent, flags, startId)
    }

    private fun hold() {
        if (isPlaybackOngoing) return
        val notification: Notification = NotificationCompat.Builder(this, WAITING).setSmallIcon(R.drawable.ic_notification).setContentTitle("Backwater").setSilent(true).build()
        try {
            app.makeChannels()
            ServiceCompat.startForeground(this, DefaultMediaNotificationProvider.DEFAULT_NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
        } catch (_: IllegalStateException) {
            // The system did not start this service in the foreground, so it does not expect a notification either.
            return
        }
        hold?.cancel()
        hold = app.scope.launch {
            delay(HOLD)
            hold = null
            // Nothing has come of it.
            if (!isPlaybackOngoing) {
                ServiceCompat.stopForeground(this@PlaybackService, ServiceCompat.STOP_FOREGROUND_REMOVE)
                stopSelf()
            }
        }
    }

    override fun onUpdateNotification(session: MediaSession, startInForegroundRequired: Boolean) {
        if (hold != null && !startInForegroundRequired) return
        hold?.cancel()
        hold = null
        super.onUpdateNotification(session, startInForegroundRequired)
    }

    // The library

    private suspend fun tellChange() {
        // A sync changes several lists, one after the other.
        delay(500.milliseconds)
        val session = session ?: return
        if (app.model.phase == Phase.Ready) session.clearReplicatedLibraryError()
        for (id in listOf(LibraryFolders.ROOT) + LibraryFolders.sections) session.notifyChildrenChanged(id, app.folders.entries(id)?.size ?: 0, null)
    }

    /** The session shows a message for an instant only, and the system leaves out what is over too soon. */
    private fun tell(problem: SessionError) = app.scope.launch {
        repeat(3) {
            session?.sendError(problem)
            delay(200.milliseconds)
        }
    }

    private fun <Value> answer(find: suspend () -> Value): ListenableFuture<Value> {
        val answer = SettableFuture.create<Value>()
        app.scope.launch {
            try {
                answer.set(find())
            } catch (error: CancellationException) {
                answer.cancel(false)
                throw error
            } catch (error: Exception) {
                answer.setException(error)
            }
        }
        return answer
    }

    private fun icon(@DrawableRes id: Int): Uri = Uri.parse("android.resource://$packageName/$id")

    private fun item(entry: LibraryFolders.Entry): MediaItem {
        val style = Bundle().apply {
            putInt(MediaConstants.EXTRAS_KEY_CONTENT_STYLE_BROWSABLE, if (entry.showsCovers) MediaConstants.EXTRAS_VALUE_CONTENT_STYLE_GRID_ITEM else MediaConstants.EXTRAS_VALUE_CONTENT_STYLE_LIST_ITEM)
            putInt(MediaConstants.EXTRAS_KEY_CONTENT_STYLE_PLAYABLE, MediaConstants.EXTRAS_VALUE_CONTENT_STYLE_LIST_ITEM)
            entry.heading?.let { putString(MediaConstants.EXTRAS_KEY_CONTENT_STYLE_GROUP_TITLE, it) }
        }
        val picture = when (entry.kind) {
            LibraryFolders.Kind.Section -> when (entry.id) {
                LibraryFolders.ALBUMS -> icon(R.drawable.ic_albums)
                LibraryFolders.ARTISTS -> icon(R.drawable.ic_artists)
                LibraryFolders.PLAYLISTS -> icon(R.drawable.ic_playlists)
                else -> null
            }
            LibraryFolders.Kind.Mix -> icon(R.drawable.ic_shuffle)
            else -> entry.cover?.let { CoverProvider.address(this, it) }
        }
        val type = when (entry.kind) {
            LibraryFolders.Kind.Section, LibraryFolders.Kind.Part -> MediaMetadata.MEDIA_TYPE_FOLDER_MIXED
            LibraryFolders.Kind.Album -> MediaMetadata.MEDIA_TYPE_ALBUM
            LibraryFolders.Kind.Artist -> MediaMetadata.MEDIA_TYPE_ARTIST
            LibraryFolders.Kind.Playlist, LibraryFolders.Kind.Mix -> MediaMetadata.MEDIA_TYPE_PLAYLIST
            LibraryFolders.Kind.Song -> MediaMetadata.MEDIA_TYPE_MUSIC
        }
        val metadata = MediaMetadata.Builder().setTitle(entry.title).setSubtitle(entry.subtitle.ifEmpty { null }).setArtworkUri(picture)
            .setIsPlayable(entry.isPlayable).setIsBrowsable(!entry.isPlayable).setMediaType(type).setExtras(style).build()
        return MediaItem.Builder().setMediaId(entry.id).setMediaMetadata(metadata).build()
    }

    private inner class Library : MediaLibrarySession.Callback {
        /** The answer to a question that comes in pages. */
        private var last: Pair<String, List<LibraryFolders.Entry>>? = null

        private fun isCar(controller: MediaSession.ControllerInfo) = controller.packageName in CARS || session?.run { isAutoCompanionController(controller) || isAutomotiveController(controller) } == true

        /** The names in the library are private, so only the system, cars and assistants see them. Any program can press pause. */
        override fun onConnect(session: MediaSession, controller: MediaSession.ControllerInfo): MediaSession.ConnectionResult {
            val isKnown = controller.packageName == packageName || controller.packageName in CARS || controller.packageName in ASSISTANTS
            // Anyone can claim a name, so it only counts when Android has checked it.
            val hasLibrary = controller.isTrusted || isKnown && controller.isPackageNameVerified
            if (hasLibrary && controller.packageName != packageName) CoverProvider.open(this@PlaybackService, controller.packageName)
            val commands = SystemPlayer.Commands.Builder().addAllCommands().remove(SystemPlayer.COMMAND_CHANGE_MEDIA_ITEMS)
            if (!hasLibrary && !isKnown) commands.remove(SystemPlayer.COMMAND_SET_MEDIA_ITEM)
            return MediaSession.ConnectionResult.AcceptedResultBuilder()
                .setAvailableSessionCommands(if (hasLibrary) MediaSession.ConnectionResult.DEFAULT_SESSION_AND_LIBRARY_COMMANDS else MediaSession.ConnectionResult.DEFAULT_SESSION_COMMANDS)
                .setAvailablePlayerCommands(commands.build())
                .build()
        }

        override fun onPostConnect(session: MediaSession, controller: MediaSession.ControllerInfo) {
            // While a car is connected the library stays up to date, as if the app was on the screen.
            if (isCar(controller) && cars.add(controller)) app.setInUse(controller, true)
        }

        override fun onDisconnected(session: MediaSession, controller: MediaSession.ControllerInfo) {
            if (cars.remove(controller)) app.setInUse(controller, false)
        }

        private suspend fun <Value : Any> result(value: suspend () -> LibraryResult<Value>?): LibraryResult<Value> =
            if (app.model.isReadyForRequest()) value() ?: LibraryResult.ofError(SessionError.ERROR_BAD_VALUE)
            else LibraryResult.ofError(SessionError(SessionError.ERROR_SESSION_AUTHENTICATION_EXPIRED, Answers.notSignedIn()))

        /** The first level is always there. What is wrong shows when it is opened. */
        override fun onGetLibraryRoot(session: MediaLibrarySession, browser: MediaSession.ControllerInfo, params: LibraryParams?) = Futures.immediateFuture(
            LibraryResult.ofItem(item(LibraryFolders.Entry(LibraryFolders.ROOT, LibraryFolders.Kind.Section, "Backwater")), params),
        )

        override fun onGetItem(session: MediaLibrarySession, browser: MediaSession.ControllerInfo, mediaId: String): ListenableFuture<LibraryResult<MediaItem>> =
            if (mediaId == LibraryFolders.ROOT) onGetLibraryRoot(session, browser, null)
            else answer { result { app.folders.entry(mediaId)?.let { LibraryResult.ofItem(item(it), null) } } }

        private suspend fun page(key: String, page: Int, size: Int, find: suspend () -> List<LibraryFolders.Entry>?): LibraryResult<ImmutableList<MediaItem>>? {
            val entries = last?.takeIf { page > 0 && it.first == key }?.second ?: find() ?: return null
            last = key to entries
            val from = page.toLong() * size
            return LibraryResult.ofItemList(entries.drop(from.coerceAtMost(entries.size.toLong()).toInt()).take(size).map(::item), null)
        }

        override fun onGetChildren(session: MediaLibrarySession, browser: MediaSession.ControllerInfo, parentId: String, page: Int, pageSize: Int, params: LibraryParams?) =
            answer { result { page(parentId, page, pageSize) { app.folders.entries(parentId) } } }

        override fun onSearch(session: MediaLibrarySession, browser: MediaSession.ControllerInfo, query: String, params: LibraryParams?): ListenableFuture<LibraryResult<Void>> = answer {
            result {
                val found = app.folders.search(query)
                last = SEARCH + query to found
                session.notifySearchResultChanged(browser, query, found.size, params)
                LibraryResult.ofVoid()
            }
        }

        override fun onGetSearchResult(session: MediaLibrarySession, browser: MediaSession.ControllerInfo, query: String, page: Int, pageSize: Int, params: LibraryParams?) = answer {
            result {
                val key = SEARCH + query
                page(key, page, pageSize) { last?.takeIf { it.first == key }?.second ?: app.folders.search(query) }
            }
        }

        // Playing

        /** Something was picked from the folders, or asked for with the voice. */
        override fun onSetMediaItems(
            mediaSession: MediaSession, controller: MediaSession.ControllerInfo, mediaItems: List<MediaItem>, startIndex: Int, startPositionMs: Long,
        ): ListenableFuture<MediaSession.MediaItemsWithStartPosition> = answer {
            val item = mediaItems.getOrNull(startIndex.coerceAtLeast(0)) ?: throw UnsupportedOperationException()
            val words = item.requestMetadata.searchQuery
            val problem = when {
                !app.model.isReadyForRequest() -> Answers.notSignedIn()
                words == null && item.mediaId.isNotEmpty() -> if (app.folders.play(item.mediaId, starts = false)) null else Answers.nothingToPlay()
                else -> {
                    val match = app.model.find(spokenRequest(words, item.requestMetadata.extras))
                    if (match == null) Answers.nothingFound(words.orEmpty()) else if (app.model.play(match, starts = false)) null else Answers.nothingToPlay()
                }
            }
            if (problem != null) {
                tell(SessionError(SessionError.ERROR_BAD_VALUE, problem))
                throw UnsupportedOperationException(problem)
            }
            queue()
        }

        /** The play button while nothing is there: the queue of the last time, or else the favorites. */
        override fun onPlaybackResumption(mediaSession: MediaSession, controller: MediaSession.ControllerInfo, isForPlayback: Boolean): ListenableFuture<MediaSession.MediaItemsWithStartPosition> = answer {
            if (!app.model.isReadyForRequest()) throw UnsupportedOperationException("Nobody is signed in")
            if (app.model.player.queue.isEmpty && (!isForPlayback || !app.model.play(SpokenMatch.Anything, starts = false))) throw UnsupportedOperationException("There is no music")
            queue()
        }

        private fun queue() = MediaSession.MediaItemsWithStartPosition(app.controls.items, app.controls.index, (app.model.player.position * 1000).toLong())
    }

    /** The covers that the app has already, instead of asking the server again. */
    private inner class Covers : BitmapLoader {
        override fun supportsMimeType(mimeType: String) = mimeType.startsWith("image/")

        override fun decodeBitmap(data: ByteArray): ListenableFuture<Bitmap> =
            BitmapFactory.decodeByteArray(data, 0, data.size)?.let { Futures.immediateFuture(it) } ?: Futures.immediateFailedFuture(IOException("Not a picture"))

        override fun loadBitmap(uri: Uri): ListenableFuture<Bitmap> = answer {
            val file = uri.lastPathSegment?.let { app.model.covers.file(it, CoverDetail.Medium) }
            file?.let { withContext(Dispatchers.IO) { BitmapFactory.decodeFile(it.toString()) } } ?: throw IOException("There is no cover")
        }
    }

    companion object {
        const val PLAY_OR_PAUSE = "app.backwater.PLAY_OR_PAUSE"
        const val NEXT = "app.backwater.NEXT"
        /** The channel of the notification that shows while the first song is on its way. */
        const val WAITING = "waiting"
        private const val SEARCH = "search:"
        private val HOLD = 30.seconds
        private val CARS = setOf("com.google.android.projection.gearhead", "com.google.android.embedded.projection", "com.android.car.media", "com.google.android.carassistant")
        private val ASSISTANTS = setOf("com.google.android.googlequicksearchbox", "com.google.android.apps.bard")

        fun button(context: Context, action: String): PendingIntent =
            PendingIntent.getForegroundService(context, 0, Intent(context, PlaybackService::class.java).setAction(action), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }
}
