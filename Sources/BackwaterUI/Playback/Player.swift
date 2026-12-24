import AVFoundation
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
        public var lyrics: (Song) async -> Lyrics? = { _ in nil }
        public var artwork: (Song) async -> LoadedArtwork? = { _ in nil }
        public var report: (Song, Bool) -> Void = { _, _ in }
        public var persist: (PlayerSnapshot) -> Void = { _ in }
        public var setStarred: (Song, Bool) -> Void = { _, _ in }
        public var isStarred: (Song) -> Bool = { _ in false }
        /// Runs before a song that failed is tried again, to find out whether another source is needed.
        public var prepareRetry: (Song) async -> Void = { _ in }
        public var volume: (Song) -> Float = { _ in 1 }
        public var lyricsOffset: () -> TimeInterval = { 0 }

        public init() {}
    }

    public private(set) var queue = PlayQueue()
    public private(set) var isPlaying = false
    public private(set) var isBuffering = false
    public private(set) var lyricsState: LyricsState = .idle
    public private(set) var lyricIndex: Int?
    public private(set) var artwork: LoadedArtwork?
    public private(set) var failure: String?
    public private(set) var sleepTimer: SleepTimer?
    public let clock = PlaybackClock()

    @ObservationIgnored public var hooks = Hooks()
    @ObservationIgnored public var isMuted = false { didSet { engine.isMuted = isMuted } }
    @ObservationIgnored public var onTrackChange: (() -> Void)?
    @ObservationIgnored public var nowPlayingSubtitleOverride: String? { didSet { nowPlaying.refresh() } }
    @ObservationIgnored public var onLyricLineChange: (() -> Void)?
    /// Shown instead of the cover in the car and on the lock screen, because iOS has one picture for both.
    /// With the real cover next to it as animated artwork, for the lock screen, karaoke went missing in the car.
    @ObservationIgnored public var nowPlayingArtworkOverride: CGImage? { didSet { nowPlaying.refresh() } }

    @ObservationIgnored private let engine = AVQueuePlayer()
    @ObservationIgnored private var itemIDs: [ObjectIdentifier: UUID] = [:]
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var tokens: [NSObjectProtocol] = []
    @ObservationIgnored private var wantsToPlay = false
    @ObservationIgnored private var reportedSubmission: UUID?
    @ObservationIgnored private var consecutiveFailures = 0
    @ObservationIgnored private var retriedItem: UUID?
    @ObservationIgnored private var statusObservations: [ObjectIdentifier: NSKeyValueObservation] = [:]
    @ObservationIgnored private var trackTask: Task<Void, Never>?
    @ObservationIgnored private var lastPersist = Date.distantPast
    @ObservationIgnored private var pendingSeek: TimeInterval?
    @ObservationIgnored private static let fadeDuration: TimeInterval = 8
    @ObservationIgnored private lazy var nowPlaying = NowPlayingCenter(player: self)

    public init() {
        engine.actionAtItemEnd = .advance
        engine.automaticallyWaitsToMinimizeStalling = true
        timeObserver = engine.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time.seconds) }
        }
        observations.append(engine.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.syncStatus() }
        })
        observations.append(engine.observe(\.currentItem, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.engineItemChanged() }
        })
        let center = NotificationCenter.default
        tokens.append(center.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] note in
            let item = note.object as? AVPlayerItem
            MainActor.assumeIsolated { self?.itemEnded(item) }
        })
        tokens.append(center.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] note in
            let item = note.object as? AVPlayerItem
            MainActor.assumeIsolated { self?.itemFailed(item) }
        })
        tokens.append(center.addObserver(forName: AVPlayerItem.playbackStalledNotification, object: nil, queue: .main) { [weak self] note in
            let item = note.object as? AVPlayerItem
            MainActor.assumeIsolated { self?.itemStalled(item) }
        })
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
        refreshUpcoming()
        guard wantsToPlay, let item = engine.currentItem, let current = queue.current,
              itemIDs[ObjectIdentifier(item)] == current.id, engine.timeControlStatus != .playing,
              isStale(item, for: current) else { return }
        startCurrent(play: true, at: clock.time)
    }

    // MARK: Queue commands

    public func play(_ songs: [Song], startAt index: Int = 0, shuffled: Bool = false) {
        guard !songs.isEmpty else { return }
        let mode = queue.repeatMode
        queue.replace(with: songs, startAt: index, shuffled: shuffled)
        queue.repeatMode = mode
        startByCommand()
    }

    public func playNext(_ songs: [Song]) {
        let wasEmpty = queue.isEmpty
        queue.playNext(songs)
        if wasEmpty { startByCommand() } else { refreshUpcoming() }
        persist(force: true)
    }

    public func playLast(_ songs: [Song]) {
        let wasEmpty = queue.isEmpty
        queue.append(songs)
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
        if losesCurrent { startCurrent(play: wantsToPlay) } else { refreshUpcoming() }
        persist(force: true)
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
        if engine.currentItem == nil || engine.currentItem?.status == .failed {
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
        wantsToPlay = false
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

    public func seek(to time: TimeInterval) {
        let target = min(max(time, 0), max(clock.duration - 0.5, 0))
        clock.time = target
        updateLyricIndex()
        guard engine.currentItem != nil else {
            pendingSeek = target
            return
        }
        engine.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in self?.nowPlaying.refresh() }
        }
    }

    /// Jumps to a line of the lyrics, taking the user's timing correction into account.
    public func seek(toLyric start: TimeInterval) {
        seek(to: start - hooks.lyricsOffset())
    }

    public func stop() {
        wantsToPlay = false
        setSleepTimer(nil)
        engine.pause()
        clearEngine()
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

    /// Volume leveling for the current song, lowered during the last seconds of the sleep timer.
    public func applyVolume() {
        var volume = currentSong.map(hooks.volume) ?? 1
        if case .at(let date) = sleepTimer {
            volume *= Float(min(1, max(0, date.timeIntervalSinceNow / Self.fadeDuration)))
        }
        engine.volume = volume
    }

    /// The position in the lyrics: a little early, so a line is there when it is sung.
    public var lyricTime: TimeInterval { clock.time + 0.15 + hooks.lyricsOffset() }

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

    private func makeItem(_ item: QueueItem) -> AVPlayerItem? {
        guard let url = hooks.url(item.song) else { return nil }
        let playerItem = AVPlayerItem(url: url)
        itemIDs[ObjectIdentifier(playerItem)] = item.id
        statusObservations[ObjectIdentifier(playerItem)] = playerItem.observe(\.status, options: [.new]) { [weak self] observed, _ in
            guard observed.status == .failed else { return }
            Task { @MainActor in self?.itemFailed(observed) }
        }
        return playerItem
    }

    private func forget(_ item: AVPlayerItem) {
        // A request to a server that does not answer would hold back every later one.
        item.asset.cancelLoading()
        itemIDs[ObjectIdentifier(item)] = nil
        statusObservations[ObjectIdentifier(item)] = nil
    }

    private func clearEngine() {
        engine.items().forEach(forget)
        engine.removeAllItems()
        itemIDs.removeAll()
        statusObservations.removeAll()
    }

    private func resetFailures() {
        consecutiveFailures = 0
        retriedItem = nil
    }

    private func isStale(_ item: AVPlayerItem, for queued: QueueItem) -> Bool {
        guard let old = (item.asset as? AVURLAsset)?.url, !old.isFileURL, let new = hooks.url(queued.song) else { return false }
        return new.isFileURL || old.scheme != new.scheme || old.host != new.host || old.port != new.port
    }

    private func startByCommand() {
        resetFailures()
        dropExpiredSleepTimer()
        startCurrent(play: true)
    }

    private func startCurrent(play: Bool, at position: TimeInterval = 0) {
        clearEngine()
        pendingSeek = nil
        reportedSubmission = nil
        clock.time = position
        clock.duration = TimeInterval(queue.current?.song.duration ?? 0)
        failure = nil
        guard let current = queue.current else {
            isPlaying = false
            nowPlaying.clear()
            return
        }
        guard let item = makeItem(current) else {
            failure = String(localized: "This song is not available offline.")
            wantsToPlay = false
            trackChanged()
            return
        }
        engine.insert(item, after: nil)
        if position > 0 {
            engine.seek(to: CMTime(seconds: position, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        }
        refreshUpcoming()
        // Commands drop an expired timer before they get here. One that is still set ran out while the song was loading.
        let play = play && !dropExpiredSleepTimer()
        wantsToPlay = play
        applyVolume()
        if play {
            AudioSessionBridge.activate()
            engine.play()
        } else {
            // The engine may still be waiting to play the item that was replaced.
            engine.pause()
        }
        trackChanged()
    }

    private func refreshUpcoming() {
        let items = engine.items()
        guard let currentID = queue.current?.id,
              let anchorIndex = items.firstIndex(where: { itemIDs[ObjectIdentifier($0)] == currentID }) else { return }
        for item in items[(anchorIndex + 1)...] {
            engine.remove(item)
            forget(item)
        }
        guard sleepTimer != .endOfSong else { return }
        if let upcoming = queue.nextAutomatic, let item = makeItem(upcoming) {
            engine.insert(item, after: items[anchorIndex])
        }
    }

    private func ensureUpcoming() {
        let items = engine.items()
        guard let currentID = queue.current?.id,
              let anchorIndex = items.firstIndex(where: { itemIDs[ObjectIdentifier($0)] == currentID }) else { return }
        if anchorIndex == items.count - 1 { refreshUpcoming() }
    }

    private func itemEnded(_ item: AVPlayerItem?) {
        guard let item, let id = itemIDs[ObjectIdentifier(item)], id == queue.current?.id else { return }
        forget(item)
        resetFailures()
        submitIfNeeded(force: true)
        let stopsHere = sleepTimer == .endOfSong
        if stopsHere {
            sleepTimer = nil
            wantsToPlay = false
            engine.pause()
        }
        guard queue.advance(automatic: true) != nil else {
            wantsToPlay = false
            engine.pause()
            clock.time = 0
            pendingSeek = 0
            engine.removeAllItems()
            isPlaying = false
            nowPlaying.refresh()
            persist(force: true)
            return
        }
        if stopsHere {
            startCurrent(play: false)
            return
        }
        reportedSubmission = nil
        clock.time = 0
        clock.duration = TimeInterval(queue.current?.song.duration ?? 0)
        let currentID = queue.current?.id
        guard engine.items().contains(where: { itemIDs[ObjectIdentifier($0)] == currentID }) else {
            startCurrent(play: wantsToPlay)
            return
        }
        ensureUpcoming()
        trackChanged()
    }

    private func itemFailed(_ item: AVPlayerItem?) {
        guard let item, let id = itemIDs[ObjectIdentifier(item)] else { return }
        guard id == queue.current?.id else {
            engine.remove(item)
            forget(item)
            return
        }
        if retriedItem != id {
            retriedItem = id
            guard let song = currentSong else { return }
            Task {
                await hooks.prepareRetry(song)
                // A command given in the meantime has already started something else.
                guard retriedItem == id, queue.current?.id == id else { return }
                startCurrent(play: wantsToPlay, at: clock.time)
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

    private func itemStalled(_ item: AVPlayerItem?) {
        guard let item, let current = queue.current, itemIDs[ObjectIdentifier(item)] == current.id,
              isStale(item, for: current) else { return }
        startCurrent(play: wantsToPlay, at: clock.time)
    }

    private func engineItemChanged() {
        guard let current = queue.current, let item = engine.currentItem else { return }
        let id = itemIDs[ObjectIdentifier(item)]
        if id == current.id {
            ensureUpcoming()
        } else if let id, id != queue.nextAutomatic?.id {
            startCurrent(play: wantsToPlay)
        }
    }

    private func syncStatus() {
        isPlaying = engine.timeControlStatus == .playing
        isBuffering = engine.timeControlStatus == .waitingToPlayAtSpecifiedRate
        nowPlaying.refresh()
    }

    private func tick(_ seconds: TimeInterval) {
        checkSleepTimer()
        guard seconds.isFinite, engine.currentItem != nil, pendingSeek == nil || engine.timeControlStatus == .playing else { return }
        pendingSeek = nil
        if let item = engine.currentItem, itemIDs[ObjectIdentifier(item)] != queue.current?.id { return }
        clock.time = seconds
        if let duration = engine.currentItem?.duration.seconds, duration.isFinite, duration > 0, abs(duration - clock.duration) > 0.5 {
            clock.duration = duration
            nowPlaying.refresh()
        }
        if engine.currentItem?.status == .failed {
            itemFailed(engine.currentItem)
            return
        }
        updateLyricIndex()
        submitIfNeeded(force: false)
        persist(force: false)
    }

    private func updateLyricIndex() {
        let index = lyrics?.lineIndex(at: lyricTime)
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
            async let lyricsResult = hooks.lyrics(item.song)
            async let artworkResult = hooks.artwork(item.song)
            let artwork = await artworkResult
            guard let self, !Task.isCancelled, self.queue.current?.id == item.id else { return }
            self.artwork = artwork
            self.nowPlaying.refresh()
            let lyrics = await lyricsResult
            guard !Task.isCancelled, self.queue.current?.id == item.id else { return }
            self.lyricsState = lyrics.map { .loaded($0) } ?? .missing
            self.updateLyricIndex()
            self.onLyricLineChange?()
        }
    }

    private func persist(force: Bool) {
        guard force || Date().timeIntervalSince(lastPersist) > 10 else { return }
        lastPersist = Date()
        hooks.persist(PlayerSnapshot(queue: queue, position: clock.time))
    }
}
