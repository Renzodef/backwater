import AVFoundation
import BackwaterKit
import Observation
#if os(watchOS)
import MediaPlayer
import UIKit
#endif

/// Plays the music that is on the watch.
@MainActor
@Observable
public final class WatchPlayer {
    public private(set) var queue = PlayQueue()
    public private(set) var isPlaying = false
    /// No headphones were chosen, or the system did not let the music start.
    public private(set) var couldNotStart = false

    @ObservationIgnored var file: (Song) -> URL? = { _ in nil }
    @ObservationIgnored var cover: (Song) async -> CGImage? = { _ in nil }
    /// A song was heard, at least for the most part.
    @ObservationIgnored var played: (Song) -> Void = { _ in }
    @ObservationIgnored private var counted: UUID?
    @ObservationIgnored private let engine = AVQueuePlayer()
    /// The songs handed to the engine: the current one, then the next one so that there is no gap between them.
    @ObservationIgnored private var loaded: [(item: AVPlayerItem, id: UUID)] = []
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var isPrepared = false
    @ObservationIgnored private var starting: Task<Void, Never>?

    public var current: Song? { queue.current?.song }
    public var time: TimeInterval { max(0, engine.currentTime().seconds.isFinite ? engine.currentTime().seconds : 0) }

    init() {
        observations = [
            engine.observe(\.currentItem) { [weak self] _, _ in Task { @MainActor in self?.itemChanged() } },
            engine.observe(\.timeControlStatus) { [weak self] _, _ in Task { @MainActor in self?.statusChanged() } },
        ]
    }

    // MARK: Commands

    public func play(_ songs: [Song], startAt index: Int = 0, shuffled: Bool = false) {
        let ready = songs.filter { file($0) != nil }
        guard !ready.isEmpty else { return }
        countIfHeard()
        let first = songs.indices.contains(index) ? ready.firstIndex { $0.id == songs[index].id } ?? 0 : 0
        queue.replace(with: ready, startAt: shuffled ? Int.random(in: ready.indices) : first, shuffled: shuffled)
        load()
        start()
    }

    public func toggle() {
        if isPlaying { pause() } else { resume() }
    }

    public func resume() {
        guard current != nil else { return }
        if engine.currentItem == nil { load() }
        start()
    }

    public func pause() {
        countIfHeard()
        starting?.cancel()
        engine.pause()
    }

    public func next() {
        countIfHeard()
        guard queue.advance() != nil else { return }
        load()
        start()
    }

    public func previous() {
        countIfHeard()
        if time < 3 { queue.goBack() }
        load()
        start()
    }

    func seek(to time: TimeInterval) {
        engine.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in self?.describe() }
        }
    }

    func stop() {
        countIfHeard()
        starting?.cancel()
        engine.pause()
        engine.removeAllItems()
        loaded = []
        queue = PlayQueue()
        describe()
    }

    /// Music that was removed from the watch cannot go on.
    func musicChanged() {
        if let current, file(current) == nil { stop() }
    }

    // MARK: Plays

    /// The same rule as on the iPhone: half of the song, or four minutes of a long one.
    private func countIfHeard() {
        guard let entry = queue.current, loaded.first?.id == entry.id, engine.currentItem != nil else { return }
        if time >= min(240, max(Double(entry.song.duration ?? 0) / 2, 15)) { count(entry) }
    }

    private func count(_ entry: QueueItem?) {
        guard let entry, counted != entry.id else { return }
        counted = entry.id
        played(entry.song)
    }

    // MARK: Engine

    private func load() {
        counted = nil
        engine.pause()
        engine.removeAllItems()
        loaded = []
        append(queue.current)
        append(queue.nextAutomatic)
    }

    private func append(_ entry: QueueItem?) {
        guard let entry, let url = file(entry.song) else { return }
        let item = AVPlayerItem(url: url)
        loaded.append((item, entry.id))
        engine.insert(item, after: nil)
    }

    /// The engine went on to the next song by itself, or it has none left.
    private func itemChanged() {
        guard let playing = engine.currentItem else {
            if let last = loaded.first, last.id == queue.current?.id { count(queue.current) }
            counted = nil
            loaded = []
            engine.pause()
            isPlaying = false
            describe()
            return
        }
        guard let index = loaded.firstIndex(where: { $0.item === playing }), index > 0 else { return describe() }
        count(queue.current)
        counted = nil
        loaded.removeFirst(index)
        queue.jump(to: loaded[0].id)
        append(queue.nextAutomatic)
        describe()
    }

    private func statusChanged() {
        isPlaying = engine.timeControlStatus != .paused && engine.currentItem != nil
        describe()
    }

    private func start() {
        couldNotStart = false
        starting?.cancel()
        starting = Task {
            prepare()
            // This is where the watch asks which headphones to use.
            guard await activateSession(), !Task.isCancelled else {
                couldNotStart = !Task.isCancelled
                return
            }
            engine.play()
        }
    }

    #if os(watchOS)
    private func activateSession() async -> Bool {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, policy: .longFormAudio)
            return try await session.activate()
        } catch {
            return false
        }
    }

    private func prepare() {
        guard !isPrepared else { return }
        isPrepared = true
        let center = MPRemoteCommandCenter.shared()
        func handle(_ command: MPRemoteCommand, _ action: @escaping @MainActor (WatchPlayer) -> Void) {
            command.addTarget { [weak self] _ in
                guard let self else { return .noActionableNowPlayingItem }
                Task { @MainActor in action(self) }
                return .success
            }
        }
        handle(center.playCommand) { $0.resume() }
        handle(center.pauseCommand) { $0.pause() }
        handle(center.togglePlayPauseCommand) { $0.toggle() }
        handle(center.nextTrackCommand) { $0.next() }
        handle(center.previousTrackCommand) { $0.previous() }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.seek(to: event.positionTime) }
            return .success
        }
    }

    /// Tells the system what plays, for the watch face and the Now Playing screen.
    private func describe() {
        guard isPrepared else { return }
        guard let song = current else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        let id = queue.current?.id
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: song.title, MPMediaItemPropertyPlaybackDuration: Double(song.duration ?? 0),
            MPNowPlayingInfoPropertyElapsedPlaybackTime: time, MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
        info[MPMediaItemPropertyArtist] = song.artist
        info[MPMediaItemPropertyAlbumTitle] = song.album
        info[MPMediaItemPropertyArtwork] = MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtwork]
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        Task {
            guard let image = await cover(song), id == queue.current?.id else { return }
            let picture = UIImage(cgImage: image)
            MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: picture.size) { _ in picture }
        }
    }
    #else
    private func activateSession() async -> Bool { true }
    private func prepare() { isPrepared = true }
    private func describe() {}
    #endif
}
