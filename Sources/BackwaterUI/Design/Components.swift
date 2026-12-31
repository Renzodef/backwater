import BackwaterKit
import SwiftUI

struct AlbumCard: View {
    let album: Album
    var showsArtist = true

    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        let count = model.downloadCount(of: album)
        ChoiceButton(id: album.id) { router.open(.album(album)) } label: {
            VStack(alignment: .leading, spacing: Theme.Space.small) {
                ArtworkView(id: album.coverArt, size: .medium)
                    .tick(album.id, in: .rect(cornerRadius: Theme.Radius.artwork), alignment: .topTrailing)
                    .shadow(color: .black.opacity(0.12), radius: 10, y: 6)
                VStack(alignment: .leading, spacing: Theme.Space.hair) {
                    Text(album.name)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.ink)
                    CountedLine(count: count) {
                        Text(verbatim: showsArtist ? album.artist ?? "" : album.year.flatMap { $0 > 0 ? String($0) : nil } ?? "")
                            .font(.footnote)
                            .foregroundStyle(Theme.inkSoft)
                    }
                }
                .wraps()
            }
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle())
        .contextMenu { AlbumMenuItems(album: album) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: "\(album.name), \(album.artist ?? "")"))
        .accessibilityValue(Text(verbatim: count.spoken))
    }
}

/// Music like a song, an album or an artist, without an end.
struct RadioButton: View {
    let start: () async -> Void

    var body: some View {
        Button("Start radio", systemImage: "dot.radiowaves.left.and.right") { Task { await start() } }
    }
}

/// "Play next" and "Play last", for anything with songs.
struct QueueButtons: View {
    var playlist: Playlist?
    let songs: () async -> [Song]

    @Environment(AppModel.self) private var model

    var body: some View {
        ForEach(QueuePlace.allCases, id: \.self) { place in
            Button(place.title, systemImage: place.symbol) { Task { model.enqueue(await songs(), place, from: playlist) } }
        }
    }
}

extension View {
    /// The same two commands when a song is swiped to the right. Outside of lists this needs `swipeToQueueContainer`.
    func swipeToQueue(_ song: Song?) -> some View {
        modifier(SwipeToQueue(song: song))
    }

    @ViewBuilder func swipeToQueueContainer() -> some View {
        if #available(iOS 27.0, macOS 27.0, *) { swipeActionsContainer() } else { self }
    }
}

private struct SwipeToQueue: ViewModifier {
    let song: Song?

    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content.swipeActions(edge: .leading) {
            if let song, model.isPlayable(song) {
                ForEach(QueuePlace.allCases, id: \.self) { place in
                    Button(place.title, systemImage: place.symbol) { model.enqueue([song], place) }
                        .tint(place == .next ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.gray))
                }
            }
        }
    }
}

struct AlbumMenuItems: View {
    let album: Album

    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        SelectMenuItem(item: .albums([album]))
        Button("Play", systemImage: "play") { Task { await model.play(album: album) } }
        Button("Shuffle", systemImage: "shuffle") { Task { await model.play(album: album, shuffled: true) } }
        QueueButtons { await model.songs(of: album) }
        RadioButton { await model.startRadio(from: album) }
        Divider()
        Button("Add to playlist…", systemImage: "text.badge.plus") {
            Task { router.playlistPickerSongs = await model.library.songs(forAlbum: album) }
        }
        if !model.isOffline, !model.downloadCount(of: album).isComplete { AlbumDownloadButton(album: album) }
        if model.downloadCount(of: album).songs > 0 {
            Button("Remove downloads", systemImage: "trash", role: .destructive) { model.askToRemoveDownloads(of: album) }
        }
        if let artistID = album.artistId {
            Divider()
            Button("Go to artist", systemImage: "music.microphone") {
                router.open(.artist(Artist(id: artistID, name: album.artist ?? "")))
            }
        }
    }
}

