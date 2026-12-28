import CoreGraphics
import Foundation
import Observation
import BackwaterKit

@MainActor
@Observable
public final class PlaybackClock {
    public var time: TimeInterval = 0
    public var duration: TimeInterval = 0

    public var progress: Double {
        duration > 0 ? min(max(time / duration, 0), 1) : 0
    }
}

public struct PlayerSnapshot: Codable, Sendable {
    public var queue: PlayQueue
    public var position: TimeInterval
}

/// Shown by iOS instead of what is known about the song, in the car and on the lock screen alike.
public struct NowPlayingOverride: Equatable {
    /// In the place of the artist. The title stays as it is: CarPlay takes a new title for the same song only every 15 seconds.
    public var subtitle: String?
    /// With the real cover next to it as animated artwork, for the lock screen, it went missing in the car.
    public var artwork: CGImage?

    public init(subtitle: String? = nil, artwork: CGImage? = nil) {
        self.subtitle = subtitle
        self.artwork = artwork
    }
}

public enum LyricsState: Equatable, Sendable {
    case idle
    case loading
    case loaded(Lyrics)
    case missing
}

public enum SleepTimer: Equatable, Sendable {
    case at(Date)
    case endOfSong
}

@MainActor
@Observable
public final class Player {
    public struct Hooks {
        public var url: (Song) -> URL? = { _ in nil }
        /// False while the system does not let this app make a sound.
        public var mayStart: @MainActor () -> Bool = { AudioSessionBridge.activate() }
        /// The words, and then better ones if there are any.
        public var lyrics: (Song) -> AsyncStream<Lyrics?> = { _ in .just(nil) }
        public var artwork: (Song) async -> LoadedArtwork? = { _ in nil }
        public var report: (Song, Bool) -> Void = { _, _ in }
        public var persist: (PlayerSnapshot) -> Void = { _ in }
        /// The queue, the current song or the place where the music stopped is another one.
        public var queueChanged: () -> Void = {}
        public var setStarred: (Song, Bool) -> Void = { _, _ in }
        public var isStarred: (Song) -> Bool = { _ in false }
        /// Runs before a song that failed is tried again, to find out whether another source is needed.
        /// False when the server does not answer, so trying again makes no sense yet.
        public var prepareRetry: (Song) async -> Bool = { _ in true }
        /// False when a song without a source stays without one, because the user wants to be offline.
        public var canReturn: () -> Bool = { false }
        public var isOnDevice: (Song) -> Bool = { _ in false }
        /// Called every few seconds while music plays and enough of the current song is there.
        public var fetchAhead: () -> Void = {}
        public var volume: (Song) -> Float = { _ in 1 }
        /// How much earlier the words of a song are wanted.
        public var lyricsOffset: (Song) -> TimeInterval = { _ in 0 }
        /// Whether similar music follows when the queue ends.
        public var keepsPlaying: () -> Bool = { false }
        /// Music that goes on after this song. Empty when there is none, nil when nobody could say.
        public var more: (Song) async -> [Song]? = { _ in [] }

        public init() {}
    }

    public private(set) var queue = PlayQueue()
    public private(set) var isPlaying = false
    public private(set) var isBuffering = false
    public private(set) var lyricsState: LyricsState = .idle
    public private(set) var lyricIndex: Int?
    public private(set) var artwork: LoadedArtwork?
    public private(set) var failure: String?
    /// The music goes on by itself as soon as the server answers.
    public private(set) var isWaitingForConnection = false
    public private(set) var sleepTimer: SleepTimer?
    public let clock = PlaybackClock()

    @ObservationIgnored public var hooks = Hooks()
    @ObservationIgnored public var isMuted = false { didSet { engine.isMuted = isMuted } }
    @ObservationIgnored public var onTrackChange: (() -> Void)?
    @ObservationIgnored public var onLyricLineChange: (() -> Void)?
    @ObservationIgnored public var nowPlayingOverride = NowPlayingOverride() {
        didSet { if nowPlayingOverride != oldValue { nowPlaying.refresh() } }
    }

