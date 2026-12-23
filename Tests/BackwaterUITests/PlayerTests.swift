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

    @Test func movesLyricsByTheChosenOffset() async throws {
        let server = try await FakeServer()
        server.update { $0.songSeconds = 8 }
        let model = try await signedIn(server)
        let songs = try await downloadedSongs(model)
        model.player.play(songs)
        #expect(await eventually { model.player.lyrics != nil && model.player.clock.duration > 0 })
        model.player.pause()
        model.player.seek(to: 0.5)
        #expect(model.player.lyricIndex == 0)
        model.preferences.lyricsOffset = 1
        model.player.lyricsTimingChanged()
        #expect(model.player.lyricIndex == 1)
        model.preferences.lyricsOffset = -1
        model.player.seek(toLyric: 1)
        #expect(abs(model.player.clock.time - 2) < 0.01)
        #expect(model.player.lyricIndex == 1)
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
