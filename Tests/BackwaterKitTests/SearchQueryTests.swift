import Testing
@testable import BackwaterKit

@Suite struct SearchQueryTests {
    @Test func keepsPlainQueriesAsTheyAre() {
        #expect(SearchQuery.candidates(for: "  iron   maiden ") == ["iron maiden"])
        #expect(SearchQuery.candidates(for: " \n") == [])
    }

    @Test func dropsSpokenCommandsAndConnectors() {
        #expect(SearchQuery.candidates(for: "Metti Aces High degli Iron Maiden") == ["Metti Aces High degli Iron Maiden", "Aces High Iron Maiden"])
        #expect(SearchQuery.candidates(for: "play Aces High by Iron Maiden") == ["play Aces High by Iron Maiden", "Aces High Iron Maiden"])
        #expect(SearchQuery.candidates(for: "cerca l\u{2019}album Powerslave") == ["cerca l\u{2019}album Powerslave", "Powerslave"])
    }

    @Test func neverReturnsAnEmptyQuery() {
        #expect(SearchQuery.candidates(for: "the") == ["the"])
        #expect(SearchQuery.candidates(for: "...") == ["..."])
    }
}