    @ObservationIgnored private let engine = AudioPipeline()
    @ObservationIgnored private var ticker: (any DispatchSourceTimer)?
    @ObservationIgnored private var wantsToPlay = false
    @ObservationIgnored private var reportedSubmission: UUID?
    @ObservationIgnored private var consecutiveFailures = 0
    @ObservationIgnored private var retriedItem: UUID?
    @ObservationIgnored private var startCount = 0
    @ObservationIgnored private var trackTask: Task<Void, Never>?
    @ObservationIgnored private var nextLine: Task<Void, Never>?
    @ObservationIgnored private var reconnection: Task<Void, Never>?
    @ObservationIgnored private var lastFetchAhead = Date.distantPast
    @ObservationIgnored private var lastPersist = Date.distantPast
    @ObservationIgnored private var pendingSeek: TimeInterval?
    @ObservationIgnored private var search: Task<Void, Never>?
    /// The song that nothing follows, because there is nothing like it or because the user wants it so.
    @ObservationIgnored private var lastWanted: UUID?
    @ObservationIgnored private var nextSearch = Date.distantPast
    /// The song is over, and what follows is still on its way.
    @ObservationIgnored private var isAwaitingMore = false
    @ObservationIgnored private static let fadeDuration: TimeInterval = 8
    @ObservationIgnored private static let tickInterval: TimeInterval = 0.25
    /// A line comes up a little early, so it is there when it is sung.
    @ObservationIgnored private static let lyricsLead: TimeInterval = 0.15
    /// Seconds of silence without a connection before a later song that is on the device plays instead.
    @ObservationIgnored static var patience: TimeInterval = 20
    @ObservationIgnored static var fetchAheadDelay: TimeInterval = 5
    @ObservationIgnored private lazy var nowPlaying = NowPlayingCenter(player: self)
    @ObservationIgnored private(set) lazy var glance = GlanceWriter(player: self)

    public init() {
        engine.onStatus = { [weak self] in MainActor.assumeIsolated { self?.syncStatus() } }
        engine.onEnd = { [weak self] track in MainActor.assumeIsolated { self?.trackEnded(track) } }
        engine.onFailure = { [weak self] track in MainActor.assumeIsolated { self?.trackFailed(track) } }
        engine.onStall = { [weak self] track in MainActor.assumeIsolated { self?.trackStalled(track) } }
        AudioSessionBridge.install(player: self)
    }

    public var current: QueueItem? { queue.current }
    public var currentSong: Song? { queue.current?.song }
    public var lyrics: Lyrics? {
        if case .loaded(let lyrics) = lyricsState { return lyrics }
        return nil
    }

    var intendsToPlay: Bool { wantsToPlay || isPlaying }

    public func activateRemoteControls() {
        nowPlaying.install()
    }

    public func clearFailure() {
        failure = nil
    }

    public func sourcesChanged() {
        if reconnection != nil, wantsToPlay, engine.status != .playing, let current = queue.current, hooks.url(current.song) != nil {
            startCurrent(play: true, at: clock.time)
            return
        }
        refreshUpcoming()
        guard wantsToPlay, let track = engine.current, let current = queue.current,
              track.itemID == current.id, engine.status != .playing, isStale(track, for: current) else { return }
        startCurrent(play: true, at: clock.time)
    }

    /// The next song is on the device now, so it is played from there. Too close to its start a change could be heard.
    func fileReady(for song: Song) {
        guard clock.duration - clock.time > 10, let next = queue.nextAutomatic, next.song.id == song.id, sleepTimer != .endOfSong,
              let track = engine.next, track.itemID == next.id, isStale(track, for: next) else { return }
        refreshUpcoming()
    }

    // MARK: Queue commands

    public func play(_ songs: [Song], startAt index: Int? = nil, shuffled: Bool = false, at position: TimeInterval = 0,
                     playlistID: String? = nil) {
        guard !songs.isEmpty else { return }
        let mode = queue.repeatMode
        queue.replace(with: songs, startAt: index, shuffled: shuffled, playlistID: playlistID)
        queue.repeatMode = mode
        startByCommand(at: position)
    }

    /// Plays this song and then music like `id`, which can also be its album or its artist.
    public func startRadio(with song: Song, like id: String) {
        let goesOn = currentSong?.id == song.id
        queue.startRadio(with: song, like: id)
        stopSearching()
        lastWanted = nil
        guard goesOn else { return startByCommand() }
        refreshUpcoming()
        nowPlaying.refreshModes()
        persist(force: true)
        if !intendsToPlay { resume() }
        searchForMore()
    }

