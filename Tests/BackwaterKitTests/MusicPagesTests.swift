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

@Suite struct MusicPagesTests {
    private static let artistID = "00000000-0000-4000-8000-000000000001"
    private static let albumID = "00000000-0000-4000-8000-000000000002"
    private static let editionID = "00000000-0000-4000-8000-000000000003"
    private static let artist = MusicSite.Subject.artist("Ines Morrow")
    private static let album = MusicSite.Subject.album("Low Tide", artist: "Ines Morrow")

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

    @Test(arguments: [
        (MusicSite.rateYourMusic, "https://rateyourmusic.com/artist/ines_morrow", "https://rateyourmusic.com/release/album/ines-morrow/low-tide/"),
        (.albumOfTheYear, "https://www.albumoftheyear.org/artist/1-ines-morrow/", "https://www.albumoftheyear.org/album/2-low-tide.php"),
        (.allMusic, "https://www.allmusic.com/artist/mn0000000001", "https://www.allmusic.com/album/mw0000000002"),
        (.discogs, "https://www.discogs.com/artist/1", "https://www.discogs.com/master/2"),
        (.lastFM, "https://www.last.fm/music/Ines+Morrow", "https://www.last.fm/music/Ines+Morrow/Low+Tide"),
        (.metalArchives, "https://www.metal-archives.com/bands/Ines_Morrow/1", "https://www.metal-archives.com/albums/Ines_Morrow/Low_Tide/2"),
        (.genius, "https://genius.com/artists/Ines-morrow", "https://genius.com/albums/Ines-morrow/Low-tide"),
        (.bandcamp, "https://inesmorrow.bandcamp.com/", "https://inesmorrow.bandcamp.com/album/low-tide"),
        (.qobuz, "https://www.qobuz.com/us-en/interpreter/ines-morrow/1", "https://www.qobuz.com/us-en/album/low-tide-ines-morrow/2"),
        (.spotify, "https://open.spotify.com/artist/1", "https://open.spotify.com/album/2"),
        (.tidal, "https://tidal.com/artist/1", "https://tidal.com/album/2"),
        (.deezer, "https://www.deezer.com/artist/1", "https://www.deezer.com/album/2"),
        (.youTubeMusic, "https://music.youtube.com/channel/1", "https://music.youtube.com/playlist?list=2"),
        (.youTube, "https://www.youtube.com/@inesmorrow", "https://www.youtube.com/playlist?list=3"),
        (.soundCloud, "https://soundcloud.com/inesmorrow", "https://soundcloud.com/inesmorrow/sets/low-tide"),
    ])
    func tellsThePageOfAnArtistFromThatOfAnAlbum(site: MusicSite, artist: String, album: String) throws {
        // Every site finds its own among all the others, whichever comes first.
        let pages = MusicPages(id: Self.albumID, links: [album, artist], isComplete: true)
        #expect(site.page(of: Self.artist, in: pages) == .known(try #require(URL(string: artist))))
        #expect(site.page(of: Self.album, in: pages) == .known(try #require(URL(string: album))))
    }

