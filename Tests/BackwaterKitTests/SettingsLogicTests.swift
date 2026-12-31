import Foundation
import Testing
@testable import BackwaterKit

@Suite struct EvenVolumeTests {
    private func song(_ gain: ReplayGain?) -> Song { Song(id: "1", title: "One", replayGain: gain) }
    private func volume(_ gain: ReplayGain?, inAlbum: Bool = false) -> Float { EvenVolume.volume(for: song(gain), inAlbum: inAlbum) }

    @Test func turnsLoudSongsDown() {
        let gain = ReplayGain(trackGain: -6, albumGain: -12)
        #expect(abs(volume(gain) - 0.501) < 0.01)
        #expect(abs(volume(gain, inAlbum: true) - 0.251) < 0.01)
    }

    @Test func neverGoesAboveTheFile() {
        #expect(volume(ReplayGain(trackGain: 20)) == 1)
    }

    @Test func treatsUntaggedSongsLikeTypicalOnes() {
        let expected = Float(pow(10, EvenVolume.typicalGain / 20))
        #expect(volume(nil) == expected)
        #expect(volume(ReplayGain(trackGain: 0, albumGain: 0, trackPeak: 1, albumPeak: 1)) == expected)
        #expect(abs(volume(ReplayGain(fallbackGain: -6)) - 0.501) < 0.01)
    }

    @Test func usesTheOtherValueWhenOneIsMissing() {
        #expect(abs(volume(ReplayGain(trackGain: -6), inAlbum: true) - 0.501) < 0.01)
        #expect(abs(volume(ReplayGain(albumGain: -6)) - 0.501) < 0.01)
    }

    @Test func knowsWhenAnAlbumIsPlaying() {
        func song(_ id: String, _ album: String?) -> Song { Song(id: id, title: id, albumId: album) }
        var queue = PlayQueue()
        #expect(!queue.isPlayingAlbum)
        queue.replace(with: [song("1", "a"), song("2", "a"), song("3", "b"), song("4", nil), song("5", nil)], startAt: 0)
        #expect(queue.isPlayingAlbum)
        queue.replace(with: [song("1", "a"), song("2", "a"), song("3", "b"), song("4", nil), song("5", nil)], startAt: 1)
        #expect(queue.isPlayingAlbum)
        queue.replace(with: [song("1", "a"), song("2", "a"), song("3", "b"), song("4", nil), song("5", nil)], startAt: 2)
        #expect(!queue.isPlayingAlbum)
        queue.replace(with: [song("1", "a"), song("2", "a"), song("3", "b"), song("4", nil), song("5", nil)], startAt: 3)
        #expect(!queue.isPlayingAlbum)
    }

    @Test func readsServerValues() throws {
        let json = #"{"id":"1","title":"One","replayGain":{"trackGain":-9.41,"albumGain":-9.1,"trackPeak":0.99}}"#
        let song = try JSONDecoder().decode(Song.self, from: Data(json.utf8))
        #expect(song.replayGain?.trackGain == -9.41)
        #expect(try JSONDecoder().decode(Song.self, from: Data(#"{"id":"1","title":"One"}"#.utf8)).replayGain == nil)
    }
}

@Suite struct CacheTrimmerTests {
    private func file(_ name: String, _ bytes: Int64, day: Double) -> CacheTrimmer.File {
        .init(url: URL(fileURLWithPath: "/tmp/\(name)"), bytes: bytes, lastUsed: Date(timeIntervalSince1970: day * 86_400))
    }

    @Test func removesTheOldestFilesFirst() {
        let files = [file("new", 40, day: 3), file("old", 40, day: 1), file("middle", 40, day: 2)]
        #expect(CacheTrimmer.surplus(files, limit: 100).map(\.url.lastPathComponent) == ["old"])
        #expect(CacheTrimmer.surplus(files, limit: 60).map(\.url.lastPathComponent) == ["old", "middle"])
        #expect(CacheTrimmer.surplus(files, limit: 120).isEmpty)
    }
}

@Suite struct FavoriteDownloadsTests {
    private let one = Song(id: "s1", title: "One", albumId: "a1")
    private let two = Song(id: "s2", title: "Two", albumId: "a2")
    private let album = Album(id: "a1", name: "Album")

    private func stored(_ song: Song) -> DownloadedSong { DownloadedSong(song: song, fileName: song.id, bytes: 1) }