    public func playNext(_ songs: [Song], playlistID: String? = nil) {
        let wasEmpty = queue.isEmpty
        queue.playNext(songs, playlistID: playlistID)
        if wasEmpty { startByCommand() } else { refreshUpcoming() }
        persist(force: true)
    }

    public func playLast(_ songs: [Song], playlistID: String? = nil) {
        let wasEmpty = queue.isEmpty
        queue.append(songs, playlistID: playlistID)
        if wasEmpty { startByCommand() } else { refreshUpcoming() }
        persist(force: true)
    }

    public func jump(to id: UUID) {
        guard queue.jump(to: id) != nil else { return }
        startByCommand()
    }

    public func remove(_ ids: Set<UUID>) {
        let losesCurrent = queue.current.map { ids.contains($0.id) } ?? false
        queue.remove(ids: ids)
        if losesCurrent { startCurrent(play: wantsToPlay) } else { stopIfNothingFollows() }
        persist(force: true)
    }

    /// Whoever takes away everything that was to follow wants silence after this song.
    private func stopIfNothingFollows() {
        if queue.upNext.isEmpty {
            stopSearching()
            lastWanted = queue.current?.id
        }
        refreshUpcoming()
    }

    public func moveUpNext(_ ids: Set<UUID>, to place: QueuePlace) {
        queue.moveUpNext(ids: ids, toEnd: place == .last)
        refreshUpcoming()
        persist(force: true)
    }

    public func moveUpNext(fromOffsets source: IndexSet, toOffset destination: Int) {
        queue.moveUpNext(fromOffsets: source, toOffset: destination)
        refreshUpcoming()
        persist(force: true)
    }

    public func clearUpNext() {
        queue.clearUpNext()
        stopIfNothingFollows()
        persist(force: true)
    }

    /// The setting for similar music was changed.
    func keepsPlayingChanged() {
        lastWanted = nil
        guard !hooks.keepsPlaying(), queue.radioID == nil else { return }
        stopSearching()
        queue.removeSuggestions()
        refreshUpcoming()
        persist(force: true)
    }

    public func toggleShuffle() {
        queue.setShuffled(!queue.isShuffled)
        refreshUpcoming()
        nowPlaying.refreshModes()
        persist(force: true)
    }

    public func setShuffled(_ shuffled: Bool) {
        guard shuffled != queue.isShuffled else { return }
        toggleShuffle()
    }

    public func cycleRepeat() {
        setRepeat(queue.repeatMode.next)
    }

    public func setRepeat(_ mode: RepeatMode) {
        queue.repeatMode = mode
        // What repeats is the music that was chosen.
        if mode != .off {
            stopSearching()
            queue.removeSuggestions()
        }
        refreshUpcoming()
        nowPlaying.refreshModes()
        persist(force: true)
    }

    public func songUpdated(_ song: Song) {
        queue.updateSong(song)
    }

    // MARK: Transport

    public func togglePlayPause() {
        isPlaying || wantsToPlay ? pause() : resume()
    }

    public func resume() {
        guard queue.current != nil else { return }
        resetFailures()
        dropExpiredSleepTimer()
        if engine.current?.hasFailed != false {
            startCurrent(play: true, at: pendingSeek ?? clock.time)
            return
        }
        wantsToPlay = true
        applyVolume()
        AudioSessionBridge.activate()
        engine.play()
        nowPlaying.refresh()
    }

    /// After a call or a voice search. If the sleep timer ran out in the meantime, the music stays off.
    func resumeAfterInterruption() {
        if dropExpiredSleepTimer() {
            nowPlaying.refresh()
        } else {
            resume()
        }
    }

    public func pause() {
        if isAwaitingMore { return finishQueue() }
        wantsToPlay = false
        stopWaiting()
        engine.pause()
        nowPlaying.refresh()
        persist(force: true)
    }

    public func next() {
        guard queue.advance() != nil else { return }
        startByCommand()
    }

    public func previous() {
        if clock.time > 3 || queue.history.isEmpty && queue.repeatMode != .all {
            seek(to: 0)
        } else if queue.goBack() != nil {
            startByCommand()
        }
    }

