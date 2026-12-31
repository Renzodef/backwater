import BackwaterKit
import Testing

@Suite struct ReplacedSongsTests {
    private func song(_ id: String, _ title: String, _ track: Int?, disc: Int? = nil, recording: String? = nil) -> Song {
        Song(id: id, title: title, track: track, discNumber: disc, musicBrainzId: recording)
    }

    @Test func findsTheSongThatTookThePlace() {
        let fresh = [song("n1", "Rotten Moon", 1), song("n2", "Fourth Degree", 2), song("n3", "Untitled", 3), song("n4", "Untitled", 4),
                     song("n5", "Other Side", 1, disc: 2, recording: "r5")]
        func successor(_ old: Song) -> String? { fresh.successor(of: old)?.id }
        #expect(successor(song("o1", "ROTTEN MOÓN", 1)) == "n1")
        #expect(successor(song("o1", "Rotten Moon", 7)) == "n1")
        #expect(successor(song("o2", "4th Degree", 2)) == "n2")
        #expect(successor(song("o4", "Untitled", 4)) == "n4")
        // The first disc has no number everywhere.
        #expect(successor(song("o1", "Another name", 1, disc: 1)) == "n1")
        #expect(successor(song("o5", "Rotten Moon", 1, recording: "r5")) == "n5")
        #expect(successor(song("o5", "Rotten Moon", 1, recording: "")) == "n1")
        #expect(successor(song("o9", "Bonus", 9)) == nil)
        #expect(successor(song("o9", "Bonus", nil)) == nil)
    }
}
