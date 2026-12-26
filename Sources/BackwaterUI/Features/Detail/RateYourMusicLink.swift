import BackwaterKit
import SwiftUI

/// Leads to this artist or album on Rate Your Music. The page opens over the app, so that a look at the rating is short.
struct RateYourMusicLink: View {
    let subject: RateYourMusic.Subject

    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    /// The page is looked for after the tap, which can take a moment the first time.
    @State private var isOpening: Bool

    init(subject: RateYourMusic.Subject) {
        self.subject = subject
        _isOpening = State(initialValue: false)
    }

    var body: some View {
        if model.preferences.rateYourMusic {
            Button { isOpening = true } label: {
                HStack(spacing: Theme.Space.small) {
                    RateYourMusicLogo()
                        .frame(width: 22, height: 22)
                        .opacity(isOpening ? 0 : 1)
                        .overlay { if isOpening { ProgressView().controlSize(.small) } }
                    Text(verbatim: "Rate Your Music")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Theme.accent)
                }
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("Open on Rate Your Music")
            .accessibilityRemoveTraits(.isButton)
            .accessibilityAddTraits(.isLink)
            .task(id: isOpening) {
                guard isOpening else { return }
                let url = await model.library.rateYourMusicPage(of: subject)
                guard !Task.isCancelled else { return }
                if let url { openURL.overApp(url) }
                isOpening = false
            }
            // Nothing opens after someone has moved on.
            .onDisappear { isOpening = false }
        }
    }
}

/// The same link in a menu, for the album and the artist of a song.
struct RateYourMusicMenu: View {
    let song: Song

    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL

    init(song: Song) {
        self.song = song
    }

    var body: some View {
        if model.preferences.rateYourMusic {
            Menu("Rate Your Music", systemImage: "arrow.up.right") {
                if let name = song.album, !name.isEmpty {
                    item(name, "square.stack", .album(name, artist: song.artist)) {
                        guard let id = song.albumId, let album = try? await model.library.albumDetail(id: id).album else { return nil }
                        return .album(album.name, artist: album.artist, id: album.musicBrainzId)
                    }
                }
                if let name = song.artist, !name.isEmpty {
                    item(name, "music.microphone", .artist(name)) {
                        guard let id = song.artistId, let detail = try? await model.library.artistDetail(id: id) else { return nil }
                        return .artist(detail.artist.name, id: detail.artist.musicBrainzId, albums: detail.albums.map(\.name))
                    }
                }
            }
        }
    }

    /// A song says little about its album and artist, so the server is asked for the rest after the tap.
    private func item(_ name: String, _ symbol: String, _ subject: RateYourMusic.Subject,
                      details: @escaping () async -> RateYourMusic.Subject?) -> some View {
        Button {
            Task {
                let subject = await details() ?? subject
                if let url = await model.library.rateYourMusicPage(of: subject) { openURL.overApp(url) }
            }
        } label: {
            Label { Text(verbatim: name) } icon: { Image(systemName: symbol) }
        }
    }
}

/// The logo of Rate Your Music. It belongs to that site and only marks the link to it.
private struct RateYourMusicLogo: View {
    private static let side: CGFloat = 143
    private static let night = [Color(red: 0.118, green: 0.286, blue: 0.600), Color(red: 0.106, green: 0.231, blue: 0.424)]

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / Self.side, y: size.height / Self.side)
            context.fill(Path(ellipseIn: CGRect(x: 0, y: 0, width: Self.side, height: Self.side)), with: .color(Color(red: 0.902, green: 0.894, blue: 0.898)))
            func fill(_ outline: Path, _ colors: [Color], from start: CGPoint, to end: CGPoint) {
                context.fill(outline, with: .linearGradient(Gradient(colors: colors), startPoint: start, endPoint: end))
            }
            fill(Self.sky, [Color(red: 0.533, green: 0.776, blue: 0.922), Color(red: 0.137, green: 0.573, blue: 0.800)],
                 from: CGPoint(x: 70.8, y: 57.9), to: CGPoint(x: 70.8, y: 17.9))
            fill(Self.wave, [Color(red: 0.137, green: 0.514, blue: 0.776), Color(red: 0.200, green: 0.318, blue: 0.624)],
                 from: CGPoint(x: 76.8, y: 109.1), to: CGPoint(x: 70.6, y: 66.2))
            fill(Self.depth, Self.night, from: CGPoint(x: 76.5, y: 128), to: CGPoint(x: 76.5, y: 94.9))
            fill(Self.moon, Self.night, from: CGPoint(x: 88.8, y: 102.6), to: CGPoint(x: 85.7, y: 75.5))
        }
        .accessibilityHidden(true)
    }

    /// The start, and then three points for each curve.
    private static func outline(_ numbers: [CGFloat]) -> Path {
        let points = stride(from: 0, to: numbers.count, by: 2).map { CGPoint(x: numbers[$0], y: numbers[$0 + 1]) }
        return Path { path in
            path.move(to: points[0])
            for index in stride(from: 1, to: points.count, by: 3) {
                path.addCurve(to: points[index + 2], control1: points[index], control2: points[index + 1])
            }
            path.closeSubpath()
        }
    }

    private static let sky = outline([
        107.7, 67.9, 117.3, 68.5, 126.1, 66, 132.8, 63.1, 131.9, 56.8, 130.3, 50.9, 127.8, 45.5, 115.9, 46.6, 96.6, 47.2, 85.8, 42.8,
        69.3, 35.9, 58.4, 8.1, 38.4, 18.4, 20.6, 29.4, 8.9, 48.9, 8.9, 71.4, 8.9, 77.3, 9.8, 82.9, 11.2, 88.1, 21.1, 79.3, 41.7, 62.8,
        60.3, 57.8, 85.4, 51.2, 87, 66.6, 107.7, 67.9,
    ])
    private static let wave = outline([
        132.8, 63.3, 126.1, 66.2, 117.3, 68.5, 107.7, 68.1, 87, 66.8, 85.4, 51.2, 60.1, 58, 41.7, 63.1, 21.1, 79.8, 11, 88.3,
        13.1, 95.4, 16.3, 102.1, 20.6, 108.2, 27.3, 102.5, 35.5, 97.3, 44.4, 95.4, 70.1, 90, 70.1, 108.4, 91.8, 105.9,
        103.8, 104.4, 120, 92.9, 132.4, 82.9, 133, 79.3, 133.4, 75.6, 133.4, 71.8, 133.4, 68.7, 133.2, 66, 132.8, 63.3,
    ])
    private static let depth = outline([
        44.4, 95.2, 35.5, 97.1, 27.3, 102.3, 20.6, 108, 31.9, 123.6, 50.3, 133.8, 71.2, 133.8, 101.9, 133.8, 127.1, 111.7, 132.4, 82.7,
        120, 92.7, 103.8, 104.2, 91.8, 105.7, 70.1, 108.2, 70.1, 89.6, 44.4, 95.2,
    ])
    private static let moon = outline([
        97.3, 83.1, 99.8, 89.4, 97.5, 96.3, 91.6, 98.8, 86, 101.1, 79.3, 97.9, 76.6, 91.9, 74.1, 85.6, 76.4, 78.7, 82.2, 76.2,
        88.1, 73.7, 94.8, 76.8, 97.3, 83.1,
    ])
}
