import Foundation
import Testing
@testable import BackwaterKit

/// Answers like MusicBrainz, by the last part of the path.
private final class PagesTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [URLRequest] = []
    var answers: [String: String] = [:]
    var asked: [URLRequest] { lock.withLock { log } }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        lock.withLock { log.append(request) }
        let answer = answers[request.url!.pathComponents.dropFirst(3).joined(separator: "/")]
        return (Data((answer ?? "{\"error\":\"Not Found\"}").utf8),
                HTTPURLResponse(url: request.url!, statusCode: answer == nil ? 404 : 200, httpVersion: nil, headerFields: nil)!)
    }
}

@Suite struct RateYourMusicTests {
    private static let artistID = "00000000-0000-4000-8000-000000000001"
    private static let albumID = "00000000-0000-4000-8000-000000000002"
    private static let editionID = "00000000-0000-4000-8000-000000000003"
    private static let artist = RateYourMusic.Subject.artist("Ines Morrow")
    private static let album = RateYourMusic.Subject.album("Low Tide", artist: "Ines Morrow")

    private let transport = PagesTransport()
    private var service: ListenBrainz { ListenBrainz(userAgent: "test", transport: transport, pace: 0) }

    private static func relations(_ links: [String], ended: [String] = []) -> String {
        "[" + (links.map { "{\"url\":{\"resource\":\"\($0)\"},\"ended\":false}" } + ended.map { "{\"url\":{\"resource\":\"\($0)\"},\"ended\":true}" } + ["{\"type\":\"member of band\"}"]).joined(separator: ",") + "]"
    }

    private static func edition(_ links: [String], album: [String]) -> String {
        "{\"release-group\":{\"id\":\"\(albumID)\",\"relations\":\(relations(album))},\"relations\":\(relations(links))}"
    }

    private static func found(_ title: String, by name: String, id: String = artistID) -> String {
        "{\"id\":\"\(albumID)\",\"title\":\"\(title)\",\"artist-credit\":[{\"name\":\"\(name)\",\"artist\":{\"id\":\"\(id)\",\"name\":\"\(name)\"}}]}"
    }

    // MARK: Which address

    private static let artistPage = "https://rateyourmusic.com/artist/ines_morrow"
    private static let albumPage = "https://rateyourmusic.com/release/album/ines-morrow/low-tide/"

    @Test func looksForAnArtistOrAnAlbum() {
        #expect(RateYourMusic.search(for: Self.artist)?.absoluteString == "https://rateyourmusic.com/search?searchterm=Ines%20Morrow&searchtype=a")
        #expect(RateYourMusic.search(for: Self.album)?.absoluteString == "https://rateyourmusic.com/search?searchterm=Ines%20Morrow%20Low%20Tide&searchtype=l")
        #expect(RateYourMusic.search(for: .artist(" ")) == nil)
    }

    @Test func keepsAnyNameInsideTheAddress() throws {
        let name = "Años & Más/Más? #1 + 100% “ナイト”"
        for subject in [RateYourMusic.Subject.artist(name), .album(name, artist: "A&B=C")] {
            let url = try #require(RateYourMusic.search(for: subject))
            #expect(url.host() == "rateyourmusic.com" && url.fragment() == nil)
            #expect(!url.absoluteString.contains("+"))
            #expect(url.absoluteString.removingPercentEncoding?.contains(name) == true)
        }
    }

    @Test func leavesOutWhatTheSiteDoesNotFileUnder() {
        let address = RateYourMusic.search(for: .album("Harbour Lights (2011 Remaster) [Bonus Tracks]", artist: "Various Artists"))
        #expect(address?.absoluteString == "https://rateyourmusic.com/search?searchterm=Harbour%20Lights&searchtype=l")
        #expect(RateYourMusic.withoutEdition("Songs (from the North)") == "Songs (from the North)")
        #expect(RateYourMusic.withoutEdition("(Deluxe)") == "(Deluxe)")
    }

    @Test func tellsThePageOfAnArtistFromThatOfAnAlbum() {
        let links = ["https://www.discogs.com/artist/1", Self.albumPage, Self.artistPage.replacingOccurrences(of: "https", with: "http")]
        #expect(RateYourMusic.page(of: Self.artist, among: links)?.absoluteString == Self.artistPage)
        #expect(RateYourMusic.page(of: Self.album, among: links)?.absoluteString == Self.albumPage)
    }

