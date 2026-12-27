import BackwaterKit
import Foundation
import Testing
@testable import BackwaterUI

@MainActor
@Suite(.serialized) struct SimilarMusicPlaybackTests: AppModelTesting {
    private func playing(_ server: FakeServer, _ prepare: (AppModel) -> Void = { _ in }) async throws -> AppModel {
        let model = try await signedIn(server)
        prepare(model)
        model.player.play(try await model.library.albumDetail(id: "a1").songs, startAt: 1)
        #expect(await eventually { model.player.isPlaying })
        return model
    }

    @Test func goesOnWithSimilarMusic() async throws {
        let server = try await FakeServer()
        server.update { $0.similarSongs = ["a12", "a21"] }
        let model = try await playing(server)
        #expect(await eventually { model.player.queue.upNext.map(\.song.id) == ["a21"] })
        #expect(server.asked("getSimilarSongs") == ["a12"])
        #expect(await eventually { model.player.currentSong?.id == "a21" && model.player.isPlaying })
        // Nothing new is left, so the music ends.
        #expect(await eventually { !model.player.intendsToPlay })
        #expect(model.player.currentSong?.id == "a21")
        model.player.stop()
    }

    @Test func goesOnWhenTheAnswerComesAfterTheEnd() async throws {
        let server = try await FakeServer()
        server.update { $0.similarSongs = ["a21"]; $0.delays["getSimilarSongs"] = 3 }
        let model = try await playing(server)
        try await Task.sleep(for: .seconds(2.4))
        #expect(model.player.currentSong?.id == "a12")
        #expect(model.player.intendsToPlay)
        server.update { $0.songSeconds = 8 }
        #expect(await eventually { model.player.currentSong?.id == "a21" && model.player.isPlaying })
        model.player.stop()
    }

    @Test func endsWhenTheUserWantsSo() async throws {
        let server = try await FakeServer()
        server.update { $0.similarSongs = ["a21"]; $0.songSeconds = 6 }
        let model = try await playing(server)
        #expect(await eventually { !model.player.queue.upNext.isEmpty })
        model.player.clearUpNext()
        try await Task.sleep(for: .milliseconds(700))
        #expect(model.player.queue.upNext.isEmpty)
        #expect(server.count("getSimilarSongs") == 1)

        // Music that was chosen repeats without the suggestions.
        model.player.play(try await model.library.albumDetail(id: "a1").songs, startAt: 1)
        #expect(await eventually { !model.player.queue.upNext.isEmpty })
        model.player.setRepeat(.all)
        #expect(model.player.queue.items.map(\.song.id) == ["a11", "a12"])
        model.player.setRepeat(.off)
        #expect(await eventually { !model.player.queue.upNext.isEmpty })

        model.preferences.keepsPlaying = false
        model.player.keepsPlayingChanged()
        try await Task.sleep(for: .milliseconds(700))
        #expect(model.player.queue.upNext.isEmpty)
        model.player.stop()
    }

    @Test func radioGoesOnEvenWithoutTheSetting() async throws {
        let server = try await FakeServer()
        server.update { $0.similarSongs = ["a21", "a22"]; $0.songSeconds = 8 }
        let model = try await playing(server) { $0.preferences.keepsPlaying = false }
        try await Task.sleep(for: .milliseconds(600))
        #expect(server.count("getSimilarSongs") == 0)
        let song = try #require(model.player.currentSong)
        let item = model.player.current?.id
        model.startRadio(from: song)
        #expect(model.player.current?.id == item)
        #expect(await eventually { model.player.queue.items.map(\.song.id) == ["a12", "a21", "a22"] })
        #expect(model.player.isPlaying)

        await model.startRadio(from: Artist(id: "ar1", name: "Artist"))
        #expect(await eventually { server.asked("getSimilarSongs").contains("ar1") })
        #expect(model.player.queue.radioID == "ar1")
        await model.startRadio(from: Album(id: "a2", name: "Album a2"))
        #expect(await eventually { server.asked("getSimilarSongs").contains("a2") })
        #expect(model.player.currentSong?.albumId == "a2")
        model.player.stop()
    }

    @Test func staysWithDownloadsWhenOffline() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        let like = Song(id: "x", title: "X", genre: "Folk")
        #expect(await model.music(after: Song(id: "y", title: "Y"))?.isEmpty == true)
        server.update { $0.similarSongs = nil }
        // Without similar songs the server is asked for its genre.
        #expect(await model.music(after: like)?.map(\.id) == ["a11"])
        server.update { $0.isDown = true }
        #expect(await model.music(after: like) == nil)
        await model.refreshConnection()
        #expect(model.isOffline)
        #expect(await model.music(after: like)?.isEmpty == true)
    }
}
