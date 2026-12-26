import Foundation
import Testing
@testable import BackwaterKit

@Suite struct MusicSiteTests {
    @Test func looksForAnArtistOrAnAlbum() {
        let artist = MusicSite.Subject.artist("Ines Morrow")
        let album = MusicSite.Subject.album("Low Tide", artist: "Ines Morrow")
        #expect(MusicSite.rateYourMusic.address(of: artist)?.absoluteString == "https://rateyourmusic.com/search?searchterm=Ines%20Morrow&searchtype=a")
        #expect(MusicSite.rateYourMusic.address(of: album)?.absoluteString == "https://rateyourmusic.com/search?searchterm=Ines%20Morrow%20Low%20Tide&searchtype=l")
        #expect(MusicSite.spotify.address(of: album)?.absoluteString == "https://open.spotify.com/search/Ines%20Morrow%20Low%20Tide/albums")
        #expect(MusicSite.metalArchives.address(of: album)?.absoluteString == "https://www.metal-archives.com/search?searchString=Low%20Tide&type=album_title")
    }

    @Test(arguments: MusicSite.allCases)
    func keepsAnyNameInsideTheAddress(site: MusicSite) throws {
        let name = "Años & Más/Más? #1 + 100% “ナイト”"
        for subject in [MusicSite.Subject.artist(name), .album(name, artist: "A&B=C")] {
            if case .album = subject, Self.artistsOnly.contains(site) { continue }
            let url = try #require(site.address(of: subject))
            #expect(url.scheme == "https")
            #expect(url.fragment() == nil)
            #expect(!url.absoluteString.contains("+"))
            #expect(url.absoluteString.removingPercentEncoding?.contains(name) == true)
        }
        #expect(site.address(of: .artist(" ")) == nil)
    }

    private static let artistsOnly: [MusicSite] = [.whoSampled, .setlistFM, .songkick]

    @Test func offersNothingWhereASiteHasNoAlbums() {
        for site in Self.artistsOnly {
            #expect(site.address(of: .artist("Ines Morrow"))?.absoluteString.contains("=Ines%20Morrow") == true)
            #expect(site.address(of: .album("Low Tide", artist: "Ines Morrow")) == nil)
        }
        #expect(MusicSite.Kind.allCases.flatMap(\.sites).count == MusicSite.allCases.count)
    }

    @Test(arguments: [("it_IT", "it", "it-it"), ("en_AU", "en", "us-en"), ("de_CH", "de", "us-en"), ("fil_PH", "en", "us-en"), ("fr_FR", "fr", "fr-fr")])
    func speaksTheLanguageOfTheDevice(locale: String, wikipedia: String, shop: String) {
        let album = MusicSite.Subject.album("Low Tide", artist: "Ines Morrow")
        let locale = Locale(identifier: locale)
        #expect(MusicSite.wikipedia.address(of: album, locale: locale)?.absoluteString == "https://\(wikipedia).wikipedia.org/w/index.php?search=Ines%20Morrow%20Low%20Tide")
        #expect(MusicSite.qobuz.address(of: album, locale: locale)?.absoluteString == "https://www.qobuz.com/\(shop)/search/albums/Ines%20Morrow%20Low%20Tide")
    }

    @Test func leavesOutWhatTheSitesDoNotFileUnder() {
        let address = MusicSite.discogs.address(of: .album("Harbour Lights (2011 Remaster) [Bonus Tracks]", artist: "Various Artists"))
        #expect(address?.absoluteString == "https://www.discogs.com/search?q=Harbour%20Lights&type=master")
        #expect(MusicSite.withoutEdition("Songs (from the North)") == "Songs (from the North)")
        #expect(MusicSite.withoutEdition("(Deluxe)") == "(Deluxe)")
    }
}