    /// Always the song before this one, however long this one has played. The first song begins again.
    public func previousSong() {
        guard queue.goBack() != nil else { return }
        startByCommand()
    }

    public func seek(to time: TimeInterval) {
        let target = min(max(time, 0), max(clock.duration - 0.5, 0))
        clock.time = target
        nextLine?.cancel()
        updateLyricIndex()
        guard engine.current != nil else {
            pendingSeek = target
            return
        }
        engine.seek(to: target)
        nowPlaying.refresh()
    }

    /// Jumps to a line of the lyrics, taking the user's timing correction into account.
    public func seek(toLyric start: TimeInterval) {
        seek(to: start - lyricsOffset)
    }

    public func stop() {
        wantsToPlay = false
        stopSearching()
        stopWaiting()
        setSleepTimer(nil)
        engine.pause()
        engine.replace(with: nil)
        queue = PlayQueue()
        clock.time = 0
        clock.duration = 0
        lyricsState = .idle
        lyricIndex = nil
        artwork = nil
        isPlaying = false
        isBuffering = false
        nowPlaying.clear()
        hooks.persist(PlayerSnapshot(queue: queue, position: 0))
    }

    var snapshot: PlayerSnapshot { PlayerSnapshot(queue: queue, position: clock.time) }

    public func restore(_ snapshot: PlayerSnapshot) {
        guard queue.isEmpty, !snapshot.queue.isEmpty else { return }
        queue = snapshot.queue
        clock.time = snapshot.position
        clock.duration = TimeInterval(queue.current?.song.duration ?? 0)
        pendingSeek = snapshot.position
        loadTrackExtras()
        nowPlaying.refresh()
    }

    public func toggleStarOnCurrent() {
        guard let song = currentSong else { return }
        hooks.setStarred(song, !hooks.isStarred(song))
        nowPlaying.refreshModes()
    }

    // MARK: Sleep timer, volume and lyrics timing

    public func setSleepTimer(_ timer: SleepTimer?) {
        let stoppedAtEnd = sleepTimer == .endOfSong
        sleepTimer = timer
        applyVolume()
        if stoppedAtEnd != (timer == .endOfSong) { refreshUpcoming() }
    }

    /// A timer that ran out while the music was paused must not stop what the user starts next.
    @discardableResult
    private func dropExpiredSleepTimer() -> Bool {
        guard case .at(let date) = sleepTimer, date <= Date() else { return false }
        sleepTimer = nil
        return true
    }

    private func checkSleepTimer() {
        guard case .at(let date) = sleepTimer, intendsToPlay else { return }
        let remaining = date.timeIntervalSinceNow
        if remaining <= 0 {
            sleepTimer = nil
            pause()
            // The volume comes back with the next `resume`, so nothing is heard after the fade.
        } else if remaining < Self.fadeDuration {
            applyVolume()
        }
    }

    /// Volume leveling for each song, and lower and lower during the last seconds of the sleep timer.
    public func applyVolume() {
        for (track, item) in [(engine.current, queue.current), (engine.next, queue.nextAutomatic)] {
            if let track, let item, track.itemID == item.id { engine.setVolume(hooks.volume(item.song), of: track) }
        }
        var volume: Float = 1
        if case .at(let date) = sleepTimer {
            volume = Float(min(1, max(0, date.timeIntervalSinceNow / Self.fadeDuration)))
        }
        engine.volume = volume
    }

    public func applyEqualizer(_ equalizer: Equalizer) {
        engine.setEqualizer(equalizer)
    }

    private var lyricsOffset: TimeInterval { currentSong.map(hooks.lyricsOffset) ?? 0 }

    /// Where the music is right now. The clock only follows it four times a second.
    var position: TimeInterval { engine.position }

    /// The moment of the song for the lyrics, with the correction for this song.
    public var lyricsTime: TimeInterval {
        let isSettled = pendingSeek == nil && engine.current?.itemID == queue.current?.id
        return (isSettled ? position : pendingSeek ?? clock.time) + Self.lyricsLead + lyricsOffset
    }

    public func lyricsTimingChanged() {
        updateLyricIndex()
    }

    public func reloadArtwork() {
        guard let item = queue.current else { return }
        Task {
            guard let fresh = await hooks.artwork(item.song), queue.current?.id == item.id else { return }
            artwork = fresh
            nowPlaying.refresh()
        }
    }

