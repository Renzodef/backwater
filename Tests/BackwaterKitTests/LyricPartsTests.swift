import Foundation
import Testing
@testable import BackwaterKit

@Suite struct LyricPartsTests {
    @Test func longLinesComeInEvenParts() {
        #expect(LyricParts.split("Out past the harbour", limit: 46) == ["Out past the harbour"])
        #expect(LyricParts.split("   ", limit: 46).isEmpty)
        let long = "And all the boats that never came were singing in the harbour while the rain fell"
        let parts = LyricParts.split(long, limit: 46)
        #expect(parts.count == 2)
        #expect(parts.joined(separator: " ") == long)
        #expect(parts.allSatisfy { $0.count <= 46 && $0.count > 30 })
    }

    @Test func linesWithoutSpacesAreCutToo() {
        let long = String(repeating: "海の向こうの光", count: 6)
        let parts = LyricParts.split(long, limit: 46)
        #expect(parts.count == 2)
        #expect(parts.joined() == long)
        let word = String(repeating: "abcdefghij", count: 7)
        #expect(LyricParts.split(word, limit: 46).joined() == word)
        #expect(LyricParts.split(word, limit: 46).allSatisfy { $0.count <= 46 })
    }

    @Test func partsShareTheTimeOfTheirLine() throws {
        let lyrics = try #require(Lyrics(lrc: "[00:10.00]one two three four\n[00:18.00]\n[00:20.00]end"))
        let words = try #require(LyricParts(lyrics, limit: 10))
        #expect(words.parts.map(\.text) == ["one two", "three four", nil, "end"])
        #expect(words.parts.map(\.line) == [0, 0, 1, 2])
        #expect(words.parts[1].start > 12 && words.parts[1].start < 15)
        #expect(words.index(line: nil, at: 11) == nil)
        #expect(words.index(line: 0, at: 9) == 0)
        #expect(words.index(line: 0, at: 17) == 1)
        // The player decides which line it is, the time only which part of it.
        #expect(words.index(line: 1, at: 11) == 2)
        #expect(words.wait(after: 0, at: 10) == words.parts[1].start - 10)
        #expect(words.wait(after: 1, at: 17) == nil)
        #expect(words.wait(after: nil, at: 0) == nil)
        #expect(words.wait(after: 3, at: 21) == nil)
    }

    @Test func lyricsWithoutTimesHaveNoParts() throws {
        #expect(LyricParts(try #require(Lyrics(lrc: "one\ntwo")), limit: 46) == nil)
    }

    @Test func aScreenWithFiveTextsIsOnlyFilledAgainWhenTheyAreUsedUp() {
        let cards = (0..<8).map { TextDeck.Card(id: "\($0)", text: "line \($0)") }
        var deck = TextDeck()
        #expect(deck.show([]) == .stay)
        #expect(deck.show(cards) == .deal(Array(cards[..<5])))
        #expect(deck.show(cards) == .stay)
        #expect(deck.show(Array(cards[1...])) == .turn(to: "1"))
        #expect(deck.show(Array(cards[4...])) == .turn(to: "4"))
        #expect(deck.show(cards) == .turn(to: "0"))
        #expect(deck.show(Array(cards[5...])) == .deal(Array(cards[5...])))
        // The same place in another song has another text.
        #expect(deck.show([.init(id: "5", text: "other")]) == .deal([.init(id: "5", text: "other")]))
        deck.clear()
        #expect(deck.show([.init(id: "5", text: "other")]) != .stay)
    }
}
