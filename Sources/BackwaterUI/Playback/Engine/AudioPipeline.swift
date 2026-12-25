import AVFoundation
import BackwaterKit

/// Plays songs as one stream of samples. The next song starts at the sample after the last one of the song before,
/// and the equalizer works on that stream, so nothing between two songs stops or starts.
///
/// Commands come from the main thread and take effect before they return. Everything else happens on `queue`.
final class AudioPipeline: @unchecked Sendable {
    enum Status: Sendable {
        case paused, waiting, playing
    }

    /// One song in the player.
    final class Track: @unchecked Sendable {
        let itemID: UUID
        let url: URL
        /// Known on the main thread as soon as the player is told.
        fileprivate(set) var hasFailed = false

        fileprivate var volume: Float
        fileprivate let work = DispatchQueue(label: "backwater.decoder", qos: .userInitiated)
        fileprivate var bytes: SongBytes?
        fileprivate var decoder: SongDecoder?
        fileprivate var turn = 0
        fileprivate var target: TimeInterval?
        fileprivate var isDecoding = false
        fileprivate var isComplete = false
        fileprivate var isBroken = false
        fileprivate var isReported = false
        fileprivate var isDropped = false
        fileprivate var chunks: [Chunk] = []
        fileprivate var duration: TimeInterval?
        /// The place in the song at `start` on the time line.
        fileprivate var offset: TimeInterval = 0
        fileprivate var start: CMTime?
        fileprivate var end: CMTime?

        init(itemID: UUID, url: URL, volume: Float = 1) {
            self.itemID = itemID
            self.url = url
            self.volume = volume
        }

        fileprivate var waitingSeconds: TimeInterval { chunks.reduce(0) { $0 + $1.duration } }
    }

    /// A tenth of a second before the equalizer. It is kept until it was heard, in case it has to be made again.
    fileprivate struct Chunk {
        let track: Track
        let samples: [Float]
        let sampleRate: Double
        /// Samples at the start that were heard already.
        var skipped = 0
        var time = CMTime.invalid
        var before = EqualizerFilter.Memory()
        var sound: Sound?

        var frames: Int { samples.count / 2 - skipped }
        var duration: TimeInterval { Double(frames) / sampleRate }
        var length: CMTime { AudioPipeline.time(frames: frames, at: sampleRate) }
    }

    fileprivate struct Sound: Equatable {
        var equalizer: Equalizer
        var volume: Float
        var sampleRate: Double
    }

    // MARK: Known on the main thread

    private(set) var current: Track?
    private(set) var next: Track?
    private(set) var status = Status.paused
    var onStatus: () -> Void = {}
    /// The song was heard to its end. `current` is the next one already, or nil.
    var onEnd: (Track) -> Void = { _ in }
    var onFailure: (Track) -> Void = { _ in }
    /// Nothing more of the song is there, and the rest is still on its way.
    var onStall: (Track) -> Void = { _ in }

    // MARK: Only on the queue

    private let queue = DispatchQueue(label: "backwater.audio", qos: .userInteractive)
    private var synchronizer = AVSampleBufferRenderSynchronizer()
    private var renderer = AVSampleBufferAudioRenderer()
    private var tracks: [Track] = []
    private var delivered: [Chunk] = []
    /// Where the next samples go on the time line.
    private var cursor = CMTime.zero
    private var memory = EqualizerFilter.Memory()
    private var filter: (sound: Sound, filter: EqualizerFilter)?
    private var equalizer = Equalizer()
    private var wantsToPlay = false
    private var isRunning = false
    private var isRequesting = false
    private var isFlushing = false
    private var flushID = 0
    /// Something else has changed since the flush began, so its result does not count.
    private var flushIsVoid = false
    private var soundChanged = false
    private var stalledAt: CMTime?
    private var timerTurn = 0
    private var level: Float = 1
    private var isSilent = false
    private var format: (sampleRate: Double, description: CMAudioFormatDescription)?
    private var tokens: [NSObjectProtocol] = []
    /// For tests: what goes to the output, and when.
    var probe: ((CMTime, [Float], Double) -> Void)?

    /// Every usual sample rate divides it, so the place of a sample is exact.
    private static let timescale: CMTimeScale = 705_600_000
    private static let ahead: TimeInterval = 20
    private static let swapDelay: TimeInterval = 0.15
    private static let fade: TimeInterval = 0.04

    fileprivate static func time(frames: Int, at sampleRate: Double) -> CMTime {
        let scale = Double(timescale) / sampleRate
        return CMTime(value: scale == scale.rounded() ? Int64(frames) * Int64(scale) : Int64((Double(frames) * scale).rounded()), timescale: timescale)
    }

