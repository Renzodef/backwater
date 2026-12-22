import BackwaterKit
import SwiftUI

struct AlbumCard: View {
    let album: Album
    var showsArtist = true

    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationLink(value: Route.album(album)) {
            VStack(alignment: .leading, spacing: Theme.Space.small) {
                ArtworkView(id: album.coverArt, size: .medium)
                    .shadow(color: .black.opacity(0.12), radius: 10, y: 6)
                VStack(alignment: .leading, spacing: Theme.Space.hair) {
                    Text(album.name)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                    if showsArtist {
                        Text(album.artist ?? "")
                            .font(.footnote)
                            .foregroundStyle(Theme.inkSoft)
                            .lineLimit(1)
                    } else if let year = album.year, year > 0 {
                        Text(verbatim: String(year))
                            .font(.footnote)
                            .foregroundStyle(Theme.inkSoft)
                    }
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle())
        .contextMenu { AlbumMenuItems(album: album) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: "\(album.name), \(album.artist ?? "")"))
    }
}

struct AlbumMenuItems: View {
    let album: Album

    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        Button("Play", systemImage: "play") { Task { await model.play(album: album) } }
        Button("Shuffle", systemImage: "shuffle") { Task { await model.play(album: album, shuffled: true) } }
        Button("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") {
            Task { model.player.playNext(model.playable(await model.library.songs(forAlbum: album))) }
        }
        Button("Add to queue", systemImage: "text.line.last.and.arrowtriangle.forward") {
            Task { model.player.addToQueue(model.playable(await model.library.songs(forAlbum: album))) }
        }
        Divider()
        Button(model.library.starredAlbums.contains(album.id) ? "Remove from favorites" : "Add to favorites",
               systemImage: model.library.starredAlbums.contains(album.id) ? "heart.slash" : "heart") {
            model.library.toggleStar(album: album)
        }
        Button("Add to playlist…", systemImage: "text.badge.plus") {
            Task { router.playlistPickerSongs = await model.library.songs(forAlbum: album) }
        }
        if model.downloads.isDownloaded(album: album) {
            Button("Remove download", systemImage: "trash", role: .destructive) { model.downloads.remove(album: album) }
        } else if !model.isOffline {
            Button("Download", systemImage: "arrow.down.circle") { Task { await model.download(album: album) } }
        }
        if let artistID = album.artistId {
            Divider()
            Button("Go to artist", systemImage: "music.microphone") {
                router.open(.artist(Artist(id: artistID, name: album.artist ?? "")))
            }
        }
    }
}