/// Downloads the album at once, or asks which part of it where there is a choice.
struct AlbumDownloadButton: View {
    let album: Album
    /// All songs of the album, where they are known. Then every choice says what it brings.
    var songs: [Song] = []
    /// Nil while nobody knows which songs have one.
    var stars: Set<String>?

    @Environment(AppModel.self) private var model

    var body: some View {
        let choices = model.downloadChoices(of: album, stars: stars)
        if choices.count > 1 {
            Menu("Download", systemImage: "arrow.down.circle") {
                ForEach(choices, id: \.self) { part in
                    Button { download(part) } label: {
                        Text(part.title)
                        if let missing = missing(part) { Text("\(missing.count) songs, \(model.downloads.size(of: missing).inBytes)") }
                        Image(systemName: part.menuSymbol)
                    }
                }
            }
        } else {
            Button("Download", systemImage: "arrow.down.circle") { download(.everything) }
        }
    }

    private func download(_ part: DownloadCount.Part) {
        Task { await model.download(part, of: album) }
    }

    /// What would arrive. Nil when that is not known.
    private func missing(_ part: DownloadCount.Part) -> [Song]? {
        let wanted: [Song] = switch part {
        case .everything, .starsAndFavorites, .some: songs
        case .stars: songs.filter { stars?.contains($0.id) == true }
        case .favorites: songs.filter { model.library.starredSongs.contains($0.id) }
        }
        let missing = wanted.filter { !model.downloads.lists.songIDs.contains($0.id) }
        return missing.isEmpty ? nil : missing
    }
}

struct SongMenuItems: View {
    let song: Song
    var showsAlbumLink = true
    var extra: (() -> AnyView)?

    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        SelectMenuItem(item: .songs([song]))
        Group {
            QueueButtons { [song] }
            RadioButton { model.startRadio(from: song) }
        }
        .disabled(!model.isPlayable(song))
        Divider()
        Button(model.library.starredSongs.contains(song.id) ? "Remove from favorites" : "Add to favorites",
               systemImage: model.library.starredSongs.contains(song.id) ? "heart.slash" : "heart") {
            model.library.toggleStar(song: song)
        }
        Button("Add to playlist…", systemImage: "text.badge.plus") { router.playlistPickerSongs = [song] }
        switch model.downloads.state(for: song.id) {
        case .downloaded where model.stays(song):
            Button("Favorite, stays on the device", systemImage: "lock") {}
                .disabled(true)
        case .downloaded:
            Button("Remove download", systemImage: "trash", role: .destructive) { model.downloads.remove(songIDs: [song.id]) }
        case .queued, .downloading:
            Button("Cancel download", systemImage: "xmark.circle") { model.downloads.cancel(songID: song.id) }
        case .none, .failed:
            if !model.isOffline {
                Button("Download", systemImage: "arrow.down.circle") { Task { await model.download(songs: [song]) } }
            }
        }
        if showsAlbumLink {
            Divider()
            if let route = song.albumRoute {
                Button("Go to album", systemImage: "square.stack") { router.open(route) }
            }
            if let route = song.artistRoute {
                Button("Go to artist", systemImage: "music.microphone") { router.open(route) }
            }
        }
        if let extra {
            Divider()
            extra()
        }
    }
}

struct DownloadBadge: View {
    let state: DownloadState
    var stays = false
    var side: CGFloat = 15

    var body: some View {
        switch state {
        case .none:
            EmptyView()
        case .queued:
            Image(systemName: "arrow.down.circle.dotted")
                .foregroundStyle(Theme.inkFaint)
                .accessibilityLabel("Waiting to download")
        case .downloading(let value):
            ProgressRing(value: value)
                .frame(width: side, height: side)
                .accessibilityLabel("Downloading")
                .accessibilityValue(Text(value, format: .percent.precision(.fractionLength(0))))
        case .downloaded:
            Image(systemName: stays ? DownloadSymbol.staying : DownloadSymbol.downloaded)
                .foregroundStyle(Theme.inkFaint)
                .accessibilityLabel(stays ? "Favorite, stays on the device" : "Downloaded")
        case .failed:
            Image(systemName: "exclamationmark.circle")
                .foregroundStyle(.red)
                .accessibilityLabel("Download failed")
        }
    }
}

