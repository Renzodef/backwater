import AVFoundation
import BackwaterKit
import Testing
@testable import BackwaterUI

/// Plays without a sound and looks at what goes to the output.
@MainActor
@Suite(.serialized) struct AudioPipelineTests {
    /// What was delivered, on one time line. Later samples for the same moment take the place of earlier ones.
    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var parts: [(frame: Int, samples: [Float])] = []
        let rate: Double

        init(_ pipeline: AudioPipeline, rate: Double = 44100) {
            self.rate = rate
            pipeline.probe = { [weak self] time, samples, _ in
                guard let self else { return }
                lock.withLock { self.parts.append((Int((time.seconds * rate).rounded()), samples)) }
            }
        }

        var left: [Float] {
            lock.withLock {
                var line: [Float] = []
                for part in parts {
                    if line.count > part.frame { line.removeLast(line.count - part.frame) }
                    // A hole would show up as a jump.
                    line += [Float](repeating: 0, count: part.frame - line.count)
                    line += stride(from: 0, to: part.samples.count, by: 2).map { part.samples[$0] }
                }
                return line
            }
        }
    }

    private func eventually(_ seconds: Double = 8, _ condition: () -> Bool) async -> Bool {
        let limit = Date(timeIntervalSinceNow: seconds)
        while Date() < limit {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    private func makePipeline() -> AudioPipeline {
        let pipeline = AudioPipeline()
        pipeline.isMuted = true
        return pipeline
    }

    private func track(_ url: URL, volume: Float = 1) -> AudioPipeline.Track { AudioPipeline.Track(itemID: UUID(), url: url, volume: volume) }

    @Test(arguments: [("flac", kAudioFormatFLAC, Float(0.0001)), ("alac.m4a", kAudioFormatAppleLossless, 0.0001), ("aac.m4a", kAudioFormatMPEG4AAC, 0.05), ("wav", kAudioFormatLinearPCM, 0.0001)])
    func twoSongsAreOneStream(name: String, kind: AudioFormatID, tolerance: Float) async throws {
        let cut = 44100 + 1234
        let settings: [String: Any] = kind == kAudioFormatLinearPCM ? [:] : kind == kAudioFormatMPEG4AAC ? [AVFormatIDKey: kind, AVEncoderBitRateKey: 256_000] : [AVFormatIDKey: kind, AVEncoderBitDepthHintKey: 24]
        let first = track(try TestAudio.write("a.\(name)", from: 0, frames: cut, settings: settings))
        let second = track(try TestAudio.write("b.\(name)", from: cut, frames: 30000, settings: settings))
        let pipeline = makePipeline(), recorder = Recorder(pipeline)
        var ended: [UUID] = []
        pipeline.onEnd = { ended.append($0.itemID) }
        pipeline.replace(with: first)
        pipeline.setNext(second)
        pipeline.play()
        #expect(await eventually { ended.count == 2 })
        #expect(ended == [first.itemID, second.itemID])
        #expect(pipeline.current == nil && pipeline.status == .paused)
        let line = recorder.left
        #expect(line.count == cut + 30000)
        // The very first and last samples of a compressed recording have nothing to lean on.
        let worst = (2000..<line.count - 2000).map { abs(line[$0] - TestAudio.wave($0)) }.max() ?? 1
        #expect(worst < tolerance, "off by \(worst)")
    }

    @Test func theEqualizerChangesWhileMusicPlays() async throws {
        let song = track(try TestAudio.write("tone.wav", from: 0, frames: 44100 * 4))
        let pipeline = makePipeline(), recorder = Recorder(pipeline)
        pipeline.replace(with: song)
        pipeline.play()
        #expect(await eventually { pipeline.position > 0.5 })
        for gain in stride(from: -1.0, through: -12, by: -1) {
            var equalizer = Equalizer()
            for band in Equalizer.frequencies.indices { equalizer.setGain(gain, at: band) }
            pipeline.setEqualizer(equalizer)
            try await Task.sleep(for: .milliseconds(15))
        }
        let moment = pipeline.position
        #expect(await eventually { pipeline.position > moment + 1.2 })
        #expect(pipeline.status == .playing)
        pipeline.pause()
        let line = recorder.left
        // No step is larger than the wave itself makes.
        let steepest = (1..<line.count).map { abs(line[$0] - line[$0 - 1]) }.max() ?? 1
        let natural = (1..<44100).map { abs(TestAudio.wave($0) - TestAudio.wave($0 - 1)) }.max() ?? 0
        #expect(steepest <= natural * 1.02)
        let after = Int((moment + 0.6) * 44100)
        let quiet = line[after..<after + 8820].map(abs).max() ?? 1
        #expect(quiet < 0.2, "still at \(quiet)")
        #expect(line[1000..<20000].map(abs).max() ?? 0 > 0.35)
    }

    @Test func anotherNextSongTakesThePlaceOfTheOneDelivered() async throws {
        let cut = 44100
        let first = track(try TestAudio.write("a.wav", from: 0, frames: cut))
        let wrong = track(try TestAudio.write("wrong.wav", from: 500_000, frames: 44100))
        let right = track(try TestAudio.write("right.wav", from: cut, frames: 22050))
        let pipeline = makePipeline(), recorder = Recorder(pipeline)
        var ended: [UUID] = []
        pipeline.onEnd = { ended.append($0.itemID) }
        pipeline.replace(with: first)
        pipeline.setNext(wrong)
        pipeline.play()
        #expect(await eventually { recorder.left.count > cut + 4000 })
        #expect(pipeline.position < 0.9)
        pipeline.setNext(right)
        #expect(await eventually { ended.count == 2 })
        #expect(ended == [first.itemID, right.itemID])
        let line = recorder.left
        #expect(line.count == cut + 22050)
        #expect(line.indices.allSatisfy { abs(line[$0] - TestAudio.wave($0)) < 0.0001 })
    }

    @Test func jumpsToAnyPlaceAndKeepsTheNextSong() async throws {
        let first = track(try TestAudio.write("a.flac", from: 0, frames: 44100 * 5, settings: [AVFormatIDKey: kAudioFormatFLAC]))
        let second = track(try TestAudio.write("b.flac", from: 0, frames: 22050, settings: [AVFormatIDKey: kAudioFormatFLAC]))
        let pipeline = makePipeline()
        var ended = 0
        pipeline.onEnd = { _ in ended += 1 }
        pipeline.replace(with: first, at: 1)
        #expect(pipeline.position == 1)
        pipeline.setNext(second)
        pipeline.play()
        #expect(await eventually { pipeline.position > 1.3 })
        #expect(abs((pipeline.duration ?? 0) - 5) < 0.001)
        let recorder = Recorder(pipeline)
        pipeline.seek(to: 4.5)
        #expect(pipeline.position == 4.5)
        #expect(await eventually { ended == 2 })
        let line = recorder.left
        #expect(line.count == 22050 * 2)
        #expect(line.indices.allSatisfy { abs(line[$0] - TestAudio.wave($0 < 22050 ? 198_450 + $0 : $0 - 22050)) < 0.0001 })
    }

    @Test func pausesAndGoesOnFromTheSameMoment() async throws {
        let pipeline = makePipeline()
        pipeline.replace(with: track(try TestAudio.write("tone.wav", from: 0, frames: 44100 * 3)))
        pipeline.play()
        #expect(await eventually { pipeline.position > 0.4 })
        pipeline.pause()
        #expect(pipeline.status == .paused)
        let place = pipeline.position
        try await Task.sleep(for: .milliseconds(300))
        #expect(abs(pipeline.position - place) < 0.05)
        pipeline.play()
        #expect(await eventually { pipeline.position > place + 0.2 })
        pipeline.replace(with: nil)
        #expect(pipeline.current == nil && pipeline.position == 0)
    }

    @Test func surroundKeepsTheVoiceInTheMiddle() async throws {
        let url = try TestAudio.write("surround.wav", from: 0, frames: 44100, channels: 6)
        let decoder = try SongDecoder(#require(StoredSong(url)), turn: 0)
        var loudest: Float = 0
        while let samples = try decoder.next() { loudest = max(loudest, samples.map(abs).max() ?? 0) }
        #expect(loudest > 0.05)
        let mono = try SongDecoder(#require(StoredSong(TestAudio.write("mono.wav", from: 0, frames: 4410, channels: 1))), turn: 0)
        let samples = try #require(try mono.next())
        #expect((0..<1000).allSatisfy { abs(samples[$0 * 2] - TestAudio.wave($0)) < 0.0001 && samples[$0 * 2] == samples[$0 * 2 + 1] })
    }

    @Test func aFileThatIsNoMusicFails() async throws {
        let url = try TestAudio.makeFolder().appending(path: "broken.mp3")
        try Data(repeating: 7, count: 5000).write(to: url)
        let pipeline = makePipeline(), song = track(url)
        var failed: AudioPipeline.Track?
        pipeline.onFailure = { failed = $0 }
        pipeline.replace(with: song)
        pipeline.play()
        #expect(await eventually { failed === song })
        #expect(song.hasFailed)
    }

    // MARK: From a server

    private func play(_ file: URL, on server: FakeServer, count: Int, tolerance: Float = 0.0001, meanwhile: (AudioPipeline) async -> Void = { _ in }) async throws -> Int {
        let bytes = try Data(contentsOf: file)
        server.update { $0.songFile = bytes }
        let pipeline = makePipeline(), recorder = Recorder(pipeline)
        var ended = 0, failed = 0
        pipeline.onEnd = { _ in ended += 1 }
        pipeline.onFailure = { _ in failed += 1 }
        pipeline.replace(with: track(URL(string: server.url + "/rest/stream?id=a11")!))
        pipeline.play()
        await meanwhile(pipeline)
        #expect(await eventually { ended + failed > 0 })
        #expect(failed == 0)
        let line = recorder.left
        try #require(line.count == count)
        #expect((2000..<line.count - 2000).allSatisfy { abs(line[$0] - TestAudio.wave($0)) < tolerance })
        return server.count("stream")
    }

    @Test func aStreamComesOutLikeTheFile() async throws {
        let server = try await FakeServer()
        defer { withExtendedLifetime(server) {} }
        let flac = try TestAudio.write("a.flac", from: 0, frames: 50000, settings: [AVFormatIDKey: kAudioFormatFLAC])
        #expect(try await play(flac, on: server, count: 50000) == 1)
        let aac = try TestAudio.write("a.m4a", from: 0, frames: 50000, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVEncoderBitRateKey: 256_000])
        _ = try await play(aac, on: server, count: 50000, tolerance: 0.05)
    }

    @Test func aLargePictureInFrontOfTheMusicIsPassedOver() async throws {
        let server = try await FakeServer()
        defer { withExtendedLifetime(server) {} }
        // A tag as large as a picture in full resolution, then silence.
        let picture = 900_000
        let frame = Data([0xFF, 0xFB, 0x90, 0x00]) + Data(count: 413)
        let bytes = Data("ID3".utf8) + Data([3, 0, 0]) + Data([21, 14, 7, 0].map { UInt8(picture >> $0 & 0x7F) }) + Data(count: picture) + (0..<60).reduce(into: Data()) { all, _ in all += frame }
        server.update { $0.songFile = bytes; $0.bytesPerSecond = 600_000 }
        let pipeline = makePipeline(), recorder = Recorder(pipeline)
        var ended = 0, failed = 0
        pipeline.onEnd = { _ in ended += 1 }
        pipeline.onFailure = { _ in failed += 1 }
        pipeline.replace(with: track(URL(string: server.url + "/rest/stream?id=a11")!))
        pipeline.play()
        #expect(await eventually { ended + failed > 0 })
        #expect(failed == 0)
        #expect(recorder.left.count > 58 * 1152)
    }

    @Test func aConvertedStreamHasNoLengthAndNoParts() async throws {
        let server = try await FakeServer()
        defer { withExtendedLifetime(server) {} }
        server.update { $0.sendsWhileConverting = true }
        let flac = try TestAudio.write("a.flac", from: 0, frames: 50000, settings: [AVFormatIDKey: kAudioFormatFLAC])
        #expect(try await play(flac, on: server, count: 50000) == 1)
    }

    @Test func aConnectionThatBreaksIsOpenedAgain() async throws {
        let server = try await FakeServer()
        defer { withExtendedLifetime(server) {} }
        server.update { $0.connectionsToCut = 3 }
        let flac = try TestAudio.write("a.flac", from: 0, frames: 60000, settings: [AVFormatIDKey: kAudioFormatFLAC])
        #expect(try await play(flac, on: server, count: 60000) == 4)
    }

    @Test func aFarPlaceIsFetchedDirectly() async throws {
        let bytes = Data((0..<6_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31 >> 7) })
        let server = try await FakeServer()
        defer { withExtendedLifetime(server) {} }
        server.update { $0.songFile = bytes; $0.bytesPerSecond = 2_000_000 }
        let url = URL(string: server.url + "/rest/stream?id=a11")!
        let read = await Task.detached { () -> (Bool, Bool, TimeInterval, Bool) in
            guard let song = StreamedSong(url) else { return (false, false, 0, false) }
            defer { song.cancel() }
            var buffer = [UInt8](repeating: 0, count: 1000)
            func matches(_ position: Int) -> Bool {
                buffer.withUnsafeMutableBytes { song.read(at: Int64(position), count: 1000, into: $0.baseAddress!, turn: 0) } == 1000 && Data(buffer) == bytes[position..<position + 1000]
            }
            let first = matches(0), start = Date(), far = matches(5_900_000), waited = Date().timeIntervalSince(start)
            return (first, far, waited, matches(100_000))
        }.value
        #expect(read.0 && read.1 && read.3)
        #expect(read.2 < 1.5, "waited \(read.2)")
    }

    @Test func aJumpInAStreamDoesNotWaitForWhatIsBefore() async throws {
        let server = try await FakeServer()
        defer { withExtendedLifetime(server) {} }
        let file = try TestAudio.write("long.flac", from: 0, frames: 44100 * 60, settings: [AVFormatIDKey: kAudioFormatFLAC, AVEncoderBitDepthHintKey: 24])
        let bytes = try Data(contentsOf: file)
        #expect(bytes.count > 3_000_000)
        // The whole song would take ten seconds.
        server.update { $0.songFile = bytes; $0.bytesPerSecond = bytes.count / 10 }
        let pipeline = makePipeline(), recorder = Recorder(pipeline)
        var ended = false
        pipeline.onEnd = { _ in ended = true }
        pipeline.replace(with: track(URL(string: server.url + "/rest/stream?id=a11")!))
        pipeline.play()
        #expect(await eventually { pipeline.position > 0.1 })
        let start = Date(), before = recorder.left.count
        pipeline.seek(to: 58.5)
        #expect(await eventually { pipeline.position > 58.6 })
        #expect(Date().timeIntervalSince(start) < 3)
        #expect(await eventually { ended })
        #expect(before > 0)
        let line = recorder.left
        #expect(line.count == 66150)
        #expect(line.indices.allSatisfy { abs(line[$0] - TestAudio.wave(44100 * 117 / 2 + $0)) < 0.0001 })
    }

    @Test func aRefusalIsAFailure() async throws {
        let server = try await FakeServer()
        defer { withExtendedLifetime(server) {} }
        server.update { $0.isDown = true }
        let pipeline = makePipeline(), song = track(URL(string: server.url + "/rest/stream?id=a11")!)
        var failures = 0
        pipeline.onFailure = { _ in failures += 1 }
        pipeline.replace(with: song)
        pipeline.play()
        #expect(await eventually { failures > 0 })
        pipeline.pause()
        pipeline.play()
        try await Task.sleep(for: .milliseconds(200))
        #expect(failures == 1)
    }
}
