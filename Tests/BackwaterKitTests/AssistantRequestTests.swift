import Foundation
import Testing
@testable import BackwaterKit

@Suite struct AssistantRequestTests {
    private func box(_ requests: String) -> [String] { ["Where I stopped", #"{"backwater":1,"requests":[\#(requests)]}"#] }

    @Test func readsWhatAnAssistantWrote() {
        let requests = AssistantBox.requests(in: box("""
            {"id":"a","at":1798390000,"do":"play","music":["album:x1","song:s:2"],"when":"next","shuffle":true,"device":"iphone","from":"Harbor"},
            {"id":"b","at":1798390001,"do":"download","music":["favorites"]},
            {"id":"c","at":1798390002,"do":"refresh"},
            {"id":"d","at":1798390003,"do":"close","device":"iphone"}
            """))
        #expect(requests == [
            AssistantRequest(id: "a", date: Date(timeIntervalSince1970: 1_798_390_000), action: .play(.next, shuffled: true),
                             music: [.album("x1"), .song("s:2")], device: "iphone", sender: "Harbor"),
            AssistantRequest(id: "b", date: Date(timeIntervalSince1970: 1_798_390_001), action: .download, music: [.favorites]),
            AssistantRequest(id: "c", date: Date(timeIntervalSince1970: 1_798_390_002), action: .refresh),
            AssistantRequest(id: "d", date: Date(timeIntervalSince1970: 1_798_390_003), action: .control(.close), device: "iphone"),
        ])
    }

    @Test func skipsWhatItDoesNotKnow() {
        let requests = AssistantBox.requests(in: box("""
            {"id":"a","at":1,"do":"dance"},{"id":"b","at":1,"do":"play","music":["mood:calm"]},{"id":"c","at":1,"do":"play","music":["album:x"],"when":"soon"},
            7,{"id":"d","at":1,"do":"download","music":["mood:calm","album:x"]}
            """))
        #expect(requests?.map(\.id) == ["d"])
        #expect(requests?.first?.music == [.album("x")])
        #expect(AssistantBox.requests(in: [#"{"backwater":1,"#]) == [])
    }

    @Test func otherBookmarksAreNoReasonToLookOften() {
        #expect(AssistantBox.requests(in: []) == nil)
        #expect(AssistantBox.requests(in: ["Where I stopped", ""]) == nil)
        #expect(AssistantBox.requests(in: box("")) == [])
    }

    @Test func knowsWhetherAServerWantsToSendNotifications() {
        #expect(AssistantBox.push(in: box("")) == nil)
        #expect(AssistantBox.push(in: ["Where I stopped", #"{"backwater":1,"push":"alert","requests":[]}"#]) == .alert)
        #expect(AssistantBox.push(in: [#"{"backwater":1,"push":"silent","requests":[]}"#]) == .silent)
        #expect(AssistantBox.push(in: [#"{"backwater":1,"push":"pigeon","requests":[]}"#]) == nil)
        #expect(AssistantBox.requests(in: [#"{"backwater":1,"push":"pigeon","requests":[]}"#]) == [])
    }

