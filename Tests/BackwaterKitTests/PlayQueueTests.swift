import Foundation
import Testing
@testable import BackwaterKit

struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state
    }
}

private func songs(_ count: Int) -> [Song] {
    (0..<count).map { Song(id: "s\($0)", title: "Song \($0)") }
}

private func ids(_ queue: PlayQueue) -> [String] {
    queue.items.map(\.song.id)
}

@Suite struct PlayQueueTests {
    @Test func tellsWhatPlaysNextByItself() {
        var queue = PlayQueue()
        #expect(queue.upcoming(3).isEmpty)
        queue.replace(with: songs(4), startAt: 2)
        #expect(queue.upcoming(3).map(\.song.id) == ["s3"])
        queue.repeatMode = .all
        #expect(queue.upcoming(2).map(\.song.id) == ["s3", "s0"])
        #expect(queue.upcoming(9).map(\.song.id) == ["s3", "s0", "s1"])
        queue.repeatMode = .one
        #expect(queue.upcoming(3).map(\.song.id) == ["s2"])
    }

    @Test func startsAtRequestedSongAndAdvances() {
        var queue = PlayQueue()
        queue.replace(with: songs(3), startAt: 1)
        #expect(queue.current?.song.id == "s1")
        #expect(queue.upNext.map(\.song.id) == ["s2"])
        #expect(queue.history.map(\.song.id) == ["s0"])
        #expect(queue.advance()?.song.id == "s2")
        #expect(queue.advance() == nil)
        #expect(queue.current?.song.id == "s2")
    }

    @Test func repeatModesDecideWhatFollowsTheLastSong() {
        var queue = PlayQueue()
        queue.replace(with: songs(2), startAt: 1)
        #expect(queue.nextAutomatic == nil)
        queue.repeatMode = .all
        #expect(queue.nextAutomatic?.song.id == "s0")
        #expect(queue.advance(automatic: true)?.song.id == "s0")
        queue.repeatMode = .one
        #expect(queue.nextAutomatic?.song.id == "s0")
        #expect(queue.advance(automatic: true)?.song.id == "s0")
        #expect(queue.advance()?.song.id == "s1")
        #expect(queue.advance()?.song.id == "s0")
    }

    @Test func goingBackStopsAtFirstUnlessRepeatingAll() {
        var queue = PlayQueue()
        queue.replace(with: songs(3))
        #expect(queue.goBack()?.song.id == "s0")
        queue.repeatMode = .all
        #expect(queue.goBack()?.song.id == "s2")
    }

    @Test func shuffleKeepsCurrentFirstAndUnshuffleRestoresOrder() {
        var generator = SeededGenerator(state: 7)
        var queue = PlayQueue()
        queue.replace(with: songs(6), startAt: 2)
        queue.setShuffled(true, using: &generator)
        #expect(queue.isShuffled)
        #expect(queue.current?.song.id == "s2")
        #expect(queue.currentIndex == 0)
        #expect(Set(ids(queue)) == Set(songs(6).map(\.id)))
        #expect(ids(queue) != songs(6).map(\.id))
        queue.advance()
        let playing = queue.current?.song.id
        queue.setShuffled(false, using: &generator)
        #expect(ids(queue) == songs(6).map(\.id))
        #expect(queue.current?.song.id == playing)
    }

    @Test func shuffledSongsStartWithAnyOfThem() {
        var generator = SystemRandomNumberGenerator()
        let songs = (0..<5).map { Song(id: "s\($0)", title: "Song \($0)") }
        var firsts: Set<String> = []
        for _ in 0..<300 {
            var queue = PlayQueue()
            queue.replace(with: songs, shuffled: true, using: &generator)
            firsts.insert(queue.current?.song.id ?? "")
            #expect(queue.currentIndex == 0)
            #expect(Set(queue.items.map(\.song.id)).count == 5)
        }
        #expect(firsts.count == 5)
        // A song that was asked for still comes first.
        var chosen = PlayQueue()
        chosen.replace(with: songs, startAt: 3, shuffled: true, using: &generator)
        #expect(chosen.current?.song.id == "s3")
        // In order, the beginning is the beginning.
        var plain = PlayQueue()
        plain.replace(with: songs)
        #expect(plain.current?.song.id == "s0")
    }

    @Test func playNextAndAppendKeepPositionsThroughUnshuffle() {
        var generator = SeededGenerator(state: 3)
        var queue = PlayQueue()
        queue.replace(with: songs(3))
        queue.playNext([Song(id: "n1", title: "Next")])
        queue.append([Song(id: "z1", title: "Last")])
        #expect(ids(queue) == ["s0", "n1", "s1", "s2", "z1"])
        queue.setShuffled(true, using: &generator)
        queue.playNext([Song(id: "n2", title: "Next again")])
        #expect(queue.upNext.first?.song.id == "n2")
        queue.setShuffled(false, using: &generator)
        #expect(ids(queue) == ["s0", "n2", "n1", "s1", "s2", "z1"])
    }

    @Test func playNextOnEmptyQueueStartsIt() {
        var queue = PlayQueue()
        queue.playNext(songs(2))
        #expect(queue.current?.song.id == "s0")
        var other = PlayQueue()
        other.append(songs(1))
        #expect(other.currentIndex == 0)
    }

