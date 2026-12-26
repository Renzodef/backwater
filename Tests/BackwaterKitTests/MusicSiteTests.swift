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
            let url = try #require(site.address(of: subject))
            #expect(url.scheme == "https")
            #expect(url.fragment() == nil)
            #expect(!url.absoluteString.contains("+"))
            #expect(url.absoluteString.removingPercentEncoding?.contains(name) == true)
        }
        #expect(site.address(of: .artist(" ")) == nil)
    }

    @Test func leavesOutWhatTheSitesDoNotFileUnder() {
        let address = MusicSite.discogs.address(of: .album("Harbour Lights (2011 Remaster) [Bonus Tracks]", artist: "Various Artists"))
        #expect(address?.absoluteString == "https://www.discogs.com/search?q=Harbour%20Lights&type=master")
        #expect(MusicSite.withoutEdition("Songs (from the North)") == "Songs (from the North)")
        #expect(MusicSite.withoutEdition("(Deluxe)") == "(Deluxe)")
    }
}
