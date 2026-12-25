import BackwaterKit
import CoreGraphics
import Foundation

/// The songs with a heart, as a playlist that is always there. The server keeps the hearts, but it has no such playlist,
/// so nobody can rename or delete it: a song joins with its heart and leaves without it.
extension Playlist {
    static let favoritesID = "backwater.favorites"

    var isFavorites: Bool { id == Self.favoritesID }

    /// Hearts have a date. Other playlists have the order in which they were put together.
    var ownOrder: SortChoice<SongSortKey> {
        isFavorites ? SortChoice(key: .dateAdded, ascending: false) : SortChoice(key: .playlist, ascending: true)
    }

    var sortKeys: [SongSortKey] { [ownOrder.key, .title, .artist, .album, .year] }
}

extension LibraryStore {
    public var favorites: Playlist {
        Playlist(id: Playlist.favoritesID, name: String(localized: "Favorites"), songCount: starred.songs.count,
                 duration: starred.songs.reduce(0) { $0 + ($1.duration ?? 0) }, coverArt: Playlist.favoritesID)
    }
}

extension AppModel {
    /// The songs in the order chosen for the playlist. On the server nothing moves.
    func sorted(_ songs: [Song], in playlist: Playlist) -> [Song] {
        LibrarySort.songs(songs, by: preferences.order(of: playlist)) { $0 }
    }

    /// Favorites follow the hearts, so for them it is the setting that counts.
    func isDownloaded(_ playlist: Playlist) -> Bool {
        playlist.isFavorites
            ? preferences.downloadFavorites && downloads.isComplete(library.starred.songs) : downloads.isDownloaded(playlist: playlist)
    }
}

enum FavoritesCover {
    static func render(side: Int) -> CGImage? {
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let size = CGFloat(side)
        context.setFillColor(CGColor(srgbRed: 0.063, green: 0.369, blue: 0.333, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        context.translateBy(x: size * 0.29, y: size * 0.29)
        context.scaleBy(x: size * 0.42, y: size * 0.42)
        context.setFillColor(CGColor(srgbRed: 0.968, green: 0.956, blue: 0.933, alpha: 1))
        context.addPath(heart)
        context.fillPath()
        return context.makeImage()
    }

    private static var heart: CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0.5, y: 0.04))
        path.addCurve(to: CGPoint(x: 0, y: 0.66), control1: CGPoint(x: 0.17, y: 0.28), control2: CGPoint(x: 0, y: 0.45))
        path.addCurve(to: CGPoint(x: 0.28, y: 0.96), control1: CGPoint(x: 0, y: 0.84), control2: CGPoint(x: 0.12, y: 0.96))
        path.addCurve(to: CGPoint(x: 0.5, y: 0.83), control1: CGPoint(x: 0.38, y: 0.96), control2: CGPoint(x: 0.46, y: 0.91))
        path.addCurve(to: CGPoint(x: 0.72, y: 0.96), control1: CGPoint(x: 0.54, y: 0.91), control2: CGPoint(x: 0.62, y: 0.96))
        path.addCurve(to: CGPoint(x: 1, y: 0.66), control1: CGPoint(x: 0.88, y: 0.96), control2: CGPoint(x: 1, y: 0.84))
        path.addCurve(to: CGPoint(x: 0.5, y: 0.04), control1: CGPoint(x: 1, y: 0.45), control2: CGPoint(x: 0.83, y: 0.28))
        path.closeSubpath()
        return path
    }
}