    init() {
        queue.sync { connect() }
        let center = NotificationCenter.default
        tokens.append(center.addObserver(forName: .AVSampleBufferAudioRendererWasFlushedAutomatically, object: nil, queue: nil) { [weak self] note in
            let source = note.object as AnyObject?
            self?.queue.async { [weak self] in
                // Other headphones, for example. What was ahead is gone and has to be delivered again.
                guard let self, source === renderer else { return }
                redeliver()
            }
        })
        #if os(iOS)
        tokens.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: nil) { [weak self] _ in
            self?.queue.async { [weak self] in self?.reconnect() }
        })
        #endif
    }

    deinit {
        tokens.forEach(NotificationCenter.default.removeObserver)
        renderer.stopRequestingMediaData()
        synchronizer.rate = 0
        tracks.forEach { $0.bytes?.cancel() }
    }

    // MARK: Commands, on the main thread

    var volume: Float {
        get { queue.sync { level } }
        set { queue.sync { level = newValue; renderer.volume = newValue } }
    }

    var isMuted: Bool {
        get { queue.sync { isSilent } }
        set { queue.sync { isSilent = newValue; renderer.isMuted = newValue } }
    }

    /// Lets go of everything and starts with this song, as soon as `play()` is called.
    func replace(with track: Track?, at position: TimeInterval = 0) {
        current = track
        next = nil
        queue.sync {
            tracks.forEach(drop)
            tracks = track.map { [$0] } ?? []
            delivered = []
            rewindTimeLine()
            guard let track else { return }
            track.offset = max(0, position)
            track.target = position > 0 ? position : nil
            decode(track)
        }
        publish()
    }

    /// The song that follows without a gap, or nothing.
    func setNext(_ track: Track?) {
        guard let current else { return }
        next = track
        queue.sync {
            guard tracks.first === current else { return }
            let old = Array(tracks.dropFirst())
            old.forEach(drop)
            tracks = [current] + (track.map { [$0] } ?? [])
            if let first = delivered.first(where: { chunk in old.contains { $0 === chunk.track } }) {
                delivered.removeAll { chunk in old.contains { $0 === chunk.track } }
                memory = first.before
                flush(from: first.time)
            }
            prepareNext()
            request()
        }
    }

    func play() {
        queue.sync {
            wantsToPlay = true
            startIfReady()
        }
        publish()
    }

    func pause() {
        queue.sync {
            wantsToPlay = false
            stopClock()
        }
        publish()
    }

    func seek(to position: TimeInterval) {
        queue.sync {
            guard let track = tracks.first else { return }
            tracks.dropFirst().forEach(takeBack)
            delivered = []
            rewindTimeLine()
            track.chunks = []
            track.isComplete = false
            track.isBroken = false
            track.isReported = false
            track.start = nil
            track.end = nil
            track.offset = max(0, position)
            track.target = position
            track.turn += 1
            track.bytes?.interrupt(turn: track.turn)
            decode(track)
        }
        publish()
    }

    /// The bands may move while music plays. It is heard after a moment.
    func setEqualizer(_ value: Equalizer) {
        queue.sync {
            guard value != equalizer else { return }
            equalizer = value
            changeSound()
        }
    }

    func setVolume(_ volume: Float, of track: Track) {
        queue.sync {
            guard track.volume != volume else { return }
            track.volume = volume
            changeSound()
        }
    }

    /// Where the music that is heard right now is in its song.
    var position: TimeInterval {
        queue.sync {
            guard let track = tracks.first else { return 0 }
            guard let start = track.start else { return track.offset }
            return track.offset + max(0, min(synchronizer.currentTime(), track.end ?? cursor).seconds - start.seconds)
        }
    }

    var duration: TimeInterval? { queue.sync { tracks.first?.duration } }

    /// True when the rest of the song, or at least this many seconds, is there.
    func isLoaded(_ seconds: TimeInterval, of length: TimeInterval) -> Bool {
        let position = position
        return queue.sync {
            guard let track = tracks.first, let bytes = track.bytes else { return false }
            if track.isComplete || bytes.isComplete { return true }
            return length > 0 && Double(bytes.front) / Double(bytes.size) * length >= min(position + seconds, length - 1)
        }
    }

    // MARK: Decoding

    private func decode(_ track: Track) {
        guard !track.isDropped, !track.isDecoding, !track.isComplete, !track.isBroken else { return }
        let isCurrent = track === tracks.first
        guard track.waitingSeconds < (isCurrent ? Self.ahead : 3) else { return }
        track.isDecoding = true
        let turn = track.turn, target = track.target
        track.target = nil
        track.work.async { [weak self] in
            let result = Result { () throws -> ([Float]?, Double, TimeInterval?) in
                if track.bytes == nil {
                    guard let bytes: SongBytes = track.url.isFileURL ? StoredSong(track.url) : StreamedSong(track.url) else { throw PlaybackError.unreadable }
                    // The queue may want to stop the reading that starts now.
                    guard let self, self.queue.sync(execute: { () -> Bool in
                        bytes.interrupt(turn: track.turn)
                        track.bytes = bytes
                        if track.isDropped { bytes.cancel() }
                        return !track.isDropped
                    }) else { throw PlaybackError.interrupted }
                }
                guard let bytes = track.bytes else { throw PlaybackError.unreadable }
                if let decoder = track.decoder { decoder.turn = turn } else { track.decoder = try SongDecoder(bytes, turn: turn) }
                if let target { track.decoder = try track.decoder?.moved(to: target) }
                guard let decoder = track.decoder else { throw PlaybackError.unreadable }
                return (try decoder.next(), decoder.sampleRate, decoder.duration)
            }
            if case .failure = result { track.decoder = nil }
            self?.queue.async { [weak self] in self?.decoded(track, result, turn: turn, target: target) }
        }
    }

    private func decoded(_ track: Track, _ result: Result<([Float]?, Double, TimeInterval?), Error>, turn: Int, target: TimeInterval?) {
        track.isDecoding = false
        guard !track.isDropped else { return }
        guard turn == track.turn else {
            // Another place in the song is wanted by now.
            if track.target == nil { track.target = target }
            return decode(track)
        }
        switch result {
        case .success((let samples?, let sampleRate, let duration)):
            track.duration = duration
            track.chunks.append(Chunk(track: track, samples: samples, sampleRate: sampleRate))
        case .success((nil, _, let duration)):
            track.duration = duration
            track.isComplete = true
        case .failure:
            track.isBroken = true
            if track !== tracks.first {
                tracks.removeAll { $0 === track }
                drop(track)
                report(failure: track)
                return
            }
        }
        decode(track)
        prepareNext()
        request()
        startIfReady()
        if track.isBroken || track.isComplete { check() }
    }

    /// A song on the device is opened early. One on the server waits, because it may be on the device by then.
    private func prepareNext() {
        guard tracks.count > 1, let current = tracks.first else { return }
        if tracks[1].url.isFileURL ? current.isComplete || current.waitingSeconds > 2 : current.isComplete { decode(tracks[1]) }
    }

    private func drop(_ track: Track) {
        track.isDropped = true
        track.bytes?.cancel()
        track.chunks = []
    }

    // MARK: Delivering

    private func request() {
        guard !isRequesting, !isFlushing, !tracks.isEmpty else { return }
        isRequesting = true
        renderer.requestMediaDataWhenReady(on: queue) { [weak self] in self?.feed() }
    }

    private func stopRequesting() {
        guard isRequesting else { return }
        isRequesting = false
        renderer.stopRequestingMediaData()
    }

    private func feed() {
        guard isRequesting else { return }
        if renderer.status == .failed { return reconnect() }
        while renderer.isReadyForMoreMediaData {
            guard let chunk = takeChunk() else {
                stopRequesting()
                break
            }
            deliver(chunk)
        }
        check()
    }

    /// The next samples of the stream. Where a song ends, the one after it goes on.
    private func takeChunk() -> Chunk? {
        for track in tracks {
            if !track.chunks.isEmpty {
                let chunk = track.chunks.removeFirst()
                decode(track)
                return chunk
            }
            guard track.isComplete else { return nil }
            if track.end == nil {
                if track.start == nil { track.start = cursor }
                track.end = cursor
            }
        }
        return nil
    }

    private func deliver(_ source: Chunk) {
        var chunk = source
        let track = chunk.track
        let sound = Sound(equalizer: equalizer, volume: track.volume, sampleRate: chunk.sampleRate)
        let last = delivered.last
        if let last, last.sampleRate != chunk.sampleRate { memory = EqualizerFilter.Memory() }
        chunk.before = memory
        chunk.time = cursor
        var samples = chunk.samples
        filter(for: sound).process(&samples, memory: &memory)
        if let last, let old = last.sound, last.track === track, old != sound, old.sampleRate == sound.sampleRate {
            // From the old sound to the new one within a moment, or it would click.
            var before = chunk.samples, memory = chunk.before
            EqualizerFilter(old.equalizer, volume: old.volume, sampleRate: old.sampleRate).process(&before, memory: &memory)
            let frames = min(chunk.frames, Int(Self.fade * chunk.sampleRate))
            for frame in 0..<frames {
                let part = Float(frame) / Float(frames)
                for index in [(chunk.skipped + frame) * 2, (chunk.skipped + frame) * 2 + 1] { samples[index] = before[index] + (samples[index] - before[index]) * part }
            }
        }
        chunk.sound = sound
        if chunk.skipped > 0 { samples.removeFirst(chunk.skipped * 2) }
        if track.start == nil { track.start = cursor }
        if !samples.isEmpty, let buffer = makeBuffer(samples, sampleRate: chunk.sampleRate, at: cursor) {
            renderer.enqueue(buffer)
            probe?(cursor, samples, chunk.sampleRate)
        }
        cursor = cursor + chunk.length
        let heard = synchronizer.currentTime() - CMTime(seconds: 1, preferredTimescale: 600)
        delivered.removeAll { $0.time + $0.length < heard }
        delivered.append(chunk)
    }

    private func filter(for sound: Sound) -> EqualizerFilter {
        if let filter, filter.sound == sound { return filter.filter }
        let made = EqualizerFilter(sound.equalizer, volume: sound.volume, sampleRate: sound.sampleRate)
        filter = (sound, made)
        return made
    }

    private func makeBuffer(_ samples: [Float], sampleRate: Double, at time: CMTime) -> CMSampleBuffer? {
        if format?.sampleRate != sampleRate {
            var stream = SongDecoder.format(sampleRate: sampleRate)
            var description: CMAudioFormatDescription?
            CMAudioFormatDescriptionCreate(allocator: nil, asbd: &stream, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &description)
            format = description.map { (sampleRate, $0) }
        }
        let size = samples.count * MemoryLayout<Float>.size
        var block: CMBlockBuffer?
        guard let format, CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: size, blockAllocator: nil, customBlockSource: nil, offsetToData: 0,
                                                             dataLength: size, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr, let block,
              samples.withUnsafeBytes({ CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: size) }) == noErr else { return nil }
        var buffer: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: format.description, sampleCount: samples.count / 2,
                                                             presentationTimeStamp: time, packetDescriptions: nil, sampleBufferOut: &buffer)
        return buffer
    }

    // MARK: Changing what was delivered

    private func changeSound() {
        guard !isFlushing else {
            soundChanged = true
            return
        }
        let soon = synchronizer.currentTime() + CMTime(seconds: Self.swapDelay, preferredTimescale: 600)
        guard let first = delivered.first(where: { $0.time >= soon }) else { return }
        flush(from: first.time)
    }

    /// Takes back what comes after this moment, while the music before it goes on.
    private func flush(from time: CMTime) {
        guard !isFlushing else {
            flushIsVoid = true
            return
        }
        stopRequesting()
        isFlushing = true
        flushIsVoid = false
        flushID += 1
        let id = flushID
        let done: @Sendable (Bool) -> Void = { [weak self] succeeded in
            self?.queue.async { [weak self] in
                guard let self, isFlushing, id == flushID else { return }
                isFlushing = false
                if succeeded, !flushIsVoid {
                    takeBack(from: time)
                    request()
                } else {
                    redeliver()
                }
                if soundChanged {
                    soundChanged = false
                    changeSound()
                }
            }
        }
        renderer.flush(fromSourceTime: time) { done($0) }
        queue.asyncAfter(deadline: .now() + 1) { done(false) }
    }

    private func takeBack(from time: CMTime) {
        let returned = delivered.filter { $0.time >= time }
        delivered.removeAll { $0.time >= time }
        cursor = time
        if let first = returned.first { memory = first.before }
        for track in tracks {
            track.chunks.insert(contentsOf: returned.filter { $0.track === track }, at: 0)
            if let start = track.start, start >= time, !(track === tracks.first) { track.start = nil }
            if let end = track.end, end > time { track.end = nil }
        }
    }

    /// The samples of a song that were delivered but not heard go back to it.
    private func takeBack(_ track: Track) {
        track.chunks.insert(contentsOf: delivered.filter { $0.track === track }.map { chunk in
            var chunk = chunk
            chunk.skipped = 0
            return chunk
        }, at: 0)
        track.start = nil
        track.end = nil
    }

    /// Everything from now on once more, because the output has lost it.
    private func redeliver() {
        guard !isFlushing else {
            flushIsVoid = true
            return
        }
        stopRequesting()
        renderer.flush()
        let now = max(synchronizer.currentTime(), .zero)
        if let index = delivered.firstIndex(where: { $0.time + $0.length > now }) {
            let time = delivered[index].time
            let heard = max(0, Int((now - time).seconds * delivered[index].sampleRate))
            takeBack(from: time)
            if heard > 0, let track = tracks.first(where: { !$0.chunks.isEmpty }) {
                track.chunks[0].skipped += min(heard, track.chunks[0].frames)
                cursor = time + Self.time(frames: heard, at: track.chunks[0].sampleRate)
            }
        }
        request()
    }

    /// An empty time line at zero, for a song that starts or another place in it.
    private func rewindTimeLine() {
        stopRequesting()
        isRunning = false
        stalledAt = nil
        synchronizer.setRate(0, time: .zero)
        renderer.flush()
        flushIsVoid = true
        cursor = .zero
        memory = EqualizerFilter.Memory()
    }

    // MARK: Output

    private func connect() {
        renderer.volume = level
        renderer.isMuted = isSilent
        synchronizer.addRenderer(renderer)
    }

    /// The system has stopped the output. A new one goes on from the same moment.
    private func reconnect() {
        let now = max(synchronizer.currentTime(), .zero)
        stopRequesting()
        synchronizer.rate = 0
        synchronizer = AVSampleBufferRenderSynchronizer()
        renderer = AVSampleBufferAudioRenderer()
        isFlushing = false
        isRunning = false
        connect()
        synchronizer.setRate(0, time: now)
        redeliver()
        startIfReady()
    }

    // MARK: Clock

    private func startIfReady() {
        guard wantsToPlay, !isRunning, let track = tracks.first else { return }
        let now = stalledAt ?? synchronizer.currentTime()
        let ready = max(0, (cursor - now).seconds) + tracks.reduce(0) { $0 + $1.waitingSeconds }
        let needed = track.url.isFileURL ? 0.2 : stalledAt == nil ? 0.6 : 2
        guard ready >= needed || track.isComplete || track.isBroken && ready > 0 else { return }
        isRunning = true
        if let stalledAt { synchronizer.setRate(1, time: stalledAt) } else { synchronizer.rate = 1 }
        stalledAt = nil
        publishLater()
        check()
    }

    private func stopClock() {
        guard isRunning else { return }
        isRunning = false
        synchronizer.rate = 0
    }

    /// Looks whether a song has ended or the samples have run out, and comes back when that is due.
    private func check() {
        timerTurn += 1
        let now = synchronizer.currentTime()
        while isRunning, let track = tracks.first, let end = track.end, now >= end {
            tracks.removeFirst()
            drop(track)
            if tracks.isEmpty {
                wantsToPlay = false
                stopClock()
            }
            let following = tracks.first
            DispatchQueue.main.async { [weak self] in self?.ended(track, following: following) }
            prepareNext()
            if let following { decode(following) }
        }
        guard let track = tracks.first else { return }
        let hasRunOut = track.chunks.isEmpty && !track.isComplete && now >= cursor
        if hasRunOut, track.isBroken {
            stalledAt = cursor
            stopClock()
            report(failure: track)
            return
        }
        if hasRunOut, isRunning {
            stalledAt = cursor
            stopClock()
            publishLater()
            DispatchQueue.main.async { [weak self] in
                guard let self, track === current else { return }
                onStall(track)
            }
        }
        guard isRunning else { return }
        var due = track.end
        if due == nil, track.chunks.isEmpty { due = cursor }
        guard let due else { return }
        let turn = timerTurn
        queue.asyncAfter(deadline: .now() + max(0.002, (due - now).seconds), qos: .userInteractive, flags: .enforceQoS) { [weak self] in
            guard let self, turn == timerTurn else { return }
            check()
        }
    }

    // MARK: Telling the main thread

    private func ended(_ track: Track, following: Track?) {
        guard track === current else { return }
        current = following
        next = nil
        publish()
        onEnd(track)
    }

    private func report(failure track: Track) {
        guard !track.isReported else { return }
        track.isReported = true
        DispatchQueue.main.async { [weak self] in
            guard let self, track === current || track === next else { return }
            track.hasFailed = true
            if track === next { next = nil }
            publish()
            onFailure(track)
        }
    }

    private func publishLater() {
        DispatchQueue.main.async { [weak self] in self?.publish() }
    }

    private func publish() {
        let new: Status = queue.sync { !wantsToPlay || tracks.isEmpty ? .paused : isRunning ? .playing : .waiting }
        guard new != status else { return }
        status = new
        onStatus()
    }
}
