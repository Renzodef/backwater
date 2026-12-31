import BackwaterKit
import Foundation
import Testing
@testable import BackwaterUI

@MainActor
@Suite struct RemovalTests: AppModelTesting {
    private func song(_ id: String) -> Song { Song(id: id, title: "Song \(id)", albumId: String(id.prefix(2)), suffix: "wav") }
    private func album(_ id: String) -> Album { Album(id: id, name: "Album \(id)") }
    private func onDevice(_ model: AppModel) -> Set<String> { Set(model.downloads.index.songs.keys) }

    @Test func countsTheDownloadsOfAnythingAlsoOffline() async throws {
        let server = try await FakeServer()
        server.update { $0.starredSongs = ["a11"] }
        let model = try await signedIn(server)
        #expect(model.downloadCount(of: album("a1")) == DownloadCount())
        await model.download(songs: [song("a11"), song("a21")])
        #expect(await eventually { model.downloads.index.count == 2 })

        // A favorite is one like any other until favorites are downloaded by themselves.
        #expect(model.downloadCount(of: album("a1")) == DownloadCount(["a11"], staying: [], part: .favorites))
        model.preferences.downloadFavorites = true
        model.preferences.offlineMode = true
        #expect(model.downloadCount(of: album("a1")) == DownloadCount(["a11"], staying: ["a11"], part: .favorites))
        #expect(model.downloadCount(of: album("a2")).staying == 0)
        #expect(model.downloadCount(of: [album("a1"), album("a2")]).songs == 2)
        #expect(model.downloadCount(of: [song("a11"), song("a12")]).songs == 1)
        #expect(model.downloadCount(of: model.library.favorites) == DownloadCount(["a11"], staying: ["a11"], part: .everything))
        #expect(model.downloadCount.removable == 1)
    }

    @Test func removesAnAlbumButNotItsFavorites() async throws {
        let server = try await FakeServer()
        server.update { $0.starredSongs = ["a11"] }
        let model = try await signedIn(server)
        await model.download(playlist: model.library.favorites)
        await model.download(album: album("a1"))
        #expect(await eventually { model.downloads.index.count == 2 })
        #expect(model.stays(song("a11")) && !model.stays(song("a12")))

        model.askToRemoveDownloads(of: album("a1"))
        let question = try #require(model.removalQuestion)
        #expect(question.canRemove && question.count.removable == 1 && question.count.staying == 1)
        question.remove(model)
        #expect(onDevice(model) == ["a11"])

        // Now there is nothing left that the button could remove, and it says why.
        model.askToRemoveDownloads(of: album("a1"))
        #expect(model.removalQuestion?.canRemove == false)

        // The album is gone, so the song leaves with its heart.
        model.library.toggleStar(song: song("a11"))
        #expect(!model.stays(song("a11")))
        #expect(await eventually { server.count("unstar") == 1 })
        await model.sync(.automatic)
        #expect(await eventually { model.downloads.index.count == 0 })
    }

    @Test func aCompleteAlbumStaysWholeWithoutTheHeart() async throws {
        let server = try await FakeServer()
        server.update { $0.starredSongs = ["a11", "a21"] }
        let model = try await signedIn(server)
        await model.download(playlist: model.library.favorites)
        #expect(await eventually { model.downloads.index.count == 2 })
        #expect(!model.downloadCount(of: album("a1")).isComplete)
        // Nobody downloaded the album as such, but now all of it is here.
        await model.download(songs: [song("a12")])
        #expect(await eventually { model.downloads.index.count == 3 })
        #expect(model.downloadCount(of: album("a1")) == DownloadCount(["a11", "a12"], staying: ["a11"], part: .everything))
        #expect(!model.downloadCount(of: album("a2")).isComplete)

        model.library.toggleStar(song: song("a11"))
        model.library.toggleStar(song: song("a21"))
        #expect(await eventually { server.count("unstar") == 2 })
        await model.sync(.automatic)
        #expect(await eventually { onDevice(model) == ["a11", "a12"] })
        #expect(model.downloadCount(of: album("a1")) == DownloadCount(["a11", "a12"], staying: [], part: .everything))
        model.preferences.offlineMode = true
        #expect(model.downloadCount(of: album("a1")).isComplete)
        // Without a heart the song is a download like any other.
        model.removeDownloads(of: album("a1"))
        #expect(onDevice(model).isEmpty)
    }

    @Test func anAlbumIsCompleteAlsoWhereTheServerCountsReplacedFiles() async throws {
        let server = try await FakeServer()
        server.update { $0.replacedSongs = 2 }
        let model = try await signedIn(server)
        await model.download(album: album("a1"))
        #expect(await eventually { model.downloads.index.count == 2 })
        #expect(model.downloadCount(of: album("a1")).part == .everything)
        await model.sync(.automatic)
        #expect(model.downloadCount(of: album("a1")).part == .everything)

        // The next sync finds out about files that were replaced after the download.
        server.update { $0.replacedSongs = 3 }
        await model.sync(.automatic)
        #expect(await eventually { model.downloadCount(of: album("a1")).part == .everything })
        let asked = server.count("getAlbum")
        await model.sync(.automatic)
        try await Task.sleep(for: .milliseconds(200))
        #expect(server.count("getAlbum") == asked)
        model.preferences.offlineMode = true
        #expect(model.downloadCount(of: album("a1")).part == .everything)
    }

