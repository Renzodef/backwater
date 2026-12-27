import Foundation
import Testing
@testable import BackwaterKit

@Suite struct SimilarMusicTests {
    private let transport = StubTransport()
    private let song = Song(id: "s0", title: "Kelp", artist: "Ardesia", artistId: "a", genre: "Folk")

    private var client: SubsonicClient {
        SubsonicClient(baseURL: URL(string: "https://music.example.org")!, credentials: SubsonicCredentials(username: "u", password: "p"), transport: transport)
    }

    private func stub(_ endpoint: String, _ name: String, _ ids: some Sequence<Int>, prefix: String) {
        let songs = ids.map { #"{"id":"\#(prefix)\#($0)","title":"\#(prefix) \#($0)"}"# }.joined(separator: ",")
        transport.stub(endpoint, #"{"subsonic-response":{"status":"ok","\#(name)":{"song":[\#(songs)]}}}"#)
    }

    @Test func leavesOutWhatTheQueueHas() {
        let candidates = [song, Song(id: "other", title: "KELP", artist: "Ardesia", artistId: "a"), Song(id: "s1", title: "One"), Song(id: "s1", title: "One"), Song(id: "s2", title: "Two")]
        #expect(SimilarMusic.new(in: candidates, besides: [song]).map(\.id) == ["s1", "s2"])
        #expect(SimilarMusic.new(in: candidates, besides: [], count: 2).map(\.id) == ["s0", "s1"])
    }

    @Test func isContentWithEnoughSimilarSongs() async throws {
        stub("getSimilarSongs", "similarSongs", 0..<40, prefix: "x")
        let songs = try await client.musicLike(["album", "s0"], after: song, besides: [song])
        #expect(songs.count == SimilarMusic.count)
        #expect(transport.requests.count == 1)
        #expect(transport.query()["id"] == ["album"])
    }

    @Test func fillsUpWithTheGenre() async throws {
        stub("getSimilarSongs", "similarSongs", 0..<3, prefix: "x")
        stub("getRandomSongs", "randomSongs", 0..<50, prefix: "g")
        let songs = try await client.musicLike(["s0"], after: song, besides: [song])
        #expect(songs.prefix(4).map(\.id) == ["x0", "x1", "x2", "g0"])
        #expect(songs.count == SimilarMusic.count)
        #expect(transport.query(1)["genre"] == ["Folk"])
    }

    @Test func worksWithoutSuchAnAnswer() async throws {
        // Status 404 for similar songs.
        stub("getRandomSongs", "randomSongs", 0..<2, prefix: "g")
        #expect(try await client.musicLike(["s0"], after: song, besides: [song]).map(\.id) == ["g0", "g1"])
        #expect(try await client.musicLike(["s0"], after: Song(id: "s9", title: "No genre"), besides: []).isEmpty)
        let nobody = SubsonicClient(baseURL: client.baseURL, credentials: client.credentials, transport: DeadTransport())
        await #expect(throws: SubsonicError.self) { try await nobody.musicLike(["s0"], after: song, besides: []) }
    }
}

private struct DeadTransport: HTTPTransport {
    func data(for request: URLRequest) async throws -> (Data, URLResponse) { throw URLError(.timedOut) }
}
