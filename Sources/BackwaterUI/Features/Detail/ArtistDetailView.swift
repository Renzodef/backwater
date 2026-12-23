import BackwaterKit
import SwiftUI

struct ArtistDetailView: View {
    let artist: Artist

    @Environment(AppModel.self) private var model
    @Environment(\.layoutMode) private var layoutMode
    @State private var albums: [Album] = []
    @State private var info: ArtistInfo?
    @State private var topSongs: [Song] = []
    @State private var isLoaded = false
    @State private var showsFullBiography = false

    init(artist: Artist) {
        self.artist = artist
    }

    private var cover: String? { model.library.cover(of: artist) ?? albums.first?.coverArt }

    private var biography: String? {
        guard let text = info?.biography else { return nil }
        let plain = text.replacing(#/<[^>]+>/#, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        return plain.isEmpty ? nil : plain
    }

    var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: Theme.Space.section) {
                header
                if !topSongs.isEmpty { popular }
                discography
                if let biography { about(biography) }
                if let similar = info?.similarArtists, !similar.isEmpty, !model.isOffline { related(similar) }
            }
            .padding(.top, Theme.Space.standard)
            .background(alignment: .top) { TintedBackdrop(artworkID: cover) }
        }
        .screenTitle(verbatim: artist.name)
        .toolbar {
            ToolbarItem(placement: .primaryAction) { PinButton(pin: Pin(artist), showsState: true) }
        }
        .task(id: artist.id) { await load() }
    }

    private func load() async {
        if model.isOffline {
            albums = model.downloads.index.albums.filter { $0.artistId == artist.id }
            isLoaded = true
            return
        }
        if let detail = try? await model.library.artistDetail(id: artist.id) {
            albums = detail.albums.sorted(by: SortChoice(key: .year, ascending: false))
        } else {
            albums = model.visibleAlbums.filter { $0.artistId == artist.id }
        }
        isLoaded = true
        async let songs = model.library.topSongs(artist: artist)
        async let details = model.library.artistInfo(id: artist.id)
        topSongs = Array(await songs.prefix(5))
        info = await details
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.Space.large) {
            HStack(alignment: .bottom, spacing: Theme.Space.standard) {
                VStack(alignment: .leading, spacing: Theme.Space.small) {
                    Eyebrow("Artist")
                    Text(artist.name)
                        .font(Theme.Typeface.display)
                        .foregroundStyle(Theme.ink)
                        .lineLimit(3)
                        .minimumScaleFactor(0.7)
                        .accessibilityAddTraits(.isHeader)
                    if !albums.isEmpty {
                        Text("\(albums.count) albums")
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(Theme.inkSoft)
                    }
                }
                Spacer(minLength: 0)
                ArtworkView(id: cover, size: .medium, isCircle: true)
                    .frame(width: layoutMode == .compact ? 104 : 148)
                    .shadow(color: .black.opacity(0.18), radius: 20, y: 10)
            }
            HStack(spacing: Theme.Space.medium) {
                Button("Play", systemImage: "play.fill") { Task { await model.play(artist: artist) } }
                    .buttonStyle(CapsuleActionStyle(.filled))
                Button("Shuffle", systemImage: "shuffle") { Task { await model.play(artist: artist, shuffled: true) } }
                    .buttonStyle(CapsuleActionStyle(.outlined))
                let isStarred = model.library.starredArtists.contains(artist.id)
                Button(isStarred ? "Remove from favorites" : "Add to favorites", systemImage: isStarred ? "heart.fill" : "heart") {
                    model.library.toggleStar(artist: artist)
                }
                .buttonStyle(IconButtonStyle(size: 48))
                .font(.title3)
                .foregroundStyle(isStarred ? Theme.accent : Theme.inkSoft)
            }
            .frame(maxWidth: 520)
            .disabled(albums.isEmpty)
        }
        .padding(.horizontal, Theme.Space.screen)
    }

    private var popular: some View {
        VStack(alignment: .leading, spacing: Theme.Space.small) {
            SectionHeader("Popular")
            LazyVStack(spacing: 0) {
                ForEach(topSongs) { song in
                    SongRow(song: song, showsArtist: false) { model.play(songs: topSongs, startAt: song) }
                    Hairline().padding(.leading, 56)
                }
            }
            .padding(.horizontal, Theme.Space.screen)
        }
    }

    @ViewBuilder private var discography: some View {
        if !albums.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Space.standard) {
                SectionHeader("Albums")
                AlbumGrid(albums: albums, showsArtist: false)
            }
        } else if isLoaded {
            ContentUnavailableView("No albums", systemImage: "square.stack",
                                   description: Text(model.isOffline ? "Nothing downloaded yet." : "Your server has no albums yet."))
        } else {
            LoadingRow()
        }
    }

    private func about(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.medium) {
            SectionHeader("About")
            VStack(alignment: .leading, spacing: Theme.Space.small) {
                Text(verbatim: text)
                    .font(.system(.body, design: .serif))
                    .foregroundStyle(Theme.inkSoft)
                    .lineSpacing(4)
                    .lineLimit(showsFullBiography ? nil : 5)
                Button(showsFullBiography ? "Show less" : "Read more") {
                    withAnimation(Theme.Motion.settle) { showsFullBiography.toggle() }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.accent)
                .frame(minHeight: 44)
                .buttonStyle(.plain)
            }
            .frame(maxWidth: 640, alignment: .leading)
            .padding(.horizontal, Theme.Space.screen)
        }
    }

    private func related(_ artists: [Artist]) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.standard) {
            SectionHeader("Similar artists")
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: Theme.Space.standard) {
                    ForEach(artists) { artist in
                        ArtistBubble(artist: artist)
                    }
                }
                .padding(.horizontal, Theme.Space.screen)
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
    }
}