    @Test func downloadsEachFavoriteOnce() {
        var favorites = FavoriteDownloads()
        let index = DownloadIndex()
        let starred = Starred(songs: [two])
        #expect(favorites.plan(for: starred, index: index, removing: true).songs == [two])
        #expect(favorites.plan(for: starred, index: index, removing: true).isEmpty)
        // Turning the setting off and on again brings back what is missing.
        favorites.forgetMissing(from: index)
        #expect(favorites.plan(for: starred, index: index, removing: true).songs == [two])
    }

    @Test func removesOnlyWhatTheHeartDownloaded() {
        var favorites = FavoriteDownloads()
        var index = DownloadIndex()
        index.add(stored(one))
        let first = favorites.plan(for: Starred(songs: [one, two]), index: index, removing: true)
        #expect(first.songs == [two])
        favorites.own(first.songs)
        index.add(stored(two))
        #expect(favorites.plan(for: Starred(), index: index, removing: false).isEmpty)
        #expect(favorites.plan(for: Starred(), index: index, removing: true).removedSongs == ["s2"])
    }

    @Test func keepsWhatTheUserDownloadedAgain() {
        var favorites = FavoriteDownloads()
        var index = DownloadIndex()
        _ = favorites.plan(for: Starred(songs: [one, two]), index: index, removing: true)
        favorites.own([one, two])
        index.add(stored(one))
        index.add(stored(two))
        favorites.release(songs: [one])
        #expect(favorites.plan(for: Starred(), index: index, removing: true).removedSongs == ["s2"])
    }

    @Test func keepsSongsThatSomethingElseNeeds() {
        var favorites = FavoriteDownloads()
        var index = DownloadIndex()
        _ = favorites.plan(for: Starred(songs: [one, two]), index: index, removing: true)
        favorites.own([one, two])
        index.add(stored(one))
        index.add(stored(two))
        index.pin(album)
        index.pin(Playlist(id: "p", name: "Mix"), songIDs: ["s2"])
        #expect(favorites.plan(for: Starred(), index: index, removing: true).removedSongs.isEmpty)
    }

    @Test func leavesACompleteAlbumWhole() {
        var favorites = FavoriteDownloads()
        var index = DownloadIndex()
        _ = favorites.plan(for: Starred(songs: [one, two]), index: index, removing: true)
        favorites.own([one, two])
        index.add(stored(one))
        index.add(stored(two))
        _ = index.describe([Album(id: "a1", name: "Album", artistId: "x", songCount: 1), Album(id: "a2", name: "Other", artistId: "x", songCount: 2)])
        index.pin(Album(id: "a1", name: "Album", songCount: 1))
        index.unpinAlbum("a1")
        var withdrawn = favorites
        #expect(favorites.plan(for: Starred(), index: index, removing: true).removedSongs == ["s2"])
        // The song belongs to the album now.
        #expect(favorites.withdraw(from: index).isEmpty)
        // Asked for in so many words, everything that a heart brought goes.
        #expect(withdrawn.withdraw(from: index) == ["s1", "s2"])
    }

    @Test func removingEverythingIsFinal() {
        var favorites = FavoriteDownloads()
        let starred = Starred(songs: [two])
        favorites.removedAll(starred)
        #expect(favorites.plan(for: starred, index: DownloadIndex(), removing: true).isEmpty)
    }

    /// Version 1.0 wrote which albums had a heart, and whether that heart had brought them to the device.
    @Test func keepsAlbumsThatAnOlderVersionDownloaded() throws {
        let old = #"{"songs":["s2"],"albums":{"a1":true},"owned":{"s1":"a1","s2":"a2","s3":"a1"}}"#
        var favorites = try JSONDecoder().decode(FavoriteDownloads.self, from: Data(old.utf8))
        #expect(favorites.plan(for: Starred(), index: DownloadIndex(), removing: true).removedSongs == ["s2"])
        let again = try JSONDecoder().decode(FavoriteDownloads.self, from: JSONEncoder().encode(favorites))
        #expect(again == favorites)
    }

    @Test func adoptsTagsForOlderDownloads() {
        var index = DownloadIndex()
        index.add(stored(one))
        var fresh = one
        fresh.replayGain = ReplayGain(trackGain: -7)
        fresh.musicBrainzId = "00000000-0000-4000-8000-000000000001"
        let changed = index.adoptTags(from: [fresh, two])
        #expect(changed)
        #expect(index.songs["s1"]?.song.replayGain?.trackGain == -7)
        #expect(index.songs["s1"]?.song.musicBrainzId == fresh.musicBrainzId)
        let changedAgain = index.adoptTags(from: [fresh, one])
        #expect(!changedAgain)
    }
}