struct ProgressRing: View {
    let value: Double

    var body: some View {
        ZStack {
            Circle().stroke(Theme.hairline, lineWidth: 2)
            Circle()
                .trim(from: 0, to: max(0.03, min(value, 1)))
                .stroke(Theme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(Theme.Motion.quick, value: value)
        }
    }
}

enum SongRowLeading {
    case number(Int?)
    case artwork
    case none
}

struct SongRow: View {
    let song: Song
    var leading: SongRowLeading = .artwork
    var showsArtist = true
    var showsAlbumLink = true
    var isPopular = false
    var extraMenu: (() -> AnyView)?
    let action: () -> Void

    @Environment(AppModel.self) private var model
    @Environment(Selection.self) private var selection: Selection?

    private var isChoosing: Bool { selection?.isChoosing(song.id) == true }
    private var isCurrent: Bool { model.player.currentSong?.id == song.id }
    private var isPlayable: Bool { model.isPlayable(song) }

    var body: some View {
        HStack(spacing: Theme.Space.small) {
            ChoiceButton(id: song.id, action: action) {
                HStack(spacing: Theme.Space.medium) {
                    leadingView
                    VStack(alignment: .leading, spacing: Theme.Space.hair) {
                        Text(song.title)
                            .font(Theme.Typeface.rowTitle)
                            .foregroundStyle(isCurrent ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.ink))
                        if showsArtist, let artist = song.artist, !artist.isEmpty {
                            Text(artist)
                                .font(Theme.Typeface.rowDetail)
                                .foregroundStyle(Theme.inkSoft)
                        }
                    }
                    .wraps()
                    // Names of several lines would touch the line below them.
                    .padding(.vertical, 2)
                    Spacer(minLength: Theme.Space.small)
                    DownloadBadge(state: model.downloads.state(for: song.id), stays: model.stays(song))
                        .font(.footnote)
                    if let duration = song.duration {
                        Text(verbatim: Formatting.duration(duration))
                            .font(Theme.Typeface.numeric)
                            .foregroundStyle(Theme.inkSoft)
                    }
                }
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(PressableStyle(scale: 0.99))
            .disabled(!isPlayable && !isChoosing)
            .opacity(isPlayable ? 1 : 0.38)
            Menu {
                SongMenuItems(song: song, showsAlbumLink: showsAlbumLink, extra: extraMenu)
            } label: {
                Label("More", systemImage: "ellipsis")
                    .foregroundStyle(Theme.inkSoft)
            }
            .buttonStyle(IconButtonStyle(size: 36))
            .menuIndicator(.hidden)
            .disabled(isChoosing)
            .opacity(isChoosing ? 0 : 1)
        }
        .contextMenu { SongMenuItems(song: song, showsAlbumLink: showsAlbumLink, extra: extraMenu) }
        .swipeToQueue(song)
    }

    @ViewBuilder private var leadingView: some View {
        switch leading {
        case .number(let number):
            ZStack {
                if isChoosing {
                    Tick(isOn: selection?.contains(song.id) == true)
                } else if isCurrent {
                    PlayingBars(isAnimating: model.player.isPlaying)
                } else {
                    Text(verbatim: number.map(String.init) ?? "–")
                        .font(Theme.Typeface.numeric)
                        .foregroundStyle(Theme.inkFaint)
                }
            }
            .frame(width: 26)
            .overlay(alignment: .leading) {
                // In the margin, so the numbers stay in line.
                if isPopular {
                    Image(systemName: "star.fill")
                        .font(.system(size: 8))
                        .foregroundStyle(Theme.accent)
                        .offset(x: -9)
                        .accessibilityLabel("Popular")
                        .transition(.opacity)
                }
            }
        case .artwork:
            ArtworkView(id: song.coverArt, size: .thumbnail, cornerRadius: 4)
                .frame(width: 44, height: 44)
                .tick(song.id, in: .rect(cornerRadius: 4))
                .overlay {
                    if isCurrent, !isChoosing {
                        ZStack {
                            RoundedRectangle(cornerRadius: 4).fill(.black.opacity(0.55))
                            PlayingBars(isAnimating: model.player.isPlaying)
                        }
                    }
                }
        case .none:
            EmptyView()
        }
    }
}

struct AlbumShelf: View {
    let title: LocalizedStringKey
    let albums: [Album]
    var cardWidth: CGFloat = 148

