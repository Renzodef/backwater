import Foundation
import Testing
@testable import BackwaterKit

@Suite struct LyricWordsTests {
    private func lyrics(_ structured: String) async throws -> Lyrics {
        let transport = StubTransport()
        transport.stub("getLyricsBySongId", #"{"subsonic-response":{"status":"ok","lyricsList":{"structuredLyrics":[\#(structured)]}}}"#)
        let client = SubsonicClient(baseURL: URL(string: "https://music.example.org")!, credentials: SubsonicCredentials(username: "u", password: "p"), transport: transport)
        let lyrics = try #require(try await client.lyrics(songID: "s1"))
        #expect(transport.query()["enhanced"] == ["true"])
        return lyrics
    }

    private func texts(_ line: LyricLine) -> [String] {
        line.pieces.filter { $0.word != nil }.map(\.text)
    }

    @Test func readsWordsFromTheServer() async throws {
        let lyrics = try await lyrics(#"""
        {"kind":"translation","lang":"ita","synced":true,"line":[{"start":1000,"value":"No"}]},
        {"kind":"main","lang":"eng","synced":true,"line":[{"start":1000,"value":"È la la land"},{"start":4000,"value":"Plain"}],
         "cueLine":[{"index":0,"start":1000,"end":3500,"value":"È la la land","cue":[
           {"start":1000,"value":"È","byteStart":0,"byteEnd":1},{"start":1500,"value":"la","byteStart":3,"byteEnd":4},
           {"start":2000,"value":"la","byteStart":6,"byteEnd":7},{"start":2500,"value":"land","byteStart":9,"byteEnd":12}]}]}
        """#)
        #expect(lyrics.language == "eng")
        let line = lyrics.lines[0]
        #expect(line.words == [LyricWord(start: 1, end: 1.5, range: 0..<1), LyricWord(start: 1.5, end: 2, range: 2..<4),
                               LyricWord(start: 2, end: 2.5, range: 5..<7), LyricWord(start: 2.5, end: 3.5, range: 8..<12)])
        #expect(line.pieces.map(\.text) == ["È", " ", "la", " ", "la", " ", "land"])
        #expect(lyrics.lines[1].words == nil)
        #expect(lyrics.lines[1].pieces.map(\.text) == ["Plain"])
    }

    @Test func voicesShareALineAndOddWordsAreIgnored() async throws {
        let lyrics = try await lyrics(#"""
        {"synced":true,"offset":500,"line":[{"start":1000,"value":"Come home (come home)"},{"start":5000,"value":"Other text"}],
         "cueLine":[{"index":0,"value":"Come home","cue":[{"start":1000,"end":1400,"value":"Come"},{"start":1400,"end":2000,"value":"home"}]},
                    {"index":0,"value":"(come home)","cue":[{"start":1800,"end":2200,"value":"(come"},{"start":2200,"end":2600,"value":"home)"}]},
                    {"index":1,"value":"Not this","cue":[{"start":5000,"end":5200,"value":"Not"}]}]}
        """#)
        #expect(texts(lyrics.lines[0]) == ["Come", "home", "(come", "home)"])
        #expect(lyrics.lines[0].start == 1.5)
        #expect(lyrics.lines[0].words?.map(\.start) == [1.5, 1.9, 2.3, 2.7])
        #expect(lyrics.lines[1].words == nil)
    }

    @Test func readsStampsInTheText() throws {
        let lyrics = try #require(Lyrics(lrc: """
        [00:10.00]<00:10.00> Out <00:10.50> past <00:11.00> the har<00:11.40>bour <00:12.00>
        [00:20.00][00:30.00]Salt <00:20.50>wind
        [00:25.00]No stamps
        """))
        #expect(lyrics.lines.map(\.text) == ["Out past the harbour", "Salt wind", "No stamps", "Salt wind"])
        #expect(texts(lyrics.lines[0]) == ["Out", "past", "the har", "bour"])
        #expect(lyrics.lines[0].words?.last == LyricWord(start: 11.4, end: 12, range: 16..<20))
        #expect(lyrics.lines[1].words?.map(\.start) == [20, 20.5])
        #expect(lyrics.lines[3].words?.map(\.start) == [30, 30.5])
        #expect(lyrics.lines[2].words == nil)
    }

    @Test func stampsNeverShowInPlainText() throws {
        #expect(try #require(Lyrics(lrc: "<00:01.00>Hello <00:02.00>there")).lines.map(\.text) == ["Hello there"])
        // Not a stamp.
        #expect(try #require(Lyrics(lrc: "a < b > c")).lines.map(\.text) == ["a < b > c"])
    }

    @Test func fillsAWordWhileItIsSung() {
        let word = LyricWord(start: 2, end: 4, range: 0..<3)
        #expect([1, 2, 3, 4, 9].map(word.progress) == [0, 0, 0.5, 1, 1])
        #expect(LyricWord(start: 2, end: 2, range: 0..<3).progress(at: 2.1) == 1)
        #expect(LyricWord(start: 2, range: 0..<3).progress(at: 9) == 1)
    }

    @Test func keepsWordsInTheCopyOnTheDevice() throws {
        let lyrics = try #require(Lyrics(lrc: "[00:10.00]<00:10.00>Out <00:10.50>past"))
        #expect(try JSONDecoder().decode(Lyrics.self, from: JSONEncoder().encode(lyrics)) == lyrics)
        let old = #"{"lines":[{"id":0,"start":1,"text":"One"}],"isSynced":true}"#
        #expect(try JSONDecoder().decode(Lyrics.self, from: Data(old.utf8)).lines[0].words == nil)
    }
}
