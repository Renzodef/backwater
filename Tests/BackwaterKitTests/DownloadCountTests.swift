import BackwaterKit
import Foundation
import Testing

@Suite struct DownloadCountTests {
    @Test func tellsWhatStaysFromWhatCanGo() {
        let count = DownloadCount(["a", "b", "c", "a"], staying: ["b", "x"])
        #expect(count.songs == 3)
        #expect(count.staying == 1)
        #expect(count.removable == 2)
        #expect(DownloadCount(["a"], staying: []).removable == 1)
        #expect(DownloadCount([], staying: ["a"]) == DownloadCount())
    }

    @Test func tellsWhichPartOfAnAlbumIsHere() {
        func part(_ songs: [String], stars: Set<String> = [], favorites: Set<String> = [], staying: Set<String> = [], isComplete: Bool = false) -> DownloadCount.Part {
            DownloadCount(album: songs, isComplete: isComplete, stars: stars, favorites: favorites, staying: staying).part
        }
        #expect(part(["a", "b"], stars: ["a", "b"], isComplete: true) == .everything)
        #expect(part(["a", "b"], stars: ["a", "b"], favorites: ["a", "b"]) == .stars)
        // One of them is still on its way.
        #expect(part(["a"], stars: ["a", "b"]) == .some)
        // It makes no difference whether the favorite came by itself.
        #expect(part(["a", "c"], stars: ["a"], favorites: ["c"], staying: ["c"]) == .starsAndFavorites)
        #expect(part(["a", "c"], stars: ["a"], favorites: ["a", "c"]) == .starsAndFavorites)
        #expect(part(["a", "c", "d"], stars: ["a"], favorites: ["c"]) == .some)
        #expect(part(["a", "c"], favorites: ["a", "b", "c"]) == .favorites)
        #expect(part(["a", "c"], favorites: ["a"]) == .some)
        #expect(part([], favorites: ["a"]) == .some)
    }

    @Test func remembersTheSongsThatWereChosenForTheirStar() throws {
        var index = DownloadIndex()
        for id in ["a1", "a2", "a3"] { index.add(DownloadedSong(song: Song(id: id, title: id, albumId: "a"), fileName: id, bytes: 1, addedAt: Date(timeIntervalSince1970: 10))) }
        index.pin(Album(id: "a", name: "A", songCount: 9))
        index.choose(stars: ["a1", "a2"], ofAlbum: "a")
        #expect(index.pinnedAlbums.isEmpty && index.albums.first?.name == "A")
        #expect(index.isKept(songID: "a1", albumID: "a") && !index.isKept(songID: "a3", albumID: "a"))
        let data = try BackwaterCoding.encoder().encode(index)
        #expect(try BackwaterCoding.decoder().decode(DownloadIndex.self, from: data) == index)

        // The stars move. What is here stays chosen, and what never arrived is forgotten.
        index.remove(songID: "a2")
        index.choose(stars: ["a3"], ofAlbum: "a")
        #expect(index.starSongs == ["a": ["a1", "a3"]])
        var changed = index.forgetStars(["a1"])
        #expect(changed && index.starSongs == ["a": ["a3"]])
        changed = index.forgetStars(["a1"])
        #expect(!changed)
        changed = index.forgetStars(["a3"])
        #expect(changed && index.starSongs.isEmpty)

        // The whole album, or none of it, takes the place of the choice.
        index.choose(stars: ["a1"], ofAlbum: "a")
        index.pin(Album(id: "a", name: "A"))
        #expect(index.starSongs.isEmpty)
        index.choose(stars: ["a1"], ofAlbum: "a")
        index.unpinAll()
        #expect(index.starSongs.isEmpty)
    }

    @Test func groupsTheSongsByAlbum() {
        var index = DownloadIndex()
        for (id, album) in [("a1", "a"), ("a2", "a"), ("b1", "b"), ("loose", nil)] as [(String, String?)] {
            index.add(DownloadedSong(song: Song(id: id, title: id, albumId: album), fileName: id, bytes: 1))
        }
        #expect(index.songIDsByAlbum.mapValues(Set.init) == ["a": ["a1", "a2"], "b": ["b1"]])
        index.pin(Album(id: "a", name: "A"))
        index.pin(Playlist(id: "p", name: "P"), songIDs: ["b1"])
        index.unpinAll()
        #expect(index.count == 4)
        #expect(!index.isKept(songID: "a1", albumID: "a") && !index.isKept(songID: "b1", albumID: "b"))
    }
}
