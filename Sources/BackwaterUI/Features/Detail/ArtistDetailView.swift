import BackwaterKit
import SwiftUI

struct ArtistDetailView: View {
    let artist: Artist

    @Environment(AppModel.self) private var model
    @Environment(\.layoutMode) private var layoutMode
    @State private var albums: [Album] = []
    @State private var info: ArtistInfo?
    @State private var isLoaded = false
    @State private var showsFullBiography = false
    /// From the server, because a song in the player leads here with the name only.
    @State private var musicBrainzId: String?
    @State private var selection = Selection()

    init(artist: Artist) {
        self.artist = artist
    }

    private var cover: String? { model.library.cover(of: artist) ?? albums.first?.coverArt }

    /// Counts what the page shows. Until that is there, what the device knows of the artist.
    private var downloadCount: DownloadCount {
        model.downloadCount(of: isLoaded ? albums : model.downloads.lists.albums.filter { $0.isBy(artist) })
    }

    private var biography: String? {
        guard let text = info?.biography else { return nil }
        let plain = text.replacing(#/<[^>]+>/#, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        return plain.isEmpty ? nil : plain
    }

    var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: Theme.Space.section) {
                header
                discography
                if let biography { about(biography) }
                if let similar = info?.similarArtists, !similar.isEmpty, !model.isOffline { related(similar) }
            }
            .padding(.top, Theme.Space.standard)
            .background(alignment: .top) { TintedBackdrop(artworkID: cover) }
        }
        .environment(selection)
        .onChange(of: albums, initial: true) { selection.offer(.albums($1)) }
        .screenTitle(verbatim: artist.name)
        .task(id: artist.id) { await load() }
    }

    private var picture: some View {
        let side: CGFloat = layoutMode == .compact ? 104 : 148
        return PictureButton(id: cover, name: artist.name, cornerRadius: side / 2) {
            ArtworkView(id: cover, size: .medium, isCircle: true)
                .frame(width: side)
        }
        .shadow(color: .black.opacity(0.18), radius: 20, y: 10)
    }

    private func load() async {
        if model.isOffline {
            albums = model.downloads.lists.albums.filter { $0.isBy(artist) }
            isLoaded = true
            return
        }
        if let detail = try? await model.library.artistDetail(id: artist.id) {
            albums = detail.albums.sorted(by: SortChoice(key: .year, ascending: false))
            musicBrainzId = detail.artist.musicBrainzId
        } else {
            albums = model.visibleAlbums.filter { $0.isBy(artist) }
        }
        isLoaded = true
        info = await model.library.artistInfo(id: artist.id)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.Space.large) {
            HStack(alignment: .bottom, spacing: Theme.Space.standard) {
                VStack(alignment: .leading, spacing: Theme.Space.small) {
                    Eyebrow("Artist")
                    ViewThatFits(in: .horizontal) {
                        // A single long word gets smaller before it is divided.
                        if !artist.name.contains(" ") {
                            Text(artist.name)
                            Text(artist.name).font(Theme.Typeface.title)
                            Text(artist.name).font(Theme.Typeface.heading)
                        }
                        Text(artist.name)
                    }
                    .font(Theme.Typeface.display)
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                    // Keeps its line while the albums load, or everything below would move down when they come.
                    let count = isLoaded ? albums.count : artist.albumCount ?? 0
                    Text("\(count) albums")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(Theme.inkSoft)
                        .opacity(count == 0 ? 0 : 1)
                        .accessibilityHidden(count == 0)
                    DownloadSummary(count: downloadCount)
                }
                Spacer(minLength: 0)
                picture
            }
            HStack(spacing: Theme.Space.medium) {
                Group {
                    Button("Play", systemImage: "play.fill") { Task { await model.play(artist: artist) } }
                        .buttonStyle(CapsuleActionStyle(.filled))
                    Button("Shuffle", systemImage: "shuffle") { Task { await model.play(artist: artist, shuffled: true) } }
                        .buttonStyle(CapsuleActionStyle(.outlined))
                }
                .disabled(albums.isEmpty)
            }
            .frame(maxWidth: 520)
            RateYourMusicLink(subject: .artist(artist.name, id: musicBrainzId ?? artist.musicBrainzId, albums: albums.map(\.name)))
                // The room for a finger is part of the gap around it.
                .padding(.vertical, -Theme.Space.small)
        }
        .padding(.horizontal, Theme.Space.screen)
    }

    @ViewBuilder private var discography: some View {
        if !albums.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Space.standard) {
                SectionHeader("Albums") {
                    // The symbol, not the room around it, ends where the covers end.
                    SelectButton(selection: selection).padding(.trailing, -Theme.Space.medium)
                }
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