    // MARK: Engine

    private func makeTrack(_ item: QueueItem) -> AudioPipeline.Track? {
        hooks.url(item.song).map { AudioPipeline.Track(itemID: item.id, url: $0, volume: hooks.volume(item.song)) }
    }

    private func resetFailures() {
        consecutiveFailures = 0
        retriedItem = nil
    }

    private func isStale(_ track: AudioPipeline.Track, for queued: QueueItem) -> Bool {
        let old = track.url
        guard !old.isFileURL, let new = hooks.url(queued.song) else { return false }
        return new.isFileURL || old.scheme != new.scheme || old.host != new.host || old.port != new.port
    }

    private func startByCommand(at position: TimeInterval = 0) {
        resetFailures()
        dropExpiredSleepTimer()
        startCurrent(play: true, at: position)
    }

    private func startCurrent(play: Bool, at position: TimeInterval = 0) {
        stopSearching()
        stopWaiting()
        startCount += 1
        pendingSeek = nil
        reportedSubmission = nil
        clock.time = position
        clock.duration = TimeInterval(queue.current?.song.duration ?? 0)
        failure = nil
        guard let current = queue.current else {
            engine.replace(with: nil)
            isPlaying = false
            nowPlaying.clear()
            return
        }
        guard let track = makeTrack(current) else {
            engine.replace(with: nil)
            if play, hooks.canReturn() {
                wantsToPlay = true
                trackChanged()
                clock.time = position
                waitForConnection()
                return
            }
            failure = String(localized: "This song is not available offline.")
            wantsToPlay = false
            trackChanged()
            return
        }
        // Commands drop an expired timer before they get here. One that is still set ran out while the song was loading.
        let play = play && !dropExpiredSleepTimer()
        wantsToPlay = play
        if !play { engine.pause() }
        engine.replace(with: track, at: position)
        refreshUpcoming()
        applyVolume()
        if play {
            AudioSessionBridge.activate()
            engine.play()
        }
        trackChanged()
    }

    private func refreshUpcoming() {
        guard let current = engine.current, current.itemID == queue.current?.id else { return }
        let upcoming = sleepTimer == .endOfSong ? nil : queue.nextAutomatic
        let track = upcoming.flatMap(makeTrack)
        // The start of the same song from the same place may be on its way to the output, so it is left alone.
        if track != nil, let upcoming, let next = engine.next, next.itemID == upcoming.id, !isStale(next, for: upcoming) { return }
        if track != nil || engine.next != nil { engine.setNext(track) }
    }

    private func trackEnded(_ track: AudioPipeline.Track) {
        guard track.itemID == queue.current?.id else { return }
        resetFailures()
        submitIfNeeded(force: true)
        let stopsHere = sleepTimer == .endOfSong
        if stopsHere {
            sleepTimer = nil
            wantsToPlay = false
            engine.pause()
        }
        guard queue.advance(automatic: true) != nil else {
            guard !stopsHere, search != nil else { return finishQueue() }
            isAwaitingMore = true
            isBuffering = true
            AudioSessionBridge.holdBackgroundTime()
            return
        }
        if stopsHere {
            startCurrent(play: false)
            return
        }
        reportedSubmission = nil
        clock.time = 0
        clock.duration = TimeInterval(queue.current?.song.duration ?? 0)
        guard let next = engine.current, next.itemID == queue.current?.id else {
            startCurrent(play: wantsToPlay)
            return
        }
        refreshUpcoming()
        trackChanged()
    }

    private func finishQueue() {
        stopSearching()
        wantsToPlay = false
        engine.pause()
        clock.time = 0
        pendingSeek = 0
        engine.replace(with: nil)
        isPlaying = false
        isBuffering = false
        nowPlaying.refresh()
        persist(force: true)
    }

    // MARK: Similar music

