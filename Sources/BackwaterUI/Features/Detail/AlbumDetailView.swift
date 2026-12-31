import BackwaterKit
import SwiftUI

struct TintedBackdrop: View {
    let artworkID: String?

    @Environment(AppModel.self) private var model
    @State private var palette: ArtworkPalette?

    init(artworkID: String?) {
        self.artworkID = artworkID
    }

    var body: some View {
        LinearGradient(stops: [
            .init(color: (palette?.color(0) ?? .clear).opacity(palette == nil ? 0 : 0.42), location: 0),
            .init(color: (palette?.color(1) ?? .clear).opacity(palette == nil ? 0 : 0.2), location: 0.55),
            .init(color: .clear, location: 1),
        ], startPoint: .top, endPoint: .bottom)
            .frame(height: 620)
            .offset(y: -220)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: artworkID) {
                guard let artworkID else { return }
                let loaded = await model.artwork.artwork(id: artworkID, size: .thumbnail)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.5)) { palette = loaded?.palette }
            }
    }
}

enum Meta {
    static func line(year: Int? = nil, songs: Int?, seconds: Int?) -> String {
        var parts: [String] = []
        if let year, year > 0 { parts.append(String(year)) }
        if let songs, songs > 0 { parts.append(String(localized: "\(songs) songs")) }
        if let seconds, seconds > 0 {
            parts.append(Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)))
        }
        return parts.joined(separator: " · ")
    }
}

