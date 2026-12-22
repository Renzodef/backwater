import Foundation
import Testing
@testable import BackwaterKit

@Suite struct LyricsTests {
    @Test func parsesTimestampsOffsetsAndRepeatedLines() throws {
        let text = """
        [ar: Someone]
        [offset: 500]
        [00:12.50]First line
        [00:20.00][01:10.00]Chorus
        [00:16]Second line
        """
        let lyrics = try #require(Lyrics(lrc: text))
        #expect(lyrics.isSynced)
        #expect(lyrics.lines.map(\.text) == ["First line", "Second line", "Chorus", "Chorus"])
        #expect(lyrics.lines.map(\.start) == [12.0, 15.5, 19.5, 69.5])
    }

    @Test func plainTextStaysUnsynced() throws {
        let lyrics = try #require(Lyrics(lrc: "one\n\ntwo"))
        #expect(!lyrics.isSynced)
        #expect(lyrics.lines.map(\.text) == ["one", "two"])
        #expect(lyrics.lineIndex(at: 10) == nil)
        #expect(Lyrics(lrc: "  \n ") == nil)
    }

    @Test func findsCurrentLineByTime() throws {
        let lyrics = try #require(Lyrics(lrc: "[00:05.00]a\n[00:10.00]b\n[00:15.00]c"))
        #expect(lyrics.lineIndex(at: 0) == nil)
        #expect(lyrics.lineIndex(at: 5) == 0)
        #expect(lyrics.lineIndex(at: 9.99) == 0)
        #expect(lyrics.lineIndex(at: 10) == 1)
        #expect(lyrics.lineIndex(at: 500) == 2)
    }

    @Test func windowStartsAtCurrentLineAndSkipsBlanks() throws {
        let lyrics = try #require(Lyrics(lrc: "[00:05.00]a\n[00:08.00]\n[00:10.00]b\n[00:15.00]c\n[00:20.00]d"))
        #expect(lyrics.window(at: 0, count: 2).map(\.text) == ["a", "b"])
        #expect(lyrics.window(at: 9, count: 3).map(\.text) == ["a", "b", "c"])
        #expect(lyrics.window(at: 12, count: 3).map(\.text) == ["b", "c", "d"])
        #expect(lyrics.window(at: 99, count: 3).map(\.text) == ["d"])
        #expect(lyrics.window(at: 12, count: 0).isEmpty)
    }

    @Test func unsyncedServerLyricsWithEmbeddedTimestampsBecomeSynced() {
        let structured = LyricsBody.Structured(lang: "ita", offset: nil, synced: false,
                                               line: Lenient(wrappedValue: [.init(start: nil, value: "[00:01.00]uno"), .init(start: nil, value: "[00:02.00]due")]))
        let lyrics = Lyrics(structured: structured)
        #expect(lyrics.isSynced)
        #expect(lyrics.language == "ita")
        #expect(lyrics.lines.map(\.start) == [1, 2])
    }

    @Test func karaokeFrameFollowsTheSong() throws {
        let lyrics = try #require(Lyrics(lrc: "[00:05.00]a\n[00:08.00]\n[00:10.00]b\n[00:15.00]c\n[00:20.00]d"))
        #expect(lyrics.karaokeFrame(at: nil, upcoming: 2) == .init(upcoming: ["a", "b"]))
        #expect(lyrics.karaokeFrame(at: 0, upcoming: 2) == .init(current: "a", upcoming: ["b", "c"]))
        #expect(lyrics.karaokeFrame(at: 1, upcoming: 2) == .init(previous: "a", upcoming: ["b", "c"]))
        #expect(lyrics.karaokeFrame(at: 2, upcoming: 2) == .init(previous: "a", current: "b", upcoming: ["c", "d"]))
        #expect(lyrics.karaokeFrame(at: 4, upcoming: 2) == .init(previous: "c", current: "d"))
        #expect(lyrics.karaokeFrame(at: 99, upcoming: 1) == .init(upcoming: ["a"]))
    }

    @Test func karaokeNeedsSyncedLyrics() throws {
        let lyrics = try #require(Lyrics(lrc: "one\ntwo"))
        #expect(lyrics.karaokeFrame(at: 0) == nil)
    }
}