    @Test func staysOnTheSite() {
        let links = ["https://rateyourmusic.com.example.org/artist/x", "https://notrateyourmusic.com/artist/x", "javascript:rateyourmusic.com/artist/x",
                     "https://rateyourmusic.com/list/someone/artist/"]
        #expect(RateYourMusic.page(of: Self.artist, among: links) == nil)
    }

    // MARK: Asking

    @Test func asksForAnArtistByItsIdentifier() async throws {
        transport.answers["artist/\(Self.artistID)"] = "{\"id\":\"\(Self.artistID)\",\"relations\":\(Self.relations([Self.artistPage], ended: ["https://rateyourmusic.com/artist/old_name"]))}"
        let page = try #require(await service.page(of: .artist("Ines Morrow", id: Self.artistID.uppercased())))
        #expect(page.url?.absoluteString == Self.artistPage)
        #expect(transport.asked.map { $0.url?.absoluteString } == ["https://musicbrainz.org/ws/2/artist/\(Self.artistID)?inc=url-rels&fmt=json"])
        #expect(transport.asked.first?.value(forHTTPHeaderField: "User-Agent") == "test")
    }

    @Test func remembersThatNobodyAddedThePage() async throws {
        transport.answers["artist/\(Self.artistID)"] = "{\"id\":\"\(Self.artistID)\",\"relations\":\(Self.relations([], ended: [Self.artistPage]))}"
        let page = try #require(await service.page(of: .artist("Ines Morrow", id: Self.artistID)))
        #expect(page.url == nil && page.isFresh())
        #expect(!page.isFresh(at: Date(timeIntervalSinceNow: RateYourMusic.Page.lifetime + 60)))
    }

    @Test func tellsArtistsOfOneNameApartByTheirAlbums() async throws {
        let other = "00000000-0000-4000-8000-000000000009"
        transport.answers["release-group"] = "{\"release-groups\":[\(Self.found("High Tide", by: "Ines Morrow", id: other)),\(Self.found("Low Tide", by: "Somebody Else", id: other)),\(Self.found("Low tide", by: "Inés Morrow"))]}"
        transport.answers["artist/\(Self.artistID)"] = "{\"id\":\"\(Self.artistID)\",\"relations\":\(Self.relations([Self.artistPage]))}"
        #expect(await service.page(of: .artist("Ines Morrow", id: "", albums: ["Low Tide (Deluxe Edition)"]))?.url?.absoluteString == Self.artistPage)
        let query = try #require(transport.asked.first?.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems?.first { $0.name == "query" }?.value)
        #expect(query == "artist:\"Ines Morrow\" AND (releasegroup:\"Low Tide\")")
        // A name alone proves nothing.
        #expect(await service.page(of: .artist("Ines Morrow")) == nil)
        #expect(transport.asked.count == 2)
    }

    @Test func findsAnAlbumThroughOneOfItsEditions() async throws {
        transport.answers["release/\(Self.editionID)"] = Self.edition(["https://www.discogs.com/release/1"], album: [Self.albumPage])
        #expect(await service.page(of: .album("Low Tide", artist: "Ines Morrow", id: Self.editionID))?.url?.absoluteString == Self.albumPage)
        #expect(transport.asked.count == 1)
    }

    @Test func findsAnAlbumByNameWhenItsEditionIsUnknown() async throws {
        transport.answers["release-group"] = "{\"release-groups\":[\(Self.found("Low Tide Live", by: "Ines Morrow", id: Self.artistID).replacingOccurrences(of: Self.albumID, with: Self.editionID)),\(Self.found("Low Tide", by: "Ines Morrow"))]}"
        transport.answers["release-group/\(Self.albumID)"] = "{\"id\":\"\(Self.albumID)\",\"relations\":\(Self.relations([Self.albumPage]))}"
        #expect(await service.page(of: .album("Low Tide (Remastered)", artist: "Ines Morrow", id: Self.editionID))?.url?.absoluteString == Self.albumPage)
        #expect(await service.page(of: .album("Low Tide", artist: "Various Artists")) == nil)
        #expect(await service.page(of: .album("Low Tide", artist: "Nobody")) == nil)
    }
}