    @Test func removingAdjustsCurrentIndex() {
        var queue = PlayQueue()
        queue.replace(with: songs(4), startAt: 2)
        queue.remove(id: queue.items[0].id)
        #expect(queue.current?.song.id == "s2")
        queue.remove(id: queue.current!.id)
        #expect(queue.current?.song.id == "s3")
        queue.remove(id: queue.current!.id)
        #expect(queue.current?.song.id == "s1")
        queue.remove(id: queue.current!.id)
        #expect(queue.current == nil)
        #expect(queue.isEmpty)
    }

    @Test func reordersOnlyUpcomingSongs() {
        var queue = PlayQueue()
        queue.replace(with: songs(5), startAt: 1)
        queue.moveUpNext(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        #expect(ids(queue) == ["s0", "s1", "s4", "s2", "s3"])
        queue.moveUpNext(fromOffsets: IndexSet(integer: 0), toOffset: 3)
        #expect(ids(queue) == ["s0", "s1", "s2", "s3", "s4"])
        queue.clearUpNext()
        #expect(ids(queue) == ["s0", "s1"])
    }

    @Test func removesSeveralSongsAtOnce() {
        var queue = PlayQueue()
        queue.replace(with: songs(6), startAt: 2)
        func id(_ index: Int) -> UUID { queue.items.first { $0.song.id == "s\(index)" }!.id }
        queue.remove(ids: [id(0), id(3), id(5)])
        #expect(ids(queue) == ["s1", "s2", "s4"])
        #expect(queue.current?.song.id == "s2")
        queue.remove(ids: [UUID()])
        #expect(ids(queue) == ["s1", "s2", "s4"])
        // The song after the one that was playing takes over.
        queue.remove(ids: [id(1), id(2)])
        #expect(queue.current?.song.id == "s4")
        queue.remove(ids: [id(4)])
        #expect(queue.isEmpty && queue.current == nil)
    }

    @Test func removedSongsStayAwayWhenShuffleEnds() {
        var generator = SeededGenerator(state: 5)
        var queue = PlayQueue()
        queue.replace(with: songs(5))
        queue.setShuffled(true, using: &generator)
        queue.remove(ids: Set(queue.items.filter { ["s1", "s3"].contains($0.song.id) }.map(\.id)))
        queue.setShuffled(false, using: &generator)
        #expect(ids(queue) == ["s0", "s2", "s4"])
    }

    @Test func movesChosenSongsToTheFrontOrTheEnd() {
        var queue = PlayQueue()
        queue.replace(with: songs(6), startAt: 1)
        func chosen(_ names: String...) -> Set<UUID> { Set(queue.items.filter { names.contains($0.song.id) }.map(\.id)) }
        queue.moveUpNext(ids: chosen("s3", "s5"), toEnd: false)
        #expect(ids(queue) == ["s0", "s1", "s3", "s5", "s2", "s4"])
        queue.moveUpNext(ids: chosen("s3", "s2"), toEnd: true)
        #expect(ids(queue) == ["s0", "s1", "s5", "s4", "s3", "s2"])
        // What is playing or was played stays where it is.
        queue.moveUpNext(ids: chosen("s0", "s1"), toEnd: true)
        #expect(ids(queue) == ["s0", "s1", "s5", "s4", "s3", "s2"])
        #expect(queue.current?.song.id == "s1")
    }

    @Test func survivesCodingRoundTrip() throws {
        var queue = PlayQueue()
        queue.replace(with: songs(3), startAt: 1)
        queue.repeatMode = .all
        let data = try BackwaterCoding.encoder().encode(queue)
        let decoded = try BackwaterCoding.decoder().decode(PlayQueue.self, from: data)
        #expect(decoded == queue)
    }

    @Test func readsAQueueFromBeforeSongsKnewTheirPlaylist() throws {
        var queue = PlayQueue()
        queue.replace(with: songs(2), playlistID: "p")
        let text = String(decoding: try BackwaterCoding.encoder().encode(queue), as: UTF8.self)
        let old = text.replacingOccurrences(of: #""playlistID":"p","#, with: "").replacingOccurrences(of: #","playlistID":"p""#, with: "")
        #expect(!old.contains("playlistID"))
        let decoded = try BackwaterCoding.decoder().decode(PlayQueue.self, from: Data(old.utf8))
        #expect(ids(decoded) == ["s0", "s1"] && decoded.current?.playlistID == nil)
    }

    @Test func eachSongKeepsItsPlaylist() {
        var queue = PlayQueue(), generator = SeededGenerator(state: 3)
        queue.replace(with: songs(3), shuffled: true, playlistID: "p", using: &generator)
        queue.playNext([Song(id: "x", title: "X")])
        queue.append([Song(id: "y", title: "Y")], playlistID: "q")
        queue.setShuffled(false, using: &generator)
        let known = Dictionary(uniqueKeysWithValues: queue.items.map { ($0.song.id, $0.playlistID) })
        #expect(known == ["s0": "p", "s1": "p", "s2": "p", "x": nil, "y": "q"])
    }
}