    @Test func removesFavoritesLikeOthersWithoutTheSetting() async throws {
        let server = try await FakeServer()
        server.update { $0.starredSongs = ["a11"] }
        let model = try await signedIn(server)
        await model.download(album: album("a1"))
        #expect(await eventually { model.downloads.index.count == 2 })
        model.removeDownloads(of: album("a1"))
        #expect(onDevice(model).isEmpty)
        #expect(!model.downloadCount(of: album("a1")).isComplete)
    }

    @Test func removesWhatThereIsOfAnAlbum() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        await model.download(songs: [song("a12")])
        #expect(await eventually { model.downloads.index.count == 1 })
        model.askToRemoveDownloads(of: album("a1"))
        #expect(model.removalQuestion?.count.removable == 1)
        model.removalQuestion?.remove(model)
        #expect(onDevice(model).isEmpty)
    }

    @Test func removingEverythingLeavesTheFavorites() async throws {
        let server = try await FakeServer()
        server.update { $0.starredSongs = ["a11", "a21"] }
        let model = try await signedIn(server)
        await model.download(playlist: model.library.favorites)
        await model.download(album: album("a1"))
        #expect(await eventually { model.downloads.index.count == 3 })
        await model.removeAllDownloads()
        #expect(onDevice(model) == ["a11", "a21"])
        #expect(model.downloads.index.pinnedAlbums.isEmpty)
        #expect(model.isDownloaded(model.library.favorites))
        await model.sync(.automatic)
        #expect(onDevice(model) == ["a11", "a21"])

        // On their own page they can go, together with the setting that keeps them.
        let favorites = PlaylistDetail(playlist: model.library.favorites, songs: model.library.starred.songs)
        model.askToRemoveDownloads(of: favorites)
        let question = try #require(model.removalQuestion)
        #expect(question.canRemove)
        question.remove(model)
        #expect(!model.preferences.downloadFavorites)
        #expect(onDevice(model).isEmpty)
    }

    @Test func cancellingAnAlbumLeavesWhatArrivedAndTheFavorites() async throws {
        let server = try await FakeServer()
        server.update { $0.starredSongs = ["a11"] }
        let model = try await signedIn(server)
        model.preferences.downloadFavorites = true
        // Without room nothing starts, so everything stays in the line.
        model.downloads.room = { _ in 0 }
        await model.download(try await model.library.albumDetail(id: "a1"))
        #expect(model.downloads.arriving.map(\.id) == ["a11", "a12"])
        model.cancelDownloads(of: album("a1"))
        #expect(model.downloads.arriving.map(\.id) == ["a11"])
        #expect(model.downloads.index.pinnedAlbums.isEmpty)
        model.cancelDownloads(of: album("a1"))
        #expect(model.downloads.arriving.isEmpty)
    }

    @Test func anAlbumWithAFavoriteStaysInItsPlaceOffline() async throws {
        let server = try await FakeServer()
        server.update {
            $0.starredSongs = ["a11"]
            $0.hasGuests = true
        }
        let model = try await signedIn(server)
        await model.download(playlist: model.library.favorites)
        #expect(await eventually { model.downloads.index.count == 1 })
        // Also a heart alone brings the album with its own artist, not with the guest of the song.
        #expect(model.downloads.lists.albums.map(\.artistId) == ["ar1"])

        await model.download(album: album("a1"))
        await model.download(album: album("a2"))
        #expect(await eventually { model.downloads.index.count == 4 })
        model.preferences.offlineMode = true
        let before = model.visibleAlbums
        #expect(Set(before.map(\.id)) == ["a1", "a2"])

        model.removeDownloads(of: album("a1"))
        #expect(onDevice(model) == ["a11", "a21", "a22"])
        #expect(model.visibleAlbums.map(\.id) == before.map(\.id))
        let left = try #require(model.visibleAlbums.first { $0.id == "a1" })
        #expect(left.artist == "Artist" && left.artistId == "ar1" && left.songCount == 1)
        #expect(model.visibleArtists.map(\.id) == ["ar1"])
        #expect(model.visibleArtists.first?.albumCount == 2)
        #expect(await model.songs(of: model.visibleArtists[0]).count == 3)

        // Without any song of it left there is nothing to show.
        model.preferences.downloadFavorites = false
        model.removeDownloads(of: album("a1"))
        #expect(model.visibleAlbums.map(\.id) == ["a2"])
    }
}
