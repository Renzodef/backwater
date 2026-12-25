import BackwaterKit
import Foundation
import Testing
@testable import BackwaterUI

@MainActor
@Suite(.serialized) struct PlayerTests: AppModelTesting {
    private func downloadedSongs(_ model: AppModel) async throws -> [Song] {
        await model.download(album: Album(id: "a1", name: "Album a1"))
        #expect(await eventually { model.downloads.index.count == 2 })
        return model.downloads.index.songs(inAlbum: "a1").sorted { $0.id < $1.id }
    }

    @Test func sleepTimerStopsAtTheEndOfTheSong() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        let songs = try await downloadedSongs(model)
        model.player.play(songs)
        #expect(await eventually { model.player.isPlaying })
        model.player.setSleepTimer(.endOfSong)
        #expect(await eventually { model.player.currentSong?.id == "a12" })
        try await Task.sleep(for: .milliseconds(700))
        #expect(!model.player.isPlaying)
        #expect(model.player.clock.time < 0.3)
        #expect(model.player.sleepTimer == nil)
        model.player.resume()
        #expect(await eventually { model.player.isPlaying && model.player.clock.time > 0.2 })
        model.player.stop()
    }

    @Test func sleepTimerPausesAtTheChosenTime() async throws {
        let server = try await FakeServer()
        server.update { $0.songSeconds = 8 }
        let model = try await signedIn(server)
        let songs = try await downloadedSongs(model)
        model.player.play(songs)
        #expect(await eventually { model.player.isPlaying })
        model.player.setSleepTimer(.at(Date(timeIntervalSinceNow: 1)))
        #expect(await eventually { !model.player.isPlaying })
        #expect(model.player.sleepTimer == nil)
        #expect(model.player.currentSong?.id == "a11")

        // A timer that runs out while paused does not stop what is played next.
        model.player.setSleepTimer(.at(Date(timeIntervalSinceNow: 0.2)))
        try await Task.sleep(for: .milliseconds(400))
        model.player.resume()
        #expect(model.player.sleepTimer == nil)
        #expect(await eventually { model.player.isPlaying })
        model.player.stop()
    }

    @Test func sleepTimerThatRunsOutDuringACallKeepsTheMusicOff() async throws {
        let server = try await FakeServer()
        server.update { $0.songSeconds = 8 }
        let model = try await signedIn(server)
        model.player.play(try await downloadedSongs(model))
        #expect(await eventually { model.player.isPlaying })
        model.player.setSleepTimer(.at(Date(timeIntervalSinceNow: 0.2)))
        model.player.pause()
        try await Task.sleep(for: .milliseconds(400))
        model.player.resumeAfterInterruption()
        try await Task.sleep(for: .milliseconds(400))
        #expect(!model.player.isPlaying)
        #expect(model.player.sleepTimer == nil)

        // Without an expired timer the music comes back.
        model.player.resumeAfterInterruption()
        #expect(await eventually { model.player.isPlaying })
        model.player.stop()
    }

    @Test func playsTheOriginalWhenTheServerCannotConvert() async throws {
        let server = try await FakeServer()
        server.update { $0.cannotConvert = true; $0.songSeconds = 8 }
        let model = try await signedIn(server)
        model.preferences.streamQuality = .high
        model.preferences.cellularQuality = .high
        model.player.play(try await model.library.albumDetail(id: "a1").songs)
        #expect(await eventually { model.player.isPlaying })
        #expect(model.player.currentSong?.id == "a11")
        #expect(model.player.failure == nil)
        model.player.stop()
    }

    @Test func playsTheOriginalWhileTheServerIsBusyConverting() async throws {
        let server = try await FakeServer()
        server.update { $0.isBusyConverting = true; $0.songSeconds = 8 }
        let model = try await signedIn(server)
        #expect(await eventually { server.count("stream") > 0 })
        try await Task.sleep(for: .milliseconds(200))
        #expect(model.preferences.serverConverts == nil)
        model.preferences.streamQuality = .high
        model.preferences.cellularQuality = .high
        model.player.play(try await model.library.albumDetail(id: "a1").songs)
        #expect(await eventually { model.player.isPlaying })
        #expect(model.player.currentSong?.id == "a11")
        #expect(!model.serverConverts)
        model.player.stop()

        server.update { $0.isBusyConverting = false }
        await model.sync(.automatic)
        #expect(await eventually { model.serverConverts })
    }

    @Test func continuesFromTheNewAddressWhenTheOldOneHangs() async throws {
        let old = try await FakeServer()
        let new = try await FakeServer()
        new.update { $0.songSeconds = 8 }
        let model = try await signedIn(old)
        let songs = try await model.library.albumDetail(id: "a1").songs
        #expect(await eventually { model.preferences.conversionChecked != nil })
        let before = old.count("stream")
        old.update { $0.delays["stream"] = 30 }
        model.player.play(songs)
        #expect(await eventually { old.count("stream") > before })
        try await model.updateAccount(remote: new.url, local: "", password: "")
        #expect(await eventually { model.player.isPlaying })
        model.player.stop()
    }

    @Test func sleepTimerThatRunsOutWhileLoadingKeepsTheMusicOff() async throws {
        let old = try await FakeServer()
        let new = try await FakeServer()
        new.update { $0.songSeconds = 8 }
        let model = try await signedIn(old)
        let songs = try await model.library.albumDetail(id: "a1").songs
        #expect(await eventually { model.preferences.conversionChecked != nil })
        let before = old.count("stream")
        old.update { $0.delays["stream"] = 30 }
        model.player.play(songs)
        #expect(await eventually { old.count("stream") > before })
        model.player.setSleepTimer(.at(Date(timeIntervalSinceNow: 0.2)))
        try await Task.sleep(for: .milliseconds(400))
        // The new address starts the song again, but the timer has run out.
        try await model.updateAccount(remote: new.url, local: "", password: "")
        try await Task.sleep(for: .milliseconds(1200))
        #expect(!model.player.isPlaying)
        #expect(model.player.clock.time < 0.1)
        #expect(model.player.sleepTimer == nil)
        model.player.resume()
        #expect(await eventually { model.player.isPlaying })
        model.player.stop()
    }

    @Test func movesTheWordsOfOneSong() async throws {
        let server = try await FakeServer()
        server.update { $0.songSeconds = 8 }
        let model = try await signedIn(server)
        let songs = try await downloadedSongs(model)
        model.player.play(songs)
        #expect(await eventually { model.player.lyrics != nil && model.player.clock.duration > 0 })
        model.player.pause()
        model.player.seek(to: 0.5)
        #expect(model.player.lyricIndex == 0)
        model.setLyricsOffset(1, for: songs[1])
        #expect(model.player.lyricIndex == 0)
        model.setLyricsOffset(1, for: songs[0])
        #expect(model.player.lyricIndex == 1)
        model.setLyricsOffset(-1, for: songs[0])
        model.player.seek(toLyric: 1)
        #expect(abs(model.player.clock.time - 2) < 0.01)
        #expect(model.player.lyricIndex == 1)
        model.player.stop()
    }

    @Test func theWordsFollowTheServer() async throws {
        let server = try await FakeServer()
        server.update { $0.songSeconds = 8; $0.lyrics = [(nil, "First"), (nil, "Second")] }
        let model = try await signedIn(server)
        let song = try await downloadedSongs(model)[0]
        await model.library.cacheLyrics(for: [song])
        #expect(await model.library.storedLyrics(for: song)?.isSynced == false)
        // The file on the server gets its times. The old words are there at once, the new ones take their place.
        server.update { $0.lyrics = [(0, "First"), (1000, "Second")]; $0.delays["getLyricsBySongId"] = 0.4 }
        model.player.play([song])
        #expect(await eventually { model.player.lyrics?.isSynced == false })
        #expect(await eventually { model.player.lyrics?.isSynced == true })
        // The copy of the download has followed, also when only that one is left.
        await model.clearLibraryData()
        #expect(await model.library.storedLyrics(for: song)?.isSynced == true)
        // Other times end the correction that was made for the old ones. The same times keep it.
        model.setLyricsOffset(1, for: song)
        model.player.play([song])
        try await Task.sleep(for: .seconds(0.8))
        #expect(model.preferences.lyricsOffset(for: song) == 1)
        server.update { $0.lyrics = [(500, "First"), (1500, "Second")] }
        model.player.play([song])
        #expect(await eventually { model.player.lyrics?.lines.first?.start == 0.5 })
        #expect(model.preferences.lyricsOffset(for: song) == 0)
        // Without an answer the copy stays.
        server.update { $0.broken = ["getLyricsBySongId"] }
        model.player.play([song])
        #expect(await eventually { model.player.lyrics?.lines.first?.start == 0.5 })
        try await Task.sleep(for: .seconds(0.8))
        #expect(model.player.lyrics != nil)
        server.update { $0.broken = []; $0.lyrics = [] }
        model.player.play([song])
        #expect(await eventually { if case .missing = model.player.lyricsState { true } else { false } })
        #expect(await model.library.storedLyrics(for: song) == nil)
        model.player.stop()
    }

    @Test func aLineComesAtItsOwnMoment() async throws {
        let server = try await FakeServer()
        server.update { $0.songSeconds = 8 }
        let model = try await signedIn(server)
        let songs = try await downloadedSongs(model)
        // The second line is due between two ticks of the clock.
        model.setLyricsOffset(-0.2, for: songs[0])
        var changes: [TimeInterval] = []
        model.player.onLyricLineChange = { if model.player.lyricIndex == 1 { changes.append(model.player.position) } }
        model.player.play(songs)
        #expect(await eventually { !changes.isEmpty })
        let moment = try #require(changes.first)
        #expect(moment >= 1.049 && moment < 1.15, "came at \(moment)")
        try await Task.sleep(for: .milliseconds(400))
        #expect(changes.count == 1)
        model.player.stop()
    }

    @Test func addsSongsNextOrAtTheEndAndRemovesSeveral() async throws {
        let server = try await FakeServer()
        server.update { $0.songSeconds = 30 }
        let model = try await signedIn(server)
        func queued() -> [String] { model.player.queue.items.map(\.song.id) }
        func items(_ ids: String...) -> Set<UUID> { Set(model.player.queue.items.filter { ids.contains($0.song.id) }.map(\.id)) }
        let first = await model.songs(of: Album(id: "a1", name: "Album a1"))
        let second = await model.songs(of: Album(id: "a2", name: "Album a2"))
        #expect(first.map(\.id) == ["a11", "a12"] && second.map(\.id) == ["a21", "a22"])

        // An empty queue starts at once and needs no message.
        #expect(model.enqueue(first, .last))
        #expect(model.library.notice == nil)
        #expect(model.player.currentSong?.id == "a11")
        #expect(model.enqueue([second[0]], .last))
        #expect(model.library.notice != nil)
        model.enqueue([second[1]], .next)
        #expect(queued() == ["a11", "a22", "a12", "a21"])
        #expect(!model.enqueue([], .next))
        #expect(queued().count == 4)

        model.player.moveUpNext(items("a22", "a12"), to: .last)
        #expect(queued() == ["a11", "a21", "a22", "a12"])
        model.player.remove(items("a21", "a12"))
        #expect(queued() == ["a11", "a22"])
        #expect(model.player.currentSong?.id == "a11")
        model.player.remove(items("a11"))
        #expect(model.player.currentSong?.id == "a22")
        model.player.stop()
    }

    /// Seconds are short here, so that nobody has to wait for them.
    private func hurry(fetchAhead: TimeInterval = 0.2, patience: TimeInterval = 20) {
        Player.fetchAheadDelay = fetchAhead
        Player.patience = patience
    }

    @Test func nextSongsPlayWithoutTheServer() async throws {
        let server = try await FakeServer()
        server.update { $0.songsPerAlbum = 5; $0.songSeconds = 3 }
        let model = try await signedIn(server)
        hurry()
        defer { Player.fetchAheadDelay = 5; Player.patience = 20; withExtendedLifetime(server) {} }
        let songs = try await model.library.albumDetail(id: "a1").songs
        model.player.play(songs)
        #expect(await eventually { songs.dropFirst().allSatisfy { model.songsAhead.file(for: $0) != nil } })
        server.update { $0.isDown = true }
        model.isReachable = false
        #expect(await eventually { model.player.currentSong?.id == "a13" && model.player.isPlaying })
        #expect(model.player.failure == nil)
        #expect(!model.downloads.index.contains("a12"))

        // Another album takes their place.
        server.update { $0.isDown = false }
        model.isReachable = true
        model.player.play(try await model.library.albumDetail(id: "a2").songs)
        #expect(await eventually { songs.allSatisfy { model.songsAhead.file(for: $0) == nil } })
        await model.signOut()
        #expect(!FileManager.default.fileExists(atPath: model.paths.songsAhead.path))
    }

    @Test func waitsForTheServerAndGoesOnWithTheSameSong() async throws {
        let server = try await FakeServer()
        server.update { $0.songsPerAlbum = 5; $0.songSeconds = 3 }
        let model = try await signedIn(server)
        hurry(fetchAhead: 100)
        defer { Player.fetchAheadDelay = 5; withExtendedLifetime(server) {} }
        let songs = try await model.library.albumDetail(id: "a1").songs
        server.update { $0.isDown = true }
        model.player.play(songs)
        #expect(await eventually { model.player.isWaitingForConnection })
        #expect(model.player.currentSong?.id == "a11")
        #expect(!model.isReachable)
        server.update { $0.isDown = false }
        await model.refreshConnection()
        #expect(await eventually { model.player.isPlaying })
        #expect(model.player.currentSong?.id == "a11")
        #expect(!model.player.isWaitingForConnection)

        // Someone who stops the music does not want it to come back.
        server.update { $0.isDown = true }
        model.player.jump(to: model.player.queue.items[4].id)
        #expect(await eventually { model.player.isWaitingForConnection })
        model.player.pause()
        server.update { $0.isDown = false }
        await model.refreshConnection()
        try await Task.sleep(for: .milliseconds(500))
        #expect(!model.player.isPlaying && !model.player.isWaitingForConnection)
        model.player.stop()
    }

    @Test func playsALaterSongThatIsOnTheDeviceWhenTheServerStaysAway() async throws {
        let server = try await FakeServer()
        server.update { $0.songSeconds = 3 }
        let model = try await signedIn(server)
        hurry(fetchAhead: 100, patience: 0.1)
        defer { Player.fetchAheadDelay = 5; Player.patience = 20; withExtendedLifetime(server) {} }
        let stored = try await downloadedSongs(model)
        let missing = try await model.library.albumDetail(id: "a2").songs
        server.update { $0.isDown = true }
        model.player.play(missing + stored)
        #expect(await eventually { model.player.currentSong?.id == "a11" && model.player.isPlaying })
        model.player.stop()
    }

    @Test func musicGoesOnOnAnotherDevice() async throws {
        let server = try await FakeServer()
        defer { withExtendedLifetime(server) {} }
        server.update { $0.songsPerAlbum = 4; $0.songSeconds = 8 }
        let phone = try await signedIn(server)
        let mac = try await signedIn(server)
        phone.player.play(try await phone.library.albumDetail(id: "a1").songs, startAt: 2)
        #expect(await eventually { phone.player.isPlaying })
        phone.player.seek(to: 5)
        phone.player.pause()
        #expect(await eventually { server.savedPosition >= 4900 })
        await phone.lookForQueueElsewhere()
        #expect(phone.queueElsewhere == nil)

        // The app looks on its own too when the network changes, and then not again for a while.
        mac.lastQueueCheck = .distantPast
        await mac.lookForQueueElsewhere()
        #expect(mac.queueElsewhere?.song.id == "a13")
        #expect(mac.queueElsewhere?.songs.count == 4)
        #expect(mac.queueElsewhere?.place == ThisDevice.kind)
        mac.continueFromElsewhere()
        #expect(await eventually { mac.player.isPlaying })
        #expect(mac.player.currentSong?.id == "a13")
        #expect(mac.player.clock.time > 4.9)
        #expect(mac.queueElsewhere == nil)
        mac.player.pause()
        #expect(await eventually { !mac.hasQueueToShare })

        // What someone does not want is not offered again, and what they start here takes its place.
        #expect(await eventually { server.savedClient.hasSuffix(mac.preferences.deviceTag) })
        phone.lastQueueCheck = .distantPast
        await phone.lookForQueueElsewhere()
        #expect(phone.queueElsewhere != nil)
        phone.player.resume()
        phone.player.next()
        #expect(phone.queueElsewhere == nil)
        phone.player.stop()
        mac.player.stop()
    }

    /// A server without a play history hides that switch, so the queue must not depend on it.
    @Test func sharesTheQueueWithThePlayHistoryOff() async throws {
        let server = try await FakeServer()
        defer { withExtendedLifetime(server) {} }
        let model = try await signedIn(server)
        model.preferences.scrobble = false
        model.player.play(try await model.library.albumDetail(id: "a1").songs)
        model.player.pause()
        #expect(await eventually { server.count("savePlayQueue") == 1 })
        #expect(server.count("scrobble") == 0)
        model.player.stop()
    }

    @Test func finishesQuietlyWhenTheModelIsGone() async throws {
        let server = try await FakeServer()
        server.update { $0.delays["getLyricsBySongId"] = 0.4; $0.delays["getCoverArt"] = 0.4 }
        var model: AppModel? = try await signedIn(server)
        let player = try #require(model?.player)
        weak let gone = model
        player.play([Song(id: "a11", title: "Song", albumId: "a1", coverArt: "cover-a1", suffix: "wav")])
        model = nil
        #expect(await eventually { gone == nil })
        try await Task.sleep(for: .seconds(0.6))
        player.hooks.setStarred(Song(id: "a11", title: "Song"), true)
        #expect(player.hooks.url(Song(id: "a11", title: "Song")) == nil)
        player.stop()
    }
}