    /// During the last song of the queue, looks for music that can go on after it.
    private func searchForMore() {
        guard search == nil, let current = queue.current, queue.upNext.isEmpty, queue.repeatMode == .off, sleepTimer != .endOfSong,
              lastWanted != current.id, Date() >= nextSearch, queue.radioID != nil || hooks.keepsPlaying() else { return }
        let more = hooks.more
        search = Task { [weak self] in
            let songs = await more(current.song)
            guard let self, !Task.isCancelled else { return }
            search = nil
            nextSearch = songs == nil ? Date(timeIntervalSinceNow: 20) : .distantPast
            // Something else may have joined the queue in the meantime.
            guard queue.current?.id == current.id, queue.upNext.isEmpty else { return goOnAfterSearch() }
            if let songs, songs.isEmpty { lastWanted = current.id }
            queue.suggest(songs ?? [])
            if !isAwaitingMore { refreshUpcoming() }
            if songs?.isEmpty == false { persist(force: true) }
            goOnAfterSearch()
        }
    }

    private func goOnAfterSearch() {
        guard isAwaitingMore else { return }
        if queue.advance(automatic: true) != nil { startCurrent(play: true) } else { finishQueue() }
    }

    private func stopSearching() {
        search?.cancel()
        search = nil
        nextSearch = .distantPast
        guard isAwaitingMore else { return }
        isAwaitingMore = false
        AudioSessionBridge.releaseBackgroundTime()
    }

    /// A next song that fails is tried once more when it is its turn.
    private func trackFailed(_ track: AudioPipeline.Track) {
        let id = track.itemID
        guard track === engine.current, id == queue.current?.id else { return }
        if retriedItem != id {
            retriedItem = id
            guard let song = currentSong else { return }
            let start = startCount
            Task {
                let isConnected = await hooks.prepareRetry(song)
                // A command or a new address in the meantime has already started something else.
                guard retriedItem == id, queue.current?.id == id, startCount == start else { return }
                if isConnected || !wantsToPlay || !hooks.canReturn() {
                    startCurrent(play: wantsToPlay, at: clock.time)
                } else {
                    waitForConnection()
                }
            }
            return
        }
        consecutiveFailures += 1
        if consecutiveFailures < 3, queue.advance() != nil {
            startCurrent(play: wantsToPlay)
        } else {
            pause()
        }
        failure = String(localized: "Playback failed for this song.")
    }

    private func trackStalled(_ track: AudioPipeline.Track) {
        guard let current = queue.current, track.itemID == current.id else { return }
        if isStale(track, for: current) {
            startCurrent(play: wantsToPlay, at: clock.time)
        } else if wantsToPlay, !isWaitingForConnection {
            // Often the rest of the song arrives a moment later by itself.
            waitForConnection(after: 8)
        }
    }

    /// Asks for the server again and again, and goes on from the same place when it answers.
    /// When that takes long and a later song of the queue is on the device, that one plays instead of silence.
    private func waitForConnection(after delay: TimeInterval = 3) {
        guard let current = queue.current else { return }
        stopWaiting()
        // Without a source nothing can come by itself. After a stall the engine may still get the rest.
        if engine.current?.hasFailed != false { showWaiting() }
        AudioSessionBridge.holdBackgroundTime()
        reconnection = Task { [weak self] in
            let start = Date()
            var delay = delay
            while true {
                try? await Task.sleep(for: .seconds(delay))
                guard let self, !Task.isCancelled, wantsToPlay, queue.current?.id == current.id else { return }
                if engine.status == .playing { return stopWaiting() }
                let isConnected = await hooks.prepareRetry(current.song)
                guard !Task.isCancelled else { return }
                if engine.status == .playing { return stopWaiting() }
                if isConnected {
                    retriedItem = nil
                    return startCurrent(play: true, at: clock.time)
                }
                showWaiting()
                if Date().timeIntervalSince(start) >= Self.patience, let next = queue.upNext.first(where: { self.hooks.isOnDevice($0.song) }) {
                    queue.jump(to: next.id)
                    return startByCommand()
                }
                delay = min(delay * 1.5, 20)
            }
        }
    }

    private func showWaiting() {
        guard !isWaitingForConnection else { return }
        isWaitingForConnection = true
        failure = String(localized: "No connection. The music goes on by itself when it is back.")
        nowPlaying.refresh()
    }

    private func stopWaiting() {
        guard reconnection != nil else { return }
        reconnection?.cancel()
        reconnection = nil
        isWaitingForConnection = false
        AudioSessionBridge.releaseBackgroundTime()
    }

