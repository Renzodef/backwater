package app.backwater.app

import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.backwater.audio.Equalizer
import app.backwater.audio.Track
import app.backwater.core.Album
import app.backwater.core.Artist
import app.backwater.core.BackwaterJson
import app.backwater.core.EvenVolume
import app.backwater.core.LibraryFacts
import app.backwater.core.LibraryFilter
import app.backwater.core.LibrarySort
import app.backwater.core.ListenBrainz
import app.backwater.core.FavoriteDownloads
import app.backwater.core.Playlist
import app.backwater.core.PlaylistDetail
import app.backwater.core.PlayQueue
import app.backwater.core.PopularSongs
import app.backwater.core.QueueItem
import app.backwater.core.SearchHit
import app.backwater.core.SearchIndex
import app.backwater.core.SearchResults
import app.backwater.core.ServerInfo
import app.backwater.core.ServerProfile
import app.backwater.core.Song
import app.backwater.core.StreamQuality
import app.backwater.core.SubsonicClient
import app.backwater.core.SubsonicCredentials
import app.backwater.core.SubsonicError
import app.backwater.core.rediscovered
import app.backwater.player.Player
import app.backwater.player.PlayerHost
import app.backwater.player.PlayerSnapshot
import app.backwater.player.SongsAhead
import kotlin.math.min
import kotlin.random.Random
import kotlin.time.Clock
import kotlin.time.Duration
import kotlin.time.Duration.Companion.days
import kotlin.time.Duration.Companion.minutes
import kotlin.time.Duration.Companion.seconds
import kotlin.time.Instant
import kotlin.time.TimeMark
import kotlin.time.TimeSource
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

enum class Phase { Launching, SignedOut, Ready }

/** Music that was playing somewhere else and can go on here. */
data class QueueElsewhere(val songs: List<Song>, val index: Int, val position: Double, val client: String, val changed: Instant) {
    val song: Song get() = songs[index]

    /** The kind of device for Backwater, or the name of another app. */
    val place: String
        get() {
            val words = client.split(' ')
            return if (words.first() == "Backwater" && words.size > 2) words.drop(1).dropLast(1).joinToString(" ") else client
        }
}

