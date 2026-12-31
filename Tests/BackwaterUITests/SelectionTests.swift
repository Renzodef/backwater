import BackwaterKit
import Foundation
import Testing
@testable import BackwaterUI

@MainActor
@Suite struct SelectionTests: AppModelTesting {
    private func song(_ id: String) -> Song { Song(id: id, title: "Song \(id)", albumId: String(id.prefix(2)), suffix: "wav") }
    private func album(_ id: String) -> Album { Album(id: id, name: "Album \(id)") }
    private func onDevice(_ model: AppModel) -> Set<String> { Set(model.downloads.index.songs.keys) }

    @Test func ticksWhatThePageOffers() {
        let router = Router()
        let selection = Selection(.albums(["a1", "a2", "a3"].map(album)))
        #expect(!selection.isChoosing("a1"))
        selection.toggle("a1")
        #expect(selection.count == 0)

        router.select(in: selection, startingWith: "a3")
        #expect(router.selection === selection && selection.isChoosing("a1") && !selection.isChoosing("other"))
        selection.toggle("a1")
        selection.toggle("other")
        // In the order of the page, not in the order of the taps.
        #expect(selection.chosen.ids == ["a1", "a3"])
        selection.toggle("a3")
        #expect(selection.chosen.ids == ["a1"])
        selection.toggleAll()
        #expect(selection.hasAll && selection.count == 3)

        // What the page no longer shows must not be touched without anyone seeing it.
        selection.offer(.albums(["a2", "a4"].map(album)))
        #expect(selection.chosen.ids == ["a2"] && !selection.hasAll && selection.isChoosing("a4"))
        selection.toggleAll()
        selection.toggleAll()
        #expect(selection.count == 0 && selection.isActive)
    }

    @Test func endsWhenThePageChanges() {
        let router = Router()
        let selection = Selection(.albums([album("a1")]))
        func ends(_ change: () -> Void) -> Bool {
            router.select(in: selection, startingWith: "a1")
            change()
            return router.selection == nil && !selection.isActive && selection.count == 0
        }
        #expect(ends { router.open(.album(album("a1"))) })
        #expect(ends { router.path.removeAll() })
        #expect(ends { router.show(.artists) })
        #expect(ends { router.requestSearch() })
        #expect(ends { router.reset(kind: .albums) })
        #expect(!ends { router.show(.albums) })

        let other = Selection(.songs([song("a11")]))
        router.select(in: other)
        #expect(!selection.isActive && other.isActive && other.count == 0)
    }

    @Test func removesTheDownloadsOfManyAlbumsButNoFavorite() async throws {
        let server = try await FakeServer()
        server.update { $0.starredSongs = ["a11"] }
        let model = try await signedIn(server)
        await model.download(playlist: model.library.favorites)
        let items = Selection.Items.albums(model.library.albums)
        await model.download(items)
        #expect(await eventually { model.downloads.index.count == 4 })
        #expect(model.downloadCount(of: items) == DownloadCount(["a11", "a12", "a21", "a22"], staying: ["a11"]))

        model.preferences.offlineMode = true
        var isFinished = false
        model.askToRemoveDownloads(of: items) { isFinished = true }
        let question = try #require(model.removalQuestion)
        #expect(question.count.removable == 3 && question.count.staying == 1 && !isFinished)
        question.remove(model)
        #expect(isFinished)
        #expect(onDevice(model) == ["a11"])
        #expect(model.visibleAlbums.map(\.id) == ["a1"])
        #expect(model.downloads.index.pinnedAlbums.isEmpty)
    }

    @Test func doesTheSameWithArtists() async throws {
        let server = try await FakeServer()
        server.update { $0.hasGuests = true }
        let model = try await signedIn(server)
        let items = Selection.Items.artists([Artist(id: "ar1", name: "Artist")])
        await model.download(items)
        #expect(await eventually { model.downloads.index.count == 4 })
        #expect(model.downloads.index.pinnedAlbums.count == 2)
        #expect(model.downloadCount(of: items).songs == 4)
        #expect(Set(await model.songs(of: items).map(\.id)) == ["a11", "a12", "a21", "a22"])
        #expect(model.downloadCount(of: .artists([Artist(id: "ar2", name: "Other")])).songs == 0)
        model.removeDownloads(of: items)
        #expect(onDevice(model).isEmpty)
    }

    @Test func doesTheSameWithSongs() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        let songs = ["a11", "a12", "a21"].map(song)
        await model.download(.songs(songs))
        #expect(await eventually { model.downloads.index.count == 3 })
        #expect(await model.songs(of: .songs(songs)).map(\.id) == ["a11", "a12", "a21"])

        model.library.star(Array(songs.prefix(2)))
        #expect(await eventually { server.count("star") == 2 })
        model.preferences.downloadFavorites = true
        model.removeDownloads(of: .songs(songs))
        #expect(onDevice(model) == ["a11", "a12"])

        model.library.unstar(songs)
        #expect(model.library.starredSongs.isEmpty)
        #expect(await eventually { server.count("unstar") == 2 })
        model.removeDownloads(of: .songs(songs))
        #expect(onDevice(model).isEmpty)
    }

    @Test func saysWhenTheServerLeavesSomethingOut() async throws {
        let server = try await FakeServer()
        let model = try await signedIn(server)
        _ = try await model.library.albumDetail(id: "a1")
        server.update { $0.broken = ["getAlbum"] }
        await model.download(.albums([album("a1"), album("a2")]))
        #expect(model.library.notice != nil)
        // What was opened before is known here, so its songs come all the same.
        #expect(await eventually { onDevice(model) == ["a11", "a12"] })
    }
}
