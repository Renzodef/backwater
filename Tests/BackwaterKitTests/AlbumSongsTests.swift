import BackwaterKit
import Testing

@Suite struct AlbumSongsTests {
    private func song(_ id: String, album: String?, artist: String = "One", disc: Int? = nil, track: Int? = nil) -> Song {
        Song(id: id, title: id, album: album.map { "Album \($0)" }, albumId: album, artist: artist, track: track, discNumber: disc)
    }

    @Test func putsTheSongsOfAnAlbumTogether() {
        let groups = [song("b2", album: "b", track: 2), song("a1", album: "a", track: 1), song("b1", album: "b", track: 1),
                      song("b3", album: "b", disc: 2, track: 1), song("a0", album: "a")].byAlbum()
        #expect(groups.map(\.title) == ["Album b", "Album a"])
        #expect(groups.map { $0.songs.map(\.id) } == [["b1", "b2", "b3"], ["a1", "a0"]])
    }

    @Test func namesTheArtistOnlyWhenThereIsOne() {
        let groups = [song("a1", album: "a"), song("a2", album: "a", artist: "Two"), song("b1", album: "b"), song("x", album: nil)].byAlbum()
        #expect(groups.map(\.artist) == [nil, "One", "One"])
        #expect(groups.last?.title == nil)
    }

    @Test func nothingGivesNothing() {
        #expect([Song]().byAlbum().isEmpty)
    }

    @Test func aBigSongTakesLonger() {
        #expect(Song(id: "a", title: "", size: 30_000_000).downloadPace == 30)
        #expect(Song(id: "a", title: "", size: 900_000).downloadPace == 5)
        #expect(Song(id: "a", title: "", size: 900_000_000).downloadPace == 60)
        #expect(Song(id: "a", title: "").downloadPace == 20)
    }

    @Test func aCompleteAlbumMakesRoomInTheListOfDownloads() {
        let a = [song("a1", album: "a", track: 1), song("a2", album: "a", track: 2)], b = [song("b1", album: "b")], c = [song("c1", album: "c")]
        var stored: Set<String> = []
        var listed = [Song]().listed(arriving: a + b, isStored: stored.contains)
        #expect(listed.map(\.id) == ["a1", "a2", "b1"])
        stored = ["a1"]
        listed = listed.listed(arriving: [a[1]] + b, isStored: stored.contains)
        #expect(listed.map(\.id) == ["a1", "a2", "b1"])
        stored = ["a1", "a2"]
        listed = listed.listed(arriving: b + c, isStored: stored.contains)
        #expect(listed.map(\.id) == ["b1", "c1"])
        // Cancelled, so it goes. The last one stays and shows that it is there.
        stored = ["a1", "a2", "b1"]
        listed = listed.listed(arriving: [], isStored: stored.contains)
        #expect(listed.map(\.id) == ["b1"])
    }
}