/** Everything the screens show and do. One for the whole app. Use it from the main thread. */
class AppModel(
    val platform: Platform, private val scope: CoroutineScope, private val isDemo: Boolean = false,
    // The invented library has invented names, so nobody is asked about them.
    listenBrainz: ListenBrainz? = if (isDemo) null else ListenBrainz("Backwater/${platform.version} ( $HOME_PAGE )", platform.transport),
) : PlayerHost {
    private val store = Store(platform.files, platform.dataFolder / "state", platform.io)

    var phase by mutableStateOf(Phase.Launching)
        private set
    var preferences by mutableStateOf(store.readNow(PREFERENCES, Preferences.serializer()) ?: Preferences())
        private set
    var profile by mutableStateOf<ServerProfile?>(null)
        private set
    var activeUrl by mutableStateOf<String?>(null)
        private set
    var isReachable by mutableStateOf(true)
        private set
    /** The server answered, but it no longer accepts the saved password. */
    var isSignInRefused by mutableStateOf(false)
        private set
    var isSyncing by mutableStateOf(false)
        private set
    var hasSyncFailed by mutableStateOf(false)
        private set
    var serverInfo by mutableStateOf<ServerInfo?>(null)
        private set
    var queueElsewhere by mutableStateOf<QueueElsewhere?>(null)
        private set
    var isOnMobile by mutableStateOf(platform.network.value.isMobile)
        private set

    val library = Library(platform, scope, listenBrainz)
    val covers = Covers(platform.files, platform.cacheFolder / "covers", platform.dataFolder / "covers", platform.fetcher, scope, platform.io)
    val downloads = DownloadManager(store, platform.dataFolder / "downloads", platform.files, platform.fetcher, scope, platform.io)
    private val engine = platform.makeEngine()
    val player = Player(engine, scope, this)
    private val ahead = SongsAhead(
        platform.cacheFolder / "ahead", platform.files, platform.fetcher, scope, platform.io,
        source = { song ->
            val client = client
            if (client == null || isOffline || downloads.file(song) != null) null
            else SongsAhead.Source(client.streamUrl(song, streamQuality), client.fileExtension(song, streamQuality))
        },
        onReady = { player.handOverNext() },
    )

    private var client: SubsonicClient? = null
    private var credentials: SubsonicCredentials? = null
    private var favoriteDownloads = FavoriteDownloads()
    /** Songs whose files this device could not read, so the server converts them. */
    private val converted = mutableSetOf<String>()
    private var probe: Deferred<Boolean>? = null
    private var probeNumber = 0
    private var syncJob: Deferred<Boolean>? = null
    private var needsAnotherSync = false
    private var lastSyncAttempt: TimeMark? = null
    private var syncFailures = 0
    private var hasQueueToShare = false
    private var shareJob: Job? = null
    private var lastQueueCheck: TimeMark? = null
    private var isInUse = true
    private var saveJob: Job? = null

    val isOffline: Boolean get() = preferences.isOffline || !isReachable
    val isUsingHomeAddress: Boolean get() = activeUrl != null && activeUrl == profile?.localUrl
    val isWaitingForWifi: Boolean get() = isOnMobile && !preferences.downloadsOnMobile

    val visibleAlbums: List<Album> get() = if (isOffline) downloads.lists.albums else library.albums
    val visibleArtists: List<Artist> get() = if (isOffline) downloads.lists.artists else library.artists
    /** Favorites always come first. */
    val visiblePlaylists: List<Playlist>
        get() = listOf(favorites) + LibrarySort.playlists(if (isOffline) downloads.index.pinnedPlaylists.values.toList() else library.playlists, preferences.playlistOrder)
    /** Favorites have their place, so an order needs two other playlists. */
    val canOrderPlaylists: Boolean get() = (if (isOffline) downloads.index.pinnedPlaylists.size else library.playlists.size) > 1

    /** Its name is empty, because every language has its own. */
    val favorites: Playlist
        get() = Playlist(Favorites.ID, songCount = library.starred.size, duration = library.starred.sumOf { it.duration ?: 0 }, coverArt = Favorites.ID)

    init {
        library.isOffline = { isOffline }
        library.offlinePlaylist = { downloads.index.playlistDetail(it) }
        library.onStarsChanged = { updateFavoriteDownloads(removing = false) }
        library.onSongsLoaded = downloads::adoptTags
        library.onNewTimings = { song -> change { it.withLyricsOffset(song.id, 0.0) } }
        covers.address = { id, pixels -> client?.takeIf { !isOffline }?.coverUrl(id, pixels) }
        downloads.source = { song ->
            val quality = available(preferences.downloadQuality)
            client?.takeIf { !isOffline && !isWaitingForWifi }?.let {
                DownloadManager.Source(it.streamUrl(song, quality), it.fileExtension(song, quality), it.converts(song, quality))
            }
        }
        downloads.onConversionRefused = ::useOriginals
        downloads.pinCover = covers::pin
        downloads.unpinCover = covers::unpin
        engine.setEqualizer(preferences.equalizer)
    }

    fun change(update: (Preferences) -> Preferences) {
        val before = preferences
        preferences = update(before)
        if (preferences == before) return
        if (preferences.equalizer != before.equalizer) engine.setEqualizer(preferences.equalizer)
        if (preferences.hasEvenVolume != before.hasEvenVolume) player.updateVolume()
        if (preferences.lyricsOffsets != before.lyricsOffsets) player.updateLyricIndex()
        if (preferences.coverLimit != before.coverLimit) covers.limit = preferences.coverLimit.bytes
        if (preferences.wifiQuality != before.wifiQuality || preferences.mobileQuality != before.mobileQuality) player.handOverNext()
        if (preferences.downloadsOnMobile != before.downloadsOnMobile) if (isWaitingForWifi) downloads.hold() else downloads.startNext()
        if (preferences.isOffline != before.isOffline) offlineModeChanged()
        if (preferences.showsPopularSongs && !before.showsPopularSongs) scope.launch { keepPopularSongs() }
        if (isDemo) return
        // A band of the equalizer changes many times while it is dragged.
        saveJob?.cancel()
        saveJob = scope.launch {
            delay(0.3.seconds)
            store.write(PREFERENCES, Preferences.serializer(), preferences)
        }
    }

    fun setEqualizer(equalizer: Equalizer) = change { it.copy(equalizer = equalizer) }

    private fun offlineModeChanged() {
        if (preferences.isOffline) {
            downloads.hold()
            player.sourcesChanged()
        } else {
            scope.launch { connectAndSync() }
        }
    }

    // Start

    suspend fun start() {
        if (phase != Phase.Launching) return
        if (preferences.deviceTag.isEmpty()) change { it.copy(deviceTag = Random.nextInt(0x10000).toString(16)) }
        covers.limit = preferences.coverLimit.bytes
        downloads.load()
        library.loadPending()
        favoriteDownloads = store.read(FAVORITES, FavoriteDownloads.serializer()) ?: FavoriteDownloads()
        val account = withContext(platform.io) { platform.secrets.read() }?.let {
            runCatching { BackwaterJson.decodeFromString(SavedAccount.serializer(), it) }.getOrNull()
        }
        val first = account?.profile?.let { it.remoteUrl ?: it.localUrl }
        if (account == null || first == null) {
            phase = Phase.SignedOut
            return
        }
        profile = account.profile
        credentials = account.credentials
        activate(first)
        store.read(QUEUE, PlayerSnapshot.serializer())?.let(player::restore)
        phase = Phase.Ready
        watch()
        scope.launch { findServer() }
        sync(isQuiet = false)
        downloads.retryFailed()
        lookForQueueElsewhere()
    }

    private fun activate(url: String) {
        val credentials = credentials ?: return
        val client = SubsonicClient(url, credentials, platform.transport, platform.nativeSuffixes)
        this.client = client
        library.client = client
        activeUrl = url
        player.sourcesChanged()
    }

    private var isWatching = false

    private fun watch() {
        if (isWatching) return
        isWatching = true
        scope.launch {
            platform.network.drop(1).collect { network ->
                isOnMobile = network.isMobile
                if (isWaitingForWifi) downloads.hold()
                // The system tells several changes in a row when it moves to another network.
                delay(0.6.seconds)
                connectionChanged()
            }
        }
        scope.launch {
            while (true) {
                delay(1.minutes)
                syncIfDue(SYNC_INTERVAL)
            }
        }
    }

    private suspend fun connectionChanged() {
        if (phase != Phase.Ready) return
        findServer()
        if (!isOffline) downloads.retryFailed()
        shareQueue()
        lookForQueueElsewhere()
        if (isReachable) syncIfDue(SYNC_AFTER_RETURN)
    }

    /** The app is on the screen again, or no longer. */
    fun setInUse(value: Boolean) {
        val returns = value && !isInUse
        isInUse = value
        if (returns) scope.launch { connectionChanged() }
    }

    // Connection

    /** Looks for an address that answers. A newer check replaces one that is still running. */
    override suspend fun findServer(): Boolean {
        val profile = profile
        val credentials = credentials
        if (profile == null || credentials == null || isDemo) return isReachable
        probe?.cancel()
        val number = ++probeNumber
        val job = scope.async { ask(profile, credentials, number) }
        probe = job
        job.join()
        // When another check has taken over, its answer counts.
        while (true) {
            val latest = probe ?: break
            latest.join()
            if (latest === probe) break
        }
        return !isOffline
    }

    private suspend fun ask(profile: ServerProfile, credentials: SubsonicCredentials, number: Int): Boolean {
        val wasReachable = isReachable
        var isRefused = false
        for (address in profile.candidates) {
            val isHome = address == profile.localUrl && profile.remoteUrl != null
            val info = try {
                withContext(platform.io) { SubsonicClient(address, credentials, platform.transport).ping(if (isHome) 3 else 12) }
            } catch (error: SubsonicError) {
                if (error is SubsonicError.WrongCredentials) isRefused = true
                null
            }
            if (number != probeNumber) return false
            if (info == null) continue
            serverInfo = info
            isReachable = true
            isSignInRefused = false
            val isAnother = address != activeUrl
            if (isAnother) activate(address)
            if (isAnother || !wasReachable) {
                player.sourcesChanged()
                ahead.connectionReturned()
                downloads.retryFailed()
                scope.launch { syncAgain() }
            }
            return true
        }
        isReachable = false
        isSignInRefused = isRefused
        return false
    }

    // Account

    /** Throws a [SubsonicError] when no address answers or the server refuses the sign in. */
    suspend fun signIn(remote: String, home: String, username: String, password: String) {
        val profile = newProfile(remote, home, username.trim())
        val credentials = SubsonicCredentials.of(profile.username, password)
        val reached = reach(profile, credentials)
        library.reset()
        use(profile, credentials, reached)
        phase = Phase.Ready
        watch()
        scope.launch { syncAgain(isQuiet = false) }
    }

    /** Moves to another address or password without signing out, so downloads stay. An empty password keeps the current one. */
    suspend fun updateAccount(remote: String, home: String, password: String) {
        val old = profile ?: throw SubsonicError.WrongCredentials()
        val updated = newProfile(remote, home, old.username)
        val credentials = if (password.isEmpty()) credentials ?: throw SubsonicError.WrongCredentials() else SubsonicCredentials.of(old.username, password)
        val reached = reach(updated, credentials)
        if (updated != old) saveFavorites(favoriteDownloads.releasingAll())
        probeNumber++
        use(updated, credentials, reached)
        downloads.restart()
        scope.launch { syncAgain() }
    }

    private suspend fun use(profile: ServerProfile, credentials: SubsonicCredentials, url: String) {
        val secret = BackwaterJson.encodeToString(SavedAccount.serializer(), SavedAccount(profile, credentials))
        withContext(platform.io) { platform.secrets.write(secret) }
        this.profile = profile
        this.credentials = credentials
        change { it.copy(serverConverts = true, conversionChecked = null) }
        isReachable = true
        isSignInRefused = false
        activate(url)
    }

    private fun newProfile(remote: String, home: String, username: String): ServerProfile {
        fun url(text: String, scheme: String): String? =
            text.trim().takeIf { it.isNotEmpty() }?.let { SubsonicClient.normalizedBaseUrl(it, scheme) ?: throw SubsonicError.InvalidServerUrl() }
        val profile = ServerProfile(url(remote, "https"), url(home, "http"), username)
        if (profile.candidates.isEmpty()) throw SubsonicError.InvalidServerUrl()
        return profile
    }

    /** The first address that answers and accepts the sign in. */
    private suspend fun reach(profile: ServerProfile, credentials: SubsonicCredentials): String {
        var failure: SubsonicError = SubsonicError.InvalidServerUrl()
        for (address in profile.candidates) {
            try {
                val isHome = address == profile.localUrl && profile.remoteUrl != null
                serverInfo = withContext(platform.io) { SubsonicClient(address, credentials, platform.transport).ping(if (isHome) 4 else 15) }
                return address
            } catch (error: SubsonicError) {
                if (error is SubsonicError.WrongCredentials) throw error
                failure = error
            }
        }
        throw failure
    }

    suspend fun signOut() {
        player.stop()
        shareJob?.cancel()
        hasQueueToShare = false
        queueElsewhere = null
        probe?.cancel()
        probeNumber++
        syncJob?.cancel()
        client = null
        library.client = null
        credentials = null
        ahead.clear()
        downloads.removeAll()
        favoriteDownloads = FavoriteDownloads()
        withContext(platform.io) { platform.secrets.write(null) }
        store.remove(FAVORITES)
        store.remove(QUEUE)
        library.forget()
        covers.clear()
        converted.clear()
        profile = null
        activeUrl = null
        serverInfo = null
        change { it.signedOut().copy(downloadsFavorites = false) }
        hasSyncFailed = false
        syncFailures = 0
        isSignInRefused = false
        isReachable = true
        phase = Phase.SignedOut
    }

    // Sync

    /** Reads the library from the server. A call made while one is running waits for that one. */
    suspend fun sync(isQuiet: Boolean = true): Boolean {
        val job = syncJob?.takeIf { it.isActive } ?: scope.async { performSync(isQuiet) }.also { syncJob = it }
        job.join()
        return !hasSyncFailed
    }

    /** The button in the settings: checks the connection first, so it also works after the server was away. */
    suspend fun syncNow() {
        connectAndSync()
        if (!isReachable) hasSyncFailed = true
        if (!preferences.serverConverts) checkConversion(isForced = true)
    }

    private suspend fun connectAndSync() {
        val previous = lastSyncAttempt
        findServer()
        downloads.retryFailed()
        // A connection that has just come back has already synced.
        if (isReachable && lastSyncAttempt === previous) sync() else syncJob?.join()
    }

    /** For a server or an address that has just changed: a sync that is running starts over. */
    private suspend fun syncAgain(isQuiet: Boolean = true) {
        needsAnotherSync = syncJob?.isActive == true
        sync(isQuiet)
    }

    private suspend fun performSync(isQuiet: Boolean): Boolean {
        if (isDemo) return true
        isSyncing = true
        // In offline mode this only shows the stored copy, so it does not count as a sync.
        val counts = !preferences.isOffline
        var succeeded: Boolean
        try {
            do {
                needsAnotherSync = false
                if (counts) lastSyncAttempt = TimeSource.Monotonic.markNow()
                library.hasServerStars = false
                succeeded = library.refresh(isQuiet)
            } while (needsAnotherSync)
        } finally {
            isSyncing = false
        }
        if (phase != Phase.Ready || !counts) return false
        hasSyncFailed = !succeeded
        syncFailures = if (succeeded) 0 else syncFailures + 1
        if (succeeded) {
            change { it.copy(lastSync = Clock.System.now().toEpochMilliseconds()) }
            updateFavoriteDownloads(removing = library.hasServerStars)
            scope.launch { checkConversion(isForced = false) }
            scope.launch { keepPopularSongs() }
        }
        return succeeded
    }

    private suspend fun syncIfDue(interval: Duration) {
        if (phase != Phase.Ready || !isInUse || preferences.isOffline || isSyncing) return
        val hasFailed = hasSyncFailed || !isReachable
        var wait = interval
        // A refused password does not get better by itself, so it is not tried every minute.
        if (hasFailed && !isSignInRefused) {
            // Without a server this is only a short check. A sync that keeps failing waits longer each time.
            val doublings = if (isReachable) min((syncFailures - 1).coerceAtLeast(0), 8) else 0
            wait = minOf(interval, SYNC_RETRY * (1 shl doublings))
        }
        if ((lastSyncAttempt?.elapsedNow() ?: Duration.INFINITE) < wait) return
        if (hasFailed) {
            lastSyncAttempt = TimeSource.Monotonic.markNow()
            connectAndSync()
        } else {
            sync()
        }
    }

    // Quality

    private fun available(quality: StreamQuality): StreamQuality = if (preferences.serverConverts) quality else StreamQuality.Original

    private val streamQuality: StreamQuality get() = available(if (isOnMobile) preferences.mobileQuality else preferences.wifiQuality)

    /** Someone is waiting for this music, so it comes as it is. The next sync asks once more, in case the server was only busy. */
    private fun useOriginals() = change { it.copy(serverConverts = false, conversionChecked = null) }

    /** The settings only offer what the server can do, so it is asked once a day. */
    private suspend fun checkConversion(isForced: Boolean) {
        val client = client?.takeIf { !isOffline } ?: return
        val now = Clock.System.now().toEpochMilliseconds()
        if (!isForced && now - (preferences.conversionChecked ?: 0) < 1.days.inWholeMilliseconds) return
        val song = try {
            withContext(platform.io) { client.randomSongs(20) }.firstOrNull { client.mustConvert(it, StreamQuality.Low) }
        } catch (_: SubsonicError) {
            null
        } ?: return
        val works = platform.fetcher.hasSound(client.streamUrl(song, StreamQuality.Low)) ?: return
        if (client === this.client) change { it.copy(serverConverts = works, conversionChecked = now) }
    }

    // What the player asks

    override fun track(item: QueueItem, inAlbum: Boolean): Track? {
        val song = item.song
        if (isDemo) return Track(item.id, song)
        val volume = if (preferences.hasEvenVolume) EvenVolume.volume(song, inAlbum) else 1f
        val isConverted = song.id in converted
        if (!isConverted) (downloads.file(song) ?: ahead.file(song))?.let { return Track(item.id, song, file = it.toString(), volume = volume) }
        val client = client?.takeIf { !isOffline } ?: return null
        val quality = if (isConverted) StreamQuality.High else streamQuality
        return Track(item.id, song, url = client.streamUrl(song, quality), volume = volume, isConverted = client.converts(song, quality))
    }

    override fun findOtherSource(song: Song): Boolean {
        ahead.discard(song)
        val client = client?.takeIf { !isOffline } ?: return false
        if (!preferences.serverConverts) return false
        val wasConverted = song.id in converted || (downloads.file(song) == null && client.converts(song, streamQuality))
        if (!wasConverted) {
            converted += song.id
            return true
        }
        converted -= song.id
        useOriginals()
        return !client.needsConversion(song)
    }

    override val canReturn: Boolean get() = !preferences.isOffline && client != null

    override fun lyrics(song: Song) = library.lyrics(song)

    override fun lyricsOffset(song: Song): Double = preferences.lyricsOffset(song.id)

    override fun report(song: Song, isSubmission: Boolean) {
        if (preferences.reportsPlays && !isDemo) library.report(song, isSubmission)
    }

    override fun fetchAhead(queue: PlayQueue) =
        ahead.keep(queue.upcoming(SongsAhead.COUNT).map { it.song }, (listOfNotNull(queue.current) + queue.history.takeLast(2)).map { it.song })

    override fun keep(snapshot: PlayerSnapshot) {
        if (!isDemo) scope.launch { store.write(QUEUE, PlayerSnapshot.serializer(), snapshot) }
    }

    // The queue on other devices

    /** Tells the server which device it is, so each one knows its own queue from the others. */
    private val queueClient: SubsonicClient?
        get() = client?.let { SubsonicClient(it.baseUrl, it.credentials, platform.transport, it.nativeSuffixes, "Backwater ${platform.deviceName} ${preferences.deviceTag}") }

    override fun queueChanged() {
        queueElsewhere = null
        if (isDemo) return
        hasQueueToShare = true
        shareQueue(1.seconds)
    }

    /** Several changes in a row are sent once. */
    private fun shareQueue(wait: Duration = Duration.ZERO) {
        if (!hasQueueToShare) return
        shareJob?.cancel()
        shareJob = scope.launch {
            delay(wait)
            val client = queueClient?.takeIf { !isOffline } ?: return@launch
            val queue = player.queue
            val current = queue.current ?: return@launch
            // An address has a limited length, so the server gets the songs around the current one.
            val songs = queue.history.takeLast(20) + current + queue.upNext.take(130)
            hasQueueToShare = false
            try {
                withContext(platform.io) { client.savePlayQueue(songs.map { it.song.id }, current.song.id, player.position) }
            } catch (_: SubsonicError.Unreachable) {
                hasQueueToShare = true
            } catch (_: SubsonicError) {
                // A server without this offers nothing on the other devices either.
            }
        }
    }

    /** Looks for music that was left on another device. Nothing is offered while something plays here. */
    private suspend fun lookForQueueElsewhere() {
        fun isBusy() = player.isPlaying || hasQueueToShare
        val client = queueClient
        if (client == null || phase != Phase.Ready || isOffline || isBusy() || (lastQueueCheck?.elapsedNow() ?: Duration.INFINITE) < 30.seconds) return
        lastQueueCheck = TimeSource.Monotonic.markNow()
        val saved = try {
            withContext(platform.io) { client.playQueue() }
        } catch (_: SubsonicError) {
            null
        }
        if (saved == null || isBusy()) return
        val changed = saved.changed ?: return
        val isNew = changed.toEpochMilliseconds() > (preferences.answeredOffer ?: 0) && Clock.System.now() - changed < 1.days
        queueElsewhere = saved.changedBy?.takeIf { isNew && it != client.clientName }?.let { place ->
            QueueElsewhere(saved.songs, saved.songs.indexOfFirst { it.id == saved.currentId }.coerceAtLeast(0), saved.position, place, changed)
        }
    }

    fun continueFromElsewhere() {
        val offer = queueElsewhere ?: return
        dismissQueueElsewhere()
        player.play(offer.songs, offer.index, position = offer.position)
    }

    fun dismissQueueElsewhere() {
        val offer = queueElsewhere ?: return
        change { it.copy(answeredOffer = offer.changed.toEpochMilliseconds()) }
        queueElsewhere = null
    }

    // Playing

    fun isPlayable(song: Song): Boolean = !isOffline || song.id in downloads.index || ahead.file(song) != null

    fun play(songs: List<Song>, start: Song? = null, shuffled: Boolean = false) {
        val list = songs.filter(::isPlayable)
        if (list.isEmpty()) library.message = Message(Message.Kind.NothingToPlay)
        else player.play(list, start?.let { target -> list.indexOfFirst { it.id == target.id } }?.coerceAtLeast(0), shuffled)
    }

    fun play(album: Album, shuffled: Boolean = false) = with { play(songs(album), shuffled = shuffled) }

    fun play(artist: Artist, shuffled: Boolean = false) = with { play(songs(artist), shuffled = shuffled) }

    fun play(playlist: Playlist, shuffled: Boolean = false) = with { play(songs(playlist), shuffled = shuffled) }

    /** Runs something that outlives the screen it was started from. */
    fun with(action: suspend () -> Unit) {
        scope.launch { action() }
    }

    /** Adds songs to the queue and says so. Without anything playing they start at once. */
    fun enqueue(songs: List<Song>, atEnd: Boolean) {
        val list = songs.filter(::isPlayable)
        val startsNow = player.queue.isEmpty
        when {
            list.isEmpty() -> library.message = Message(Message.Kind.NothingToPlay)
            atEnd -> player.playLast(list)
            else -> player.playNext(list)
        }
        if (list.isNotEmpty() && !startsNow) library.message = Message(if (atEnd) Message.Kind.PlaysLast else Message.Kind.PlaysNext)
    }

    suspend fun songs(album: Album): List<Song> = library.songs(album).ifEmpty { downloads.index.albumSongs(album.id) }

    suspend fun songs(artist: Artist): List<Song> = try {
        if (isOffline) downloads.lists.songs.filter { it.artistId == artist.id } else library.songs(artist)
    } catch (_: SubsonicError) {
        emptyList()
    }

    suspend fun songs(playlist: Playlist): List<Song> = try {
        sorted(detail(playlist).songs, playlist)
    } catch (_: SubsonicError) {
        emptyList()
    }

    suspend fun detail(playlist: Playlist): PlaylistDetail =
        if (playlist.id == Favorites.ID) PlaylistDetail(favorites, library.starred) else library.playlist(playlist.id)

    /** The songs in the order chosen for the playlist. On the server nothing moves. */
    fun sorted(songs: List<Song>, playlist: Playlist): List<Song> = LibrarySort.songs(songs, preferences.songOrder(playlist.id))

    // Downloads

    fun download(songs: List<Song>) {
        saveFavorites(favoriteDownloads.releasing(songs))
        downloads.download(songs)
        scope.launch { library.keepLyrics(songs) }
    }

    fun download(album: Album) = with {
        val detail = try {
            library.album(album.id)
        } catch (_: SubsonicError) {
            return@with
        }
        saveFavorites(favoriteDownloads.releasing(detail.songs))
        downloads.download(detail)
        if (preferences.showsPopularSongs) scope.launch { library.keepListens(detail.songs, detail.album) }
        library.keepLyrics(detail.songs)
    }

    fun download(playlist: Playlist) {
        if (playlist.id == Favorites.ID) return setDownloadsFavorites(true)
        with {
            val detail = try {
                library.playlist(playlist.id)
            } catch (_: SubsonicError) {
                return@with
            }
            saveFavorites(favoriteDownloads.releasing(detail.songs))
            downloads.download(detail)
            library.keepLyrics(detail.songs)
        }
    }

    fun removeDownload(playlist: Playlist) {
        if (playlist.id != Favorites.ID) return downloads.remove(playlist)
        // Removes what the hearts have brought. What the user downloaded stays.
        change { it.copy(downloadsFavorites = false) }
        val plan = favoriteDownloads.plan(emptyList(), downloads.index, removing = true)
        downloads.remove(plan.removedSongs)
        saveFavorites(plan.next)
    }

    fun isDownloaded(playlist: Playlist): Boolean =
        if (playlist.id == Favorites.ID) preferences.downloadsFavorites && downloads.isComplete(library.starred) else downloads.isDownloaded(playlist)

    /** Turning it on when it is already on brings back the favorites that are missing. Turning it off keeps the files. */
    fun setDownloadsFavorites(value: Boolean) {
        change { it.copy(downloadsFavorites = value) }
        if (!value) return
        saveFavorites(favoriteDownloads.forgettingMissing(downloads.index))
        updateFavoriteDownloads(removing = false)
    }

    /** Removals wait for a sync, so a heart taken away by mistake can be put back first. */
    private fun updateFavoriteDownloads(removing: Boolean) {
        if (!preferences.downloadsFavorites || phase != Phase.Ready || isOffline || isDemo) return
        val plan = favoriteDownloads.plan(library.starred, downloads.index, removing)
        saveFavorites(plan.next.owning(plan.songs.filter(downloads::isUnknown)))
        downloads.remove(plan.removedSongs)
        if (plan.songs.isEmpty()) return
        downloads.download(plan.songs)
        scope.launch { library.keepLyrics(plan.songs) }
    }

    private fun saveFavorites(value: FavoriteDownloads) {
        if (value == favoriteDownloads) return
        favoriteDownloads = value
        scope.launch { store.write(FAVORITES, FavoriteDownloads.serializer(), value) }
    }

    fun removeAllDownloads() {
        downloads.removeAll()
        if (preferences.downloadsFavorites) saveFavorites(favoriteDownloads.removedAll(library.starred))
        scope.launch { library.removeKept() }
    }

    // Popular songs

    /** Null while the stars are turned off. Then nothing is asked. */
    suspend fun popularSongs(songs: List<Song>, album: Album, recalculating: Boolean = false): AlbumStars? =
        if (preferences.showsPopularSongs) library.popularSongs(songs, album, recalculating) else null

    internal var isKeepingPopularSongs = false
        private set

    /**
     * Keeps the listen counts of downloaded albums on the device, so their stars are there without a connection.
     * Also finds the albums downloaded before the stars were turned on, or while ListenBrainz did not answer.
     */
    suspend fun keepPopularSongs() {
        if (isKeepingPopularSongs || isDemo) return
        isKeepingPopularSongs = true
        try {
            // Names are looked up at other addresses than recordings. The one that does not answer waits for the next sync.
            val silent = mutableSetOf<Boolean>()
            for (id in downloads.index.pinnedAlbums.keys.sorted()) {
                if (silent.size == 2 || !preferences.showsPopularSongs || phase != Phase.Ready || isOffline) return
                if (library.hasKeptListens(id)) continue
                val detail = try {
                    library.album(id)
                } catch (_: SubsonicError) {
                    continue
                }
                val isByName = PopularSongs.comparison(detail.songs, detail.album) is PopularSongs.Comparison.Names
                if (isByName !in silent && !library.keepListens(detail.songs, detail.album)) silent += isByName
            }
        } finally {
            isKeepingPopularSongs = false
        }
    }

    /** Everything that comes back from the server by itself. */
    suspend fun clearCache() {
        covers.clear()
        clearLibraryData()
    }

    suspend fun clearLibraryData() {
        library.clearCache()
        sync()
    }

    // Lists

    /** Whether to show what depends on the play history: the server keeps one and the user wants to use it. */
    val usesPlayHistory: Boolean get() = library.hasPlayHistory && preferences.reportsPlays

    /** Null when there is nothing to show. */
    val recentlyPlayed: List<Album> get() = historyRow(library.recentlyPlayed)
    val mostPlayed: List<Album> get() = historyRow(library.mostPlayed)
    val rediscover: List<Album> by derivedStateOf { historyRow(library.albums.rediscovered(LibraryFacts())) }

    private fun historyRow(albums: List<Album>): List<Album> = when {
        !usesPlayHistory -> emptyList()
        isOffline -> albums.filter { it.id in downloads.lists.albumIds }
        else -> albums
    }

    fun facts(filters: Set<LibraryFilter>): LibraryFacts {
        val lists = downloads.lists
        // The full sets are only needed by their filter. A chip only needs to know whether there is anything at all.
        return if (LibraryFilter.Downloaded in filters) {
            LibraryFacts(
                lists.songIds, lists.albumIds, lists.artistIds,
                downloads.index.pinnedPlaylists.keys + if (preferences.downloadsFavorites) setOf(Favorites.ID) else emptySet(), usesPlayHistory,
            )
        } else {
            LibraryFacts(downloadedSongs = if (!isOffline && lists.songs.isNotEmpty()) setOf("something") else emptySet(), hasPlayHistory = usesPlayHistory)
        }
    }

    /** What can be found before the server answers. It knows every song, this only the ones on the device and the favorites. */
    private val searchIndex: SearchIndex by derivedStateOf {
        SearchIndex(visibleArtists, visibleAlbums, visiblePlaylists, downloads.lists.songs + if (isOffline) emptyList() else library.starred)
    }

    fun hits(text: String, answer: SearchResults, isAnswerCurrent: Boolean): List<SearchHit> = searchIndex.hits(text, answer, isAnswerCurrent)

    // Preview

    /** Fills the app with an invented library. For pictures and tests, nothing is asked of any server. */
    internal fun showDemo(profile: ServerProfile, info: ServerInfo) {
        check(isDemo)
        this.profile = profile
        serverInfo = info
        activeUrl = profile.remoteUrl
        phase = Phase.Ready
    }

    fun showSignIn() {
        phase = Phase.SignedOut
    }

    companion object {
        const val HOME_PAGE = "https://github.com/Renzodef/backwater"
        private const val PREFERENCES = "preferences"
        private const val QUEUE = "queue"
        private const val FAVORITES = "downloads.favorites"
        private val SYNC_INTERVAL = 15.minutes
        private val SYNC_AFTER_RETURN = 5.minutes
        private val SYNC_RETRY = 1.minutes
    }
}