    /// The whole song, or at least the next minute, is there.
    private var isWellBuffered: Bool {
        engine.status == .playing && engine.isLoaded(60, of: clock.duration)
    }

    private func syncStatus() {
        isPlaying = engine.status == .playing
        isBuffering = engine.status == .waiting
        ticker?.cancel()
        ticker = nil
        if isPlaying {
            let ticker = DispatchSource.makeTimerSource(queue: .main)
            ticker.schedule(deadline: .now(), repeating: Self.tickInterval, leeway: .milliseconds(20))
            ticker.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.tick() } }
            ticker.resume()
            self.ticker = ticker
        }
        nowPlaying.refresh()
    }

    private func tick() {
        checkSleepTimer()
        guard let track = engine.current, track.itemID == queue.current?.id, engine.status == .playing else { return }
        pendingSeek = nil
        let seconds = engine.position
        clock.time = seconds
        if let duration = engine.duration, duration > 0, abs(duration - clock.duration) > 0.5 {
            clock.duration = duration
            nowPlaying.refresh()
        }
        updateLyricIndex()
        awaitNextLine()
        submitIfNeeded(force: false)
        persist(force: false)
        searchForMore()
        // Not at once, so looking for something to hear does not fetch ten songs each time.
        if seconds > Self.fetchAheadDelay, Date().timeIntervalSince(lastFetchAhead) > Self.fetchAheadDelay, isWellBuffered {
            lastFetchAhead = Date()
            hooks.fetchAhead()
        }
    }

    /// A line that starts before the next tick comes at its own moment, or moving the words by a tenth of a second would often change nothing.
    private func awaitNextLine() {
        nextLine?.cancel()
        guard isPlaying, let wait = lyrics?.wait(at: clock.time + Self.lyricsLead + lyricsOffset), wait < Self.tickInterval else { return }
        nextLine = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait), tolerance: .milliseconds(10))
            guard let self, !Task.isCancelled, isPlaying, pendingSeek == nil, engine.current?.itemID == queue.current?.id else { return }
            updateLyricIndex(at: position)
        }
    }

    private func updateLyricIndex(at time: TimeInterval? = nil) {
        let index = lyrics?.lineIndex(at: (time ?? clock.time) + Self.lyricsLead + lyricsOffset)
        if index != lyricIndex {
            lyricIndex = index
            onLyricLineChange?()
        }
    }

    private func submitIfNeeded(force: Bool) {
        guard let current = queue.current, reportedSubmission != current.id else { return }
        let threshold = min(240, max(clock.duration / 2, 15))
        guard force ? clock.time >= 15 || clock.duration < 30 : clock.time >= threshold else { return }
        reportedSubmission = current.id
        hooks.report(current.song, true)
    }

    private func trackChanged() {
        nextLine?.cancel()
        lyricIndex = nil
        applyVolume()
        if let song = currentSong { hooks.report(song, false) }
        loadTrackExtras()
        nowPlaying.refresh()
        nowPlaying.refreshModes()
        persist(force: true)
        onTrackChange?()
    }

    private func loadTrackExtras() {
        trackTask?.cancel()
        guard let item = queue.current else {
            lyricsState = .idle
            artwork = nil
            return
        }
        lyricsState = .loading
        let hooks = hooks
        trackTask = Task { [weak self] in
            let versions = hooks.lyrics(item.song)
            async let artworkResult = hooks.artwork(item.song)
            let artwork = await artworkResult
            guard let self, !Task.isCancelled, self.queue.current?.id == item.id else { return }
            self.artwork = artwork
            self.nowPlaying.refresh()
            for await lyrics in versions {
                guard !Task.isCancelled, self.queue.current?.id == item.id else { return }
                self.lyricsState = lyrics.map { .loaded($0) } ?? .missing
                self.updateLyricIndex()
                self.onLyricLineChange?()
            }
        }
    }

    private func persist(force: Bool) {
        guard force || Date().timeIntervalSince(lastPersist) > 10 else { return }
        lastPersist = Date()
        if force { hooks.queueChanged() }
        hooks.persist(snapshot)
    }
}

extension AsyncStream {
    static func just(_ value: Element) -> AsyncStream {
        AsyncStream { continuation in
            continuation.yield(value)
            continuation.finish()
        }
    }
}