    var body: some View {
        if !albums.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Space.standard) {
                SectionHeader(title)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: Theme.Space.standard) {
                        ForEach(albums) { album in
                            AlbumCard(album: album)
                                .frame(width: cardWidth)
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.horizontal, Theme.Space.screen)
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
                .scrollTargetBehavior(.viewAligned)
            }
        }
    }
}

struct AlbumGrid: View {
    let albums: [Album]
    var showsArtist = true

    @Environment(\.layoutMode) private var layoutMode

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: layoutMode == .compact ? 150 : 170, maximum: 240), spacing: Theme.Space.standard, alignment: .top)]
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: Theme.Space.large) {
            ForEach(albums) { album in
                AlbumCard(album: album, showsArtist: showsArtist)
            }
        }
        .padding(.horizontal, Theme.Space.screen)
    }
}

struct ScreenScroll<Content: View>: View {
    private let content: Content
    @State private var scroll: ScrollPosition
    @State private var brake: ScrollBrake

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
        _scroll = State(initialValue: ScrollPosition())
        _brake = State(initialValue: ScrollBrake())
    }

    var body: some View {
        ScrollView {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, Theme.Space.section)
                .scrollBrake(brake)
        }
        .scrollPosition($scroll)
        .endButton($scroll, brake: brake)
        .swipeToQueueContainer()
        .background(Theme.background)
        .scrollContentBackground(.hidden)
    }
}

struct LoadingRow: View {
    var body: some View {
        ProgressView()
            .controlSize(.regular)
            .frame(maxWidth: .infinity)
            .padding(.vertical, Theme.Space.section)
    }
}

extension View {
    func screenTitle(_ title: LocalizedStringKey) -> some View {
        navigationTitle(title).hidingBarTitle()
    }

    func screenTitle(verbatim title: String) -> some View {
        navigationTitle(Text(verbatim: title)).hidingBarTitle()
    }

    /// The page has its own heading. The title is still what the back button and VoiceOver say.
    @ViewBuilder private func hidingBarTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
            .toolbar(removing: .title)
            .toolbar {
                // Removing the title is not enough when the bar comes in with the page. Then it now and then stays.
                ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) }
            }
        #else
        self
        #endif
    }
}

struct LargeHeading<Trailing: View>: View {
    private let title: Text
    private let eyebrow: LocalizedStringKey?
    private let trailing: Trailing

    init(_ title: LocalizedStringKey, eyebrow: LocalizedStringKey? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = Text(title)
        self.eyebrow = eyebrow
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: Theme.Space.small) {
            VStack(alignment: .leading, spacing: Theme.Space.tight) {
                if let eyebrow { Eyebrow(eyebrow) }
                title
                    .font(Theme.Typeface.display)
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
            HStack(spacing: 0) { trailing }
                .font(.title3)
                .foregroundStyle(Theme.inkSoft)
        }
        .padding(.leading, Theme.Space.screen)
        .padding(.trailing, Theme.Space.medium)
        .padding(.top, Theme.Space.small)
    }
}

extension LargeHeading where Trailing == EmptyView {
    init(_ title: LocalizedStringKey, eyebrow: LocalizedStringKey? = nil) {
        self.init(title, eyebrow: eyebrow) { EmptyView() }
    }
}
