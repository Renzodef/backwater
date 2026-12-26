import BackwaterKit
import SwiftUI

private extension Preferences {
    /// The chosen sites that have a page for it, in the order of the settings.
    func sites(for subject: MusicSite.Subject) -> [MusicSite] {
        MusicSite.allCases.filter { sites.contains($0) && $0.address(of: subject) != nil }
    }
}

/// The sites chosen in the settings, by name. Each leads to this artist or album there.
struct SiteLinks: View {
    let subject: MusicSite.Subject
    /// Between other controls the names stay in the middle, and many of them scroll without leaving their place.
    let fillsWidth: Bool

    private static let fade: CGFloat = 28

    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    /// The page is looked for when its name is tapped, which can take a moment the first time.
    @State private var opening: MusicSite?

    init(subject: MusicSite.Subject, fillsWidth: Bool = false) {
        self.subject = subject
        self.fillsWidth = fillsWidth
    }

    var body: some View {
        let sites = model.preferences.sites(for: subject)
        if !sites.isEmpty {
            ViewThatFits(in: .horizontal) {
                names(sites)
                ScrollView(.horizontal) { names(sites).padding(.trailing, fillsWidth ? Self.fade : 0) }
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
            .task(id: opening) {
                guard let site = opening else { return }
                let url = await model.library.address(of: subject, on: site)
                guard !Task.isCancelled else { return }
                if let url { openURL(url) }
                opening = nil
            }
            // Nothing opens after someone has moved on.
            .onDisappear { opening = nil }
        }
    }

    private func names(_ sites: [MusicSite]) -> some View {
        HStack(spacing: Theme.Space.standard) {
            ForEach(sites, id: \.self) { site in
                Button { opening = site } label: {
                    Text(verbatim: site.name)
                        .fixedSize()
                        .opacity(opening == site ? 0 : 1)
                        .overlay { if opening == site { ProgressView().controlSize(.small) } }
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                }
                .accessibilityLabel(Text("Open on \(site.name)"))
                .accessibilityRemoveTraits(.isButton)
                .accessibilityAddTraits(.isLink)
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
    @Environment(\.openURL) private var openURL

    init(song: Song) {
        self.song = song
    }

    var body: some View {
        if !model.preferences.sites.isEmpty {
            Menu("Open on other sites", systemImage: "arrow.up.right") {
                if let album = song.album, !album.isEmpty {
                    section(album, .album(album, artist: song.artist)) {
                        guard let id = song.albumId, let album = try? await model.library.albumDetail(id: id).album else { return nil }
                        return .album(album.name, artist: album.artist, id: album.musicBrainzId)
                    }
                }
                if let artist = song.artist, !artist.isEmpty {
                    section(artist, .artist(artist)) {
                        guard let id = song.artistId, let detail = try? await model.library.artistDetail(id: id) else { return nil }
                        return .artist(detail.artist.name, id: detail.artist.musicBrainzId, albums: detail.albums.map(\.name))
                    }
                }
            }
        }
    }

    /// A song says little about its album and artist, so the server is asked for the rest when a site is chosen.
    @ViewBuilder private func section(_ title: String, _ subject: MusicSite.Subject,
                                      details: @escaping () async -> MusicSite.Subject?) -> some View {
        let sites = model.preferences.sites(for: subject)
        if !sites.isEmpty {
            Section {
                ForEach(sites, id: \.self) { site in
                    Button {
                        Task {
                            let subject = await details() ?? subject
                            if let url = await model.library.address(of: subject, on: site) { openURL(url) }
                        }
                    } label: {
                        Text(verbatim: site.name)
                    }
                }
            } header: {
                Text(verbatim: title)
            }
        }
    }
}
