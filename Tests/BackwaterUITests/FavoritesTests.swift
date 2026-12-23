import BackwaterKit
import Foundation
import Testing
@testable import BackwaterUI

@MainActor
@Suite struct FavoritesTests: AppModelTesting {
    private func song(_ id: String) -> Song { Song(id: id, title: "Song \(id)", albumId: String(id.prefix(2)), suffix: "wav") }

    @Test func isAlwaysTheFirstPlaylist() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        #expect(model.visiblePlaylists.map(\.id) == [Playlist.favoritesID])
        #expect(model.library.favorites.songCount == 0)
        #expect(Listing(model.listingInput(kind: .playlists, filters: [])).playlists.count == 1)
        model.preferences.offlineMode = true
        #expect(model.visiblePlaylists.map(\.id) == [Playlist.favoritesID])
        await model.surprise(from: Listing(model.listingInput(kind: .playlists, filters: [])))
        #expect(model.player.currentSong == nil)
    }

    @Test func followsTheHeartsWithTheNewestFirst() async throws {
        let server = try await FakeServer()
        server.update { $0.starredSongs = ["a11", "a22"]; $0.heartOrder = ["a11", "a22"] }
        let model = try await signedIn(server)
        #expect(try await model.library.playlistDetail(id: Playlist.favoritesID).songs.map(\.id) == ["a22", "a11"])
        model.library.toggleStar(song: song("a12"))
        #expect(model.library.favorites.songCount == 3)
        #expect(try await model.library.playlistDetail(id: Playlist.favoritesID).songs.map(\.id) == ["a12", "a22", "a11"])
        model.library.toggleStar(song: song("a22"))
        #expect(try await model.library.playlistDetail(id: Playlist.favoritesID).songs.map(\.id) == ["a12", "a11"])
        #expect(server.count("getPlaylist") == 0)

        await model.play(playlist: model.library.favorites)
        #expect(model.player.queue.items.map(\.song.id) == ["a12", "a11"])
        model.player.stop()
    }

    @Test func addingToItGivesAHeartInTheSameOrder() async throws {
        let server = try await FakeServer()
        server.update { $0.starredSongs = ["a12"]; $0.heartOrder = ["a12"] }
        let model = try await signedIn(server)
        #expect(await model.library.add(["a11", "a12", "a21"].map(song), to: model.library.favorites))
        #expect(model.library.starred.songs.map(\.id) == ["a11", "a21", "a12"])
        // The song that already had a heart is not sent again, and nothing is written to a playlist of the server.
        #expect(await eventually { server.count("star") == 2 })
        #expect(server.count("updatePlaylist") == 0)
        await model.sync(.automatic)
        #expect(model.library.starred.songs.map(\.id) == ["a11", "a21", "a12"])
    }

    @Test func downloadsWithTheSettingAndTakesBackOnlyWhatItBrought() async throws {
        let server = try await FakeServer()
        server.update { $0.starredSongs = ["a11", "a12"]; $0.starredAlbums = ["a2"] }
        let model = try await signedIn(server)
        await model.download(songs: [song("a12")])
        #expect(await eventually { model.downloads.index.contains("a12") })
        #expect(!model.isDownloaded(model.library.favorites))

        await model.download(playlist: model.library.favorites)
        #expect(model.preferences.downloadFavorites)
        #expect(await eventually { model.downloads.index.count == 4 })
        #expect(model.isDownloaded(model.library.favorites))
        #expect(model.listingInput(kind: .playlists, filters: [.downloaded]).facts.downloadedPlaylists == [Playlist.favoritesID])

        // A download removed by hand comes back when it is asked for again.
        model.downloads.remove(songIDs: ["a11"])
        #expect(!model.isDownloaded(model.library.favorites))
        await model.download(playlist: model.library.favorites)
        #expect(await eventually { model.downloads.index.contains("a11") })

        model.removeFavoriteDownloads()
        #expect(!model.preferences.downloadFavorites)
        #expect(Set(model.downloads.index.songs.keys) == ["a12"])
        #expect(model.downloads.index.pinnedAlbums.isEmpty)
        #expect(model.library.favorites.songCount == 2)
    }

    @Test func hasItsOwnCover() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        #expect(await model.artwork.artwork(id: Playlist.favoritesID, size: .medium) != nil)
        #expect(server.count("getCoverArt") == 0)
        await model.refreshCovers()
        #expect(!model.coverRefreshFailed)
    }

    @Test func canBePinned() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        model.preferences.home.toggle(Pin(model.library.favorites))
        #expect(model.pinnedRoutes.map(\.pin.itemID) == [Playlist.favoritesID])
        model.preferences.offlineMode = true
        #expect(model.pinnedRoutes.map(\.pin.itemID) == [Playlist.favoritesID])
    }
}