struct SongMenuItems: View {
    let song: Song
    var showsAlbumLink = true
    var extra: (() -> AnyView)?

    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        Button("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") { model.player.playNext([song]) }
            .disabled(!model.isPlayable(song))
        Button("Add to queue", systemImage: "text.line.last.and.arrowtriangle.forward") { model.player.addToQueue([song]) }
            .disabled(!model.isPlayable(song))
        Divider()
        Button(model.library.starredSongs.contains(song.id) ? "Remove from favorites" : "Add to favorites",
               systemImage: model.library.starredSongs.contains(song.id) ? "heart.slash" : "heart") {
            model.library.toggleStar(song: song)
        }
        Button("Add to playlist…", systemImage: "text.badge.plus") { router.playlistPickerSongs = [song] }
        switch model.downloads.state(for: song.id) {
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
            if let albumID = song.albumId {
                Button("Go to album", systemImage: "square.stack") {
                    router.open(.album(Album(id: albumID, name: song.album ?? "", artist: song.artist, artistId: song.artistId, coverArt: song.coverArt)))
                }
            }
            if let artistID = song.artistId {
                Button("Go to artist", systemImage: "music.microphone") {
                    router.open(.artist(Artist(id: artistID, name: song.artist ?? "")))
                }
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
                .frame(width: 15, height: 15)
                .accessibilityLabel("Downloading")
                .accessibilityValue(Text(value, format: .percent.precision(.fractionLength(0))))
        case .downloaded:
            Image(systemName: "arrow.down.circle.fill")
                .foregroundStyle(Theme.inkFaint)
                .accessibilityLabel("Downloaded")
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
    var extraMenu: (() -> AnyView)?
    let action: () -> Void

    @Environment(AppModel.self) private var model

    private var isCurrent: Bool { model.player.currentSong?.id == song.id }
    private var isPlayable: Bool { model.isPlayable(song) }

    var body: some View {
        HStack(spacing: Theme.Space.small) {
            Button(action: action) {
                HStack(spacing: Theme.Space.medium) {
                    leadingView
                    VStack(alignment: .leading, spacing: Theme.Space.hair) {
                        Text(song.title)
                            .font(Theme.Typeface.rowTitle)
                            .foregroundStyle(isCurrent ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.ink))
                            .lineLimit(1)
                        if showsArtist, let artist = song.artist, !artist.isEmpty {
                            Text(artist)
                                .font(Theme.Typeface.rowDetail)
                                .foregroundStyle(Theme.inkSoft)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: Theme.Space.small)
                    DownloadBadge(state: model.downloads.state(for: song.id))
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
            .disabled(!isPlayable)
            .opacity(isPlayable ? 1 : 0.38)
            Menu {
                SongMenuItems(song: song, showsAlbumLink: showsAlbumLink, extra: extraMenu)
            } label: {
                Label("More", systemImage: "ellipsis")
                    .foregroundStyle(Theme.inkSoft)
            }
            .buttonStyle(IconButtonStyle(size: 36))
            .menuIndicator(.hidden)
        }
        .contextMenu { SongMenuItems(song: song, showsAlbumLink: showsAlbumLink, extra: extraMenu) }
    }

    @ViewBuilder private var leadingView: some View {
        switch leading {
        case .number(let number):
            ZStack {
                if isCurrent {
                    PlayingBars(isAnimating: model.player.isPlaying)
                } else {
                    Text(verbatim: number.map(String.init) ?? "–")
                        .font(Theme.Typeface.numeric)
                        .foregroundStyle(Theme.inkFaint)
                }
            }
            .frame(width: 26)
        case .artwork:
            ArtworkView(id: song.coverArt, size: .thumbnail, cornerRadius: 4)
                .frame(width: 44, height: 44)
                .overlay {
                    if isCurrent {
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
    var shelf: Shelf?
    var cardWidth: CGFloat = 148

    var body: some View {
        if !albums.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Space.standard) {
                SectionHeader(title) {
                    if let shelf {
                        NavigationLink(value: Route.shelf(shelf)) {
                            Text("See all")
                        }
                        .buttonStyle(.plain)
                    }
                }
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
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, Theme.Space.section)
        }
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
        navigationTitle(title)
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(removing: .title)
        #endif
    }

    func screenTitle(verbatim title: String) -> some View {
        navigationTitle(Text(verbatim: title))
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(removing: .title)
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

struct InlineSearchField: View {
    private let prompt: LocalizedStringKey
    private let font: Font
    @Binding private var text: String
    @FocusState private var isFocused: Bool

    init(_ prompt: LocalizedStringKey, text: Binding<String>, font: Font = .title3) {
        self.prompt = prompt
        self.font = font
        _text = text
    }

    #if os(iOS)
    private var voice: VoiceSearch?
    private var onVoice: (() -> Void)?

    init(_ prompt: LocalizedStringKey, text: Binding<String>, voice: VoiceSearch, onVoice: @escaping () -> Void) {
        self.init(prompt, text: text)
        self.voice = voice
        self.onVoice = onVoice
    }
    #endif

    var body: some View {
        VStack(spacing: Theme.Space.small) {
            HStack(spacing: Theme.Space.medium) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Theme.inkFaint)
                    .accessibilityHidden(true)
                TextField(prompt, text: $text)
                    .textFieldStyle(.plain)
                    .font(font)
                    .foregroundStyle(Theme.ink)
                    .focused($isFocused)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                #if os(iOS)
                    .textInputAutocapitalization(.never)
                #endif
                if !text.isEmpty {
                    Button("Clear", systemImage: "xmark.circle.fill") {
                        text = ""
                        isFocused = true
                    }
                    .buttonStyle(IconButtonStyle(size: 36))
                    .foregroundStyle(Theme.inkFaint)
                }
                #if os(iOS)
                if let voice, let onVoice {
                    Button(voice.isListening ? "Stop listening" : "Voice search",
                           systemImage: voice.isListening ? "waveform" : "microphone") {
                        isFocused = false
                        onVoice()
                    }
                    .buttonStyle(IconButtonStyle(size: 36))
                    .foregroundStyle(voice.isListening ? Theme.accent : Theme.inkFaint)
                    .symbolEffect(.variableColor.iterative, isActive: voice.isListening)
                }
                #endif
            }
            .frame(minHeight: 44)
            Hairline()
        }
        .padding(.horizontal, Theme.Space.screen)
    }
}
