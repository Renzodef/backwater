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
