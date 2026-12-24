import BackwaterGlance
import BackwaterKit
import Foundation
import Testing
@testable import BackwaterUI

@MainActor
@Suite(.serialized) struct SpokenRequestTests: AppModelTesting {
    private func library() async throws -> AppModel {
        let model = AppModel.preview(playing: false)
        BackwaterPreview.furnish(model, hasHistory: false)
        return model
    }

    @Test func findsWhatWasAskedByKind() async throws {
        let model = try await library()
        let artist = BackwaterPreview.artists[1], playlist = BackwaterPreview.playlists[0]
        let album = try #require(model.visibleAlbums.first { $0.id == BackwaterPreview.albums[2].id })
        #expect(await model.find(SpokenRequest(kind: .artist, name: artist.name.lowercased())) == .hit(.artist(artist)))
        #expect(await model.find(SpokenRequest(kind: .album, name: album.name)) == .hit(.album(album)))
        #expect(await model.find(SpokenRequest(kind: .playlist, name: playlist.name)) == .hit(.playlist(playlist)))
        // Siri often gives only the artist, or only a name of no kind.
        #expect(await model.find(SpokenRequest(artist: artist.name)) == .hit(.artist(artist)))
        #expect(await model.find(SpokenRequest(name: artist.name)) == .hit(.artist(artist)))
        #expect(await model.find(SpokenRequest(album: album.name)) == .hit(.album(album)))
        // The artist was heard wrong, the album was not.
        #expect(await model.find(SpokenRequest(kind: .album, name: album.name, artist: "Nobody at all")) == .hit(.album(album)))
        #expect(await model.find(SpokenRequest()) == .anything)
        #expect(await model.find(SpokenRequest(name: "xqzw vrrk")) == nil)
    }

    @Test func forgivesANameThatWasHeardALittleWrong() async throws {
        let model = try await library()
        let artist = try #require(BackwaterPreview.artists.first { $0.name.count > 7 })
        var heard = artist.name
        heard.remove(at: heard.index(heard.startIndex, offsetBy: 2))
        #expect(await model.find(SpokenRequest(kind: .artist, name: heard)) == .hit(.artist(artist)))
    }

    @Test func findsAGenre() async throws {
        let model = try await library()
        #expect(await model.find(SpokenRequest(genre: "jazz")) == .genre("Jazz"))
        #expect(await model.find(SpokenRequest(genre: "polka")) == nil)
    }

    @Test func playsAndQueuesFromAServer() async throws {
        let server = try await FakeServer()
        defer { withExtendedLifetime(server) {} }
        server.update { $0.songSeconds = 8 }
        let model = try await signedIn(server)
        #expect(await eventually { !model.visibleAlbums.isEmpty })
        let match = try #require(await model.find(SpokenRequest(kind: .album, name: "album a1")))
        #expect(await model.play(match))
        #expect(await eventually { model.player.isPlaying })
        #expect(model.player.queue.items.map(\.song.id) == ["a11", "a12"])
        let song = try #require(await model.find(SpokenRequest(kind: .song, name: "song a21")))
        #expect(await model.play(song, place: .last))
        #expect(model.player.queue.items.map(\.song.id) == ["a11", "a12", "a21"])
        #expect(model.player.currentSong?.id == "a11")

        // The buttons of the widget.
        await model.perform(.toggle)
        #expect(model.player.glance.glance?.isPlaying == false)
        #expect(!model.player.intendsToPlay)
        await model.perform(.next)
        #expect(model.player.currentSong?.id == "a12")
        #expect(model.player.glance.glance?.title == "Song a12")
        model.player.stop()
    }
}
