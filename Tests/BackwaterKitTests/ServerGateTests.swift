@testable import BackwaterKit
import Foundation
import Testing

@Suite struct ServerGateTests {
    private let token = [ServerHeader(name: "CF-Access-Client-Id", value: "id"), ServerHeader(name: "CF-Access-Client-Secret", value: "secret")]

    private func names(_ request: URLRequest) -> [String] { (request.allHTTPHeaderFields ?? [:]).keys.sorted() }

    @Test func onlyTheServerGetsTheHeaders() throws {
        let server = try #require(URL(string: "https://gate-one.example.org/music"))
        ServerGate.set(token, for: server)
        #expect(names(ServerGate.request(for: try #require(URL(string: "https://Gate-One.example.org:443/rest/ping")))) == ["CF-Access-Client-Id", "CF-Access-Client-Secret"])
        #expect(names(ServerGate.request(for: try #require(URL(string: "https://gate-one.example.org:8443/rest/ping")))).isEmpty)
        #expect(names(ServerGate.request(for: try #require(URL(string: "http://192.168.1.20:4533/rest/ping")))).isEmpty)
        ServerGate.set([], for: server)
        #expect(names(ServerGate.request(for: server)).isEmpty)
    }

    @Test func aRedirectDoesNotTakeThemElsewhere() throws {
        let plain = try #require(URL(string: "http://gate-two.example.org/rest/ping"))
        ServerGate.set(token, for: plain)
        var request = ServerGate.request(for: plain)
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        // The secure address of the same server.
        request.url = URL(string: "https://gate-two.example.org/rest/ping")
        #expect(names(ServerGate.redirected(request, from: plain)).count == 3)
        // Somebody else, who still learns what kind of answer is wanted.
        request.url = URL(string: "https://sign-in.example.com/")
        #expect(names(ServerGate.redirected(request, from: plain)) == ["Accept"])
        ServerGate.set([], for: plain)
    }

    @Test func aServerFromBeforeFoldersIsStillRead() throws {
        let old = #"{"id":"6E0F4B0C-8B1A-4C55-9C56-0D5B8A0D7C11","remoteURL":"https://music.example.org","username":"listener"}"#
        let server = try JSONDecoder().decode(ServerProfile.self, from: Data(old.utf8))
        #expect(server.folder == nil)
        #expect(server.displayHost == "music.example.org")
    }
}