struct AlbumDetailView: View {
    let album: Album

    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.layoutMode) private var layoutMode
    @State private var detail: AlbumDetail?
    @State private var didFail = false
    @State private var related: [Album] = []
    @State private var popular: Set<String> = []
    @State private var starSearch = StarSearch.finished
    /// Goes up when the stars are asked for from the menu.
    @State private var recalculations = 0
    @State private var isRecalculating = false
    @State private var selection = Selection(.songs([]))

    private enum StarSearch: Equatable {
        case finished
        case running
        case stopped(AlbumStars.Obstacle)
    }

    private struct StarRequest: Equatable {
        var songs: [String]?
        var comparison: PopularSongs.Comparison?
        var isOffline: Bool
        var recalculations: Int
    }

    init(album: Album) {
        self.album = album
    }

    private var current: Album { detail?.album ?? album }
    private var songs: [Song] { detail?.songs ?? [] }

    var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: Theme.Space.large) {
                header
                tracks
                footer
            }
            .padding(.top, Theme.Space.standard)
            .background(alignment: .top) { TintedBackdrop(artworkID: current.coverArt) }
        }
        .environment(selection)
        .onChange(of: songs, initial: true) { selection.offer(.songs($1)) }
        .screenTitle(verbatim: current.name)
        .task(id: album.id) { await load() }
        .task(id: StarRequest(songs: detail?.songs.map(\.id), comparison: comparable, isOffline: model.isOffline,
                              recalculations: recalculations)) { await findStars() }
    }

    private func findStars() async {
        let recalculating = isRecalculating
        isRecalculating = false
        guard !songs.isEmpty else { return }
        withAnimation(Theme.Motion.settle) { starSearch = recalculating ? .running : .finished }
        // Answers that are kept here come at once, and need no announcement.
        let announcement = Task {
            try await Task.sleep(for: .milliseconds(400))
            withAnimation(Theme.Motion.settle) { starSearch = .running }
        }
        let found = await model.popularSongs(of: songs, on: current, recalculating: recalculating)
        announcement.cancel()
        guard !Task.isCancelled else { return }
        withAnimation(Theme.Motion.settle) {
            switch found {
            case .songs(let songs):
                popular = songs
                starSearch = .finished
            case .missing(let obstacle):
                // The stars from before stay when there is no answer to compare them with.
                if obstacle != .unanswered { popular = [] }
                starSearch = .stopped(obstacle)
            case nil:
                popular = []
                starSearch = .finished
            }
        }
    }

    /// Nil while nobody knows yet.
    private var knownStars: Set<String>? {
        if case .stopped = starSearch { return popular }
        return popular.isEmpty ? nil : popular
    }

    /// What to compare the songs by. Nil while the stars are turned off.
    private var comparable: PopularSongs.Comparison? {
        model.preferences.popularSongs ? PopularSongs.comparison(of: songs, on: current) : nil
    }

    private func load() async {
        do {
            detail = try await model.library.albumDetail(id: album.id)
        } catch {
            let local = model.downloads.index.songs(inAlbum: album.id)
            if local.isEmpty {
                didFail = true
            } else {
                detail = AlbumDetail(album: album, songs: local)
            }
        }
        guard !model.isOffline, let artistID = current.artistId,
              let artist = try? await model.library.artistDetail(id: artistID) else { return }
        related = artist.albums.filter { $0.id != album.id }.sorted(by: SortChoice(key: .year, ascending: false))
    }

    @ViewBuilder private var header: some View {
        if layoutMode == .compact {
            VStack(spacing: Theme.Space.large) {
                cover
                    .frame(maxWidth: 280)
                    .shadow(color: .black.opacity(0.22), radius: 28, y: 16)
                titles(alignment: .center)
                actions
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Theme.Space.screen)
        } else {
            HStack(alignment: .bottom, spacing: Theme.Space.section) {
                cover
                    .frame(width: 260)
                    .shadow(color: .black.opacity(0.22), radius: 28, y: 16)
                VStack(alignment: .leading, spacing: Theme.Space.large) {
                    titles(alignment: .leading)
                    actions.frame(maxWidth: 420)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.Space.screen)
        }
    }

    private var cover: some View {
        PictureButton(id: current.coverArt, name: current.name, cornerRadius: Theme.Radius.hero) {
            ArtworkView(id: current.coverArt, size: .large, cornerRadius: Theme.Radius.hero)
        }
    }

    private func titles(alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: Theme.Space.small) {
            Eyebrow("Album")
            Text(current.name)
                .font(layoutMode == .compact ? Theme.Typeface.title : Theme.Typeface.display)
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(alignment == .center ? .center : .leading)
                .accessibilityAddTraits(.isHeader)
            Button {
                guard let artistID = current.artistId else { return }
                router.open(.artist(Artist(id: artistID, name: current.artist ?? "")))
            } label: {
                Text(current.artist ?? "")
                    .font(.title3)
                    .foregroundStyle(Theme.accent)
            }
            .buttonStyle(.plain)
            .disabled(current.artistId == nil)
            Text(verbatim: Meta.line(year: current.year, songs: songs.isEmpty ? current.songCount : songs.count,
                                     seconds: songs.isEmpty ? current.duration : songs.reduce(0) { $0 + ($1.duration ?? 0) }))
                .font(.footnote.monospacedDigit())
                .foregroundStyle(Theme.inkSoft)
            DownloadSummary(count: model.downloadCount(of: current), alignment: alignment)
            Group {
                switch starSearch {
                case .finished:
                    EmptyView()
                case .running:
                    HStack(spacing: Theme.Space.small) {
                        ProgressView().controlSize(.small)
                        Text("Finding the stars…")
                    }
                    .accessibilityElement(children: .combine)
                case .stopped(let obstacle):
                    Label {
                        Text(popular.isEmpty ? obstacle.message : "Stars not updated: the service does not answer")
                    } icon: {
                        Image(systemName: "star.slash")
                    }
                    .multilineTextAlignment(alignment == .center ? .center : .leading)
                }
            }
            .font(.footnote)
            .foregroundStyle(Theme.inkSoft)
            .transition(.opacity)
        }
    }

    private var actions: some View {
        VStack(spacing: Theme.Space.medium) {
            HStack(spacing: Theme.Space.medium) {
                Button("Play", systemImage: "play.fill") { model.play(songs: songs) }
                    .buttonStyle(CapsuleActionStyle(.filled))
                Button("Shuffle", systemImage: "shuffle") { model.play(songs: songs, shuffled: true) }
                    .buttonStyle(CapsuleActionStyle(.outlined))
            }
            .disabled(model.playable(songs).isEmpty)
            // The link shares this line, because the dock would cover one of its own.
            HStack(spacing: Theme.Space.small) {
                downloadControl
                    .font(.title3)
                RateYourMusicLink(subject: .album(current.name, artist: current.artist, id: current.musicBrainzId))
                    .frame(maxWidth: .infinity)
                Menu {
                    Button("Select songs", systemImage: "checkmark.circle") {
                        withAnimation(Theme.Motion.settle) { router.select(in: selection) }
                    }
                    .disabled(songs.isEmpty)
                    Divider()
                    AlbumMenuItems(album: current)
                    if model.preferences.popularSongs {
                        Divider()
                        Button("Recalculate stars", systemImage: "star") {
                            isRecalculating = true
                            recalculations += 1
                        }
                        .disabled(model.isOffline || comparable == nil || starSearch == .running)
                    }
                } label: {
                    Label("More", systemImage: "ellipsis")
                }
                .buttonStyle(IconButtonStyle())
                .menuIndicator(.hidden)
                .foregroundStyle(Theme.inkSoft)
                .font(.title3)
            }
        }
    }

    /// Whatever is on the device can be removed, however little it is. The rest can be downloaded beside it.
    @ViewBuilder private var downloadControl: some View {
        let isOnDevice = model.downloadCount(of: current).songs > 0
        if let progress = model.downloads.albumProgress(songs) {
            Button {
                model.cancelDownloads(of: current)
            } label: {
                ProgressRing(value: progress).frame(width: 22, height: 22)
            }
            .buttonStyle(IconButtonStyle())
            .accessibilityLabel("Cancel download")
        } else if !isOnDevice || !(songs.isEmpty || model.isOffline || model.downloads.isComplete(songs)) {
            AlbumDownloadButton(album: current, songs: songs, stars: knownStars)
                .buttonStyle(IconButtonStyle())
                .menuIndicator(.hidden)
                .foregroundStyle(Theme.inkSoft)
                .disabled(model.isOffline || songs.isEmpty)
        }
        if isOnDevice {
            Button("Remove downloads", systemImage: "trash") { model.askToRemoveDownloads(of: current) }
                .buttonStyle(IconButtonStyle())
                .foregroundStyle(Theme.accent)
        }
    }

    @ViewBuilder private var tracks: some View {
        if let detail {
            let discs = detail.discs
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(discs.enumerated()), id: \.offset) { index, disc in
                    if discs.count > 1 {
                        Eyebrow("Disc \(index + 1)")
                            .padding(.top, Theme.Space.large)
                            .padding(.bottom, Theme.Space.small)
                    }
                    ForEach(disc) { song in
                        SongRow(song: song, leading: .number(song.track), showsArtist: song.artist != current.artist,
                                showsAlbumLink: false, isPopular: popular.contains(song.id)) {
                            model.play(songs: songs, startAt: song)
                        }
                        Hairline().padding(.leading, 38)
                    }
                }
            }
            .padding(.horizontal, Theme.Space.screen)
        } else if didFail {
            ContentUnavailableView("Album unavailable", systemImage: "wifi.slash",
                                   description: Text("Connect to your server to load this album."))
        } else {
            LoadingRow()
        }
    }

    @ViewBuilder private var footer: some View {
        if !related.isEmpty {
            AlbumShelf(title: "More by \(current.artist ?? "")", albums: related)
                .padding(.top, Theme.Space.large)
        }
    }
}