    @Test func leavesTheAddressOfTheDevice() {
        let address = PushAddress(device: "iphone", tag: "0A1B", token: Data([0x00, 0xAB, 0xFF]), environment: .production)
        // `mcp/backwater_mcp.py` reads this, and knows it by how it begins.
        #expect(address.comment == #"{"backwater-push":1,"device":"iphone","environment":"production","tag":"0A1B","token":"00abff"}"#)
        let bookmarks = [SongBookmark(songID: "a", comment: "Where I stopped"),
                         SongBookmark(songID: "b", comment: #"{"backwater":1,"push":"alert","requests":[]}"#),
                         SongBookmark(songID: "c", comment: address.comment.replacingOccurrences(of: "0A1B", with: "FFFF")),
                         SongBookmark(songID: "d", comment: address.comment)]
        #expect(PushAddress.bookmark(of: "0A1B", in: bookmarks)?.songID == "d")
        #expect(PushAddress.bookmark(of: "1111", in: bookmarks) == nil)
        // It is no box of requests, so it gives no reason to look often.
        #expect(AssistantBox.requests(in: [address.comment]) == nil)
    }

    @Test func leavesWhatIsStillToDo() {
        let now = Date(timeIntervalSince1970: 1_798_390_000)
        func request(_ id: String, _ action: AssistantRequest.Action, ago: TimeInterval = 10, device: String? = "iphone") -> AssistantRequest {
            AssistantRequest(id: id, date: now - ago, action: action, music: [.album("x")], device: device)
        }
        func open(_ requests: [AssistantRequest], handled: Set<String> = []) -> [String] {
            AssistantBox.open(requests, handled: handled, device: "iphone", now: now).map(\.id)
        }
        let play = AssistantRequest.Action.play(.now, shuffled: false), queue = AssistantRequest.Action.play(.last, shuffled: false)
        #expect(open([request("a", play), request("b", .download, device: "mac"), request("c", .refresh, device: nil)]) == ["a", "c"])
        #expect(open([request("a", play), request("b", .download)], handled: ["a"]) == ["b"])
        // The newest wish replaces the queue, so what came before it is of no use. A download still is.
        #expect(open([request("a", play), request("b", queue), request("c", .download), request("d", play), request("e", queue)]) == ["c", "d", "e"])
        #expect(open([request("a", play, ago: 90_000), request("b", .download, ago: 90_000)]) == ["b"])
        #expect(open([request("a", queue), request("b", queue)]) == ["a", "b"])

        // Controls are for this moment. Music that was asked for before a stop is not wanted afterwards, however long ago that was.
        let next = AssistantRequest.Action.control(.next), stop = AssistantRequest.Action.control(.stop)
        #expect(open([request("a", play), request("b", next), request("c", next)]) == ["a", "b", "c"])
        #expect(open([request("a", play), request("b", .download), request("c", stop), request("d", queue)]) == ["b", "c", "d"])
        #expect(open([request("a", play, ago: 400), request("b", next, ago: 300), request("c", next, ago: 100)]) == ["a", "c"])
        #expect(open([request("a", play, ago: 400), request("b", .control(.close), ago: 300)]) == [])
        #expect(open([request("a", next), request("b", play)]) == ["b"])
    }

    @Test func answersInABookmarkOfTheDevice() {
        var answers = AssistantAnswers(device: "iphone", tag: "0A1B")
        answers.add(AssistantAnswer(id: "r1", state: .paused, song: "s1"))
        answers.add(AssistantAnswer(id: "r2", state: .closed, remark: .visible))
        // `mcp/backwater_mcp.py` reads this, and knows it by how it begins.
        #expect(answers.comment == #"{"backwater-done":1,"device":"iphone","done":[{"id":"r1","song":"s1","state":"paused"},{"id":"r2","remark":"visible","state":"closed"}],"tag":"0A1B"}"#)
        let bookmarks = [SongBookmark(songID: "a", comment: "Where I stopped"),
                         SongBookmark(songID: "b", comment: answers.comment.replacingOccurrences(of: "0A1B", with: "FFFF")),
                         SongBookmark(songID: "c", comment: answers.comment)]
        let mine = AssistantAnswers.bookmark(of: "0A1B", in: bookmarks)
        #expect(mine?.songID == "c")
        #expect(AssistantAnswers.bookmark(of: "1111", in: bookmarks) == nil)
        // Neither side takes it for a request or for an address.
        #expect(AssistantBox.requests(in: [answers.comment]) == nil)
        #expect(PushAddress.bookmark(of: "0A1B", in: bookmarks) == nil)

        var later = AssistantAnswers(device: "iphone", tag: "0A1B", after: mine)
        #expect(later == answers)
        for number in 3...8 { later.add(AssistantAnswer(id: "r\(number)", state: .playing)) }
        #expect(later.answers.map(\.id) == ["r4", "r5", "r6", "r7", "r8"])
    }
}