    @Test func staysOnTheChosenSite() {
        let pages = MusicPages(id: Self.artistID, links: [
            "https://rateyourmusic.com.example.org/artist/x", "https://notrateyourmusic.com/artist/x", "javascript:rateyourmusic.com/artist/x",
            "https://rateyourmusic.com/list/someone/artist", "https://open.spotify.com/track/1", "https://www.youtube.com/watch?v=1", "https://music.youtube.com/channel/1",
        ], isComplete: true)
        for site in [MusicSite.rateYourMusic, .spotify, .youTube] { #expect(site.page(of: Self.artist, in: pages) == nil) }
    }

    @Test func prefersTheAlbumToAnEditionAndTheShopAtHome() {
        let pages = MusicPages(id: Self.albumID, links: ["http://www.discogs.com/release/1", "http://www.discogs.com/master/2", "https://music.apple.com/us/album/3"], isComplete: true)
        #expect(MusicSite.discogs.page(of: Self.album, in: pages) == .known(URL(string: "https://www.discogs.com/master/2")!))
        #expect(MusicSite.appleMusic.page(of: Self.album, in: pages, locale: Locale(identifier: "it_IT")) == .known(URL(string: "https://music.apple.com/it/album/3")!))
    }

    @Test func findsTheArticleThroughWikidata() {
        let pages = MusicPages(id: Self.artistID, links: ["https://www.wikidata.org/wiki/Q123"], isComplete: true)
        #expect(MusicSite.wikipedia.page(of: Self.artist, in: pages, locale: Locale(identifier: "it_IT")) == .toCheck(URL(string: "https://www.wikidata.org/wiki/Special:GoToLinkedPage/itwiki,enwiki/Q123")!))
        #expect(MusicSite.wikipedia.page(of: Self.artist, in: pages, locale: Locale(identifier: "en_US")) == .toCheck(URL(string: "https://www.wikidata.org/wiki/Special:GoToLinkedPage/enwiki/Q123")!))
        #expect(MusicSite.wikipedia.page(of: Self.artist, in: MusicPages(id: Self.artistID, links: ["https://www.wikidata.org/wiki/Special:Search"], isComplete: true)) == nil)
        #expect(MusicSite.wikipedia.owns(URL(string: "https://it.wikipedia.org/wiki/Ines_Morrow")!))
        #expect(!MusicSite.wikipedia.owns(URL(string: "https://www.wikidata.org/wiki/Special:GoToLinkedPage")!))
    }

    @Test func usesTheIdentifierWhereItIsTheAddress() {
        let pages = MusicPages(id: Self.albumID, links: [], isComplete: true)
        #expect(MusicSite.musicBrainz.page(of: Self.album, in: pages) == .known(URL(string: "https://musicbrainz.org/release-group/\(Self.albumID)")!))
        #expect(MusicSite.listenBrainz.page(of: Self.artist, in: pages) == .known(URL(string: "https://listenbrainz.org/artist/\(Self.albumID)/")!))
        #expect(MusicSite.songkick.page(of: Self.album, in: MusicPages(id: Self.albumID, links: ["https://www.songkick.com/artists/1"], isComplete: true)) == nil)
    }

    // MARK: Asking

    @Test func asksForAnArtistByItsIdentifier() async throws {
        transport.answers["artist/\(Self.artistID)"] = "{\"id\":\"\(Self.artistID)\",\"relations\":\(Self.relations(["https://rateyourmusic.com/artist/ines_morrow"], ended: ["https://myspace.com/inesmorrow"]))}"
        let pages = try #require(await service.pages(of: .artist("Ines Morrow", id: Self.artistID.uppercased())))
        #expect(pages.id == Self.artistID && pages.isComplete)
        #expect(pages.links == ["https://rateyourmusic.com/artist/ines_morrow"])
        #expect(transport.asked.map { $0.url?.absoluteString } == ["https://musicbrainz.org/ws/2/artist/\(Self.artistID)?inc=url-rels&fmt=json"])
        #expect(transport.asked.first?.value(forHTTPHeaderField: "User-Agent") == "test")
    }

    @Test func tellsArtistsOfOneNameApartByTheirAlbums() async throws {
        let other = "00000000-0000-4000-8000-000000000009"
        transport.answers["release-group"] = "{\"release-groups\":[\(Self.found("High Tide", by: "Ines Morrow", id: other)),\(Self.found("Low Tide", by: "Somebody Else", id: other)),\(Self.found("Low tide", by: "Inés Morrow"))]}"
        transport.answers["artist/\(Self.artistID)"] = "{\"id\":\"\(Self.artistID)\"}"
        #expect(await service.pages(of: .artist("Ines Morrow", id: "", albums: ["Low Tide (Deluxe Edition)"]))?.id == Self.artistID)
        let query = try #require(transport.asked.first?.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems?.first { $0.name == "query" }?.value)
        #expect(query == "artist:\"Ines Morrow\" AND (releasegroup:\"Low Tide\")")
        // A name alone proves nothing.
        #expect(await service.pages(of: .artist("Ines Morrow")) == nil)
        #expect(transport.asked.count == 2)
    }

    @Test func looksAtTheOtherEditionsOnlyWhenAsked() async throws {
        let master = "https://www.discogs.com/master/2"
        transport.answers["release/\(Self.editionID)"] = Self.edition(["https://www.discogs.com/release/1"], album: [master])
        transport.answers["release"] = "{\"releases\":[\(Self.edition(["https://open.spotify.com/album/1"], album: [master])),\(Self.edition(["https://open.spotify.com/album/1", "https://www.deezer.com/album/4"], album: [master]))]}"
        let first = try #require(await service.pages(of: .album("Low Tide", artist: "Ines Morrow", id: Self.editionID)))
        #expect(first.id == Self.albumID && !first.isComplete)
        #expect(first.links == [master, "https://www.discogs.com/release/1"])
        #expect(transport.asked.count == 1)
        let all = try #require(await service.withAllEditions(first))
        #expect(all.isComplete)
        #expect(all.links == [master, "https://www.discogs.com/release/1", "https://open.spotify.com/album/1", "https://www.deezer.com/album/4"])
    }

    @Test func findsAnAlbumByNameWhenItsEditionIsUnknown() async throws {
        transport.answers["release-group"] = "{\"release-groups\":[\(Self.found("Low Tide Live", by: "Ines Morrow", id: Self.artistID).replacingOccurrences(of: Self.albumID, with: Self.editionID)),\(Self.found("Low Tide", by: "Ines Morrow"))]}"
        transport.answers["release"] = "{\"releases\":[\(Self.edition([], album: ["https://rateyourmusic.com/release/album/ines-morrow/low-tide/"]))]}"
        let pages = try #require(await service.pages(of: .album("Low Tide (Remastered)", artist: "Ines Morrow", id: Self.editionID)))
        #expect(pages.id == Self.albumID && pages.isComplete)
        #expect(MusicSite.rateYourMusic.page(of: Self.album, in: pages) != nil)
        #expect(await service.pages(of: .album("Low Tide", artist: "Various Artists")) == nil)
        #expect(await service.pages(of: .album("Low Tide", artist: "Nobody")) == nil)
    }
}
