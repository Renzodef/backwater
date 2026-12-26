import BackwaterKit
import SwiftUI

private struct Destination: Identifiable {
    let id: MusicSite
    let url: URL
}

private extension Preferences {
    /// The chosen sites that have a page for it, in the order of the settings.
    func destinations(for subject: MusicSite.Subject) -> [Destination] {
        MusicSite.allCases.compactMap { site in
            sites.contains(site) ? site.address(of: subject).map { Destination(id: site, url: $0) } : nil
        }
    }
}

/// The sites chosen in the settings, by name. Each leads to this artist or album there.
struct SiteLinks: View {
    let subject: MusicSite.Subject
    /// Between other controls the names stay in the middle, and many of them scroll without leaving their place.
    let fillsWidth: Bool

    private static let fade: CGFloat = 28

    @Environment(AppModel.self) private var model

    init(subject: MusicSite.Subject, fillsWidth: Bool = false) {
        self.subject = subject
        self.fillsWidth = fillsWidth
    }

    var body: some View {
        let destinations = model.preferences.destinations(for: subject)
        if !destinations.isEmpty {
            ViewThatFits(in: .horizontal) {
                names(destinations)
                ScrollView(.horizontal) { names(destinations).padding(.trailing, fillsWidth ? Self.fade : 0) }
                    .scrollIndicators(.hidden)
                    .scrollClipDisabled(!fillsWidth)
                    .mask {
                        // Says that there are more. On a page of its own the edge of the screen does.
                        if fillsWidth {
                            HStack(spacing: 0) {
                                Color.black
                                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: Self.fade)
                            }
                        } else {
                            Color.black.padding(.horizontal, -Theme.Space.screen)
                        }
                    }
            }
            .frame(maxWidth: fillsWidth ? .infinity : nil)
            // The names are small and the room for a finger is not, so part of the gap around them is that room.
            .padding(.vertical, fillsWidth ? 0 : -Theme.Space.small)
        }
    }

    private func names(_ destinations: [Destination]) -> some View {
        HStack(spacing: Theme.Space.standard) {
            ForEach(destinations) { destination in
                Link(destination: destination.url) {
                    Text(verbatim: destination.id.name)
                        .fixedSize()
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                }
                .accessibilityLabel(Text("Open on \(destination.id.name)"))
            }
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(Theme.accent)
        .buttonStyle(PressableStyle())
    }
}

/// The same sites in a menu, for the album and the artist of a song.
struct SiteMenu: View {
    let song: Song

    @Environment(AppModel.self) private var model

    init(song: Song) {
        self.song = song
    }

    var body: some View {
        if !model.preferences.sites.isEmpty {
            Menu("Open on other sites", systemImage: "arrow.up.right") {
                if let album = song.album, !album.isEmpty { section(album, .album(album, artist: song.artist)) }
                if let artist = song.artist, !artist.isEmpty { section(artist, .artist(artist)) }
            }
        }
    }

    @ViewBuilder private func section(_ title: String, _ subject: MusicSite.Subject) -> some View {
        let destinations = model.preferences.destinations(for: subject)
        if !destinations.isEmpty {
            Section {
                ForEach(destinations) { destination in
                    Link(destination: destination.url) { Text(verbatim: destination.id.name) }
                }
            } header: {
                Text(verbatim: title)
            }
        }
    }
}
