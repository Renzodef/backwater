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
    @State private var showsPicture = false
    @Namespace private var namespace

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
                discography
                if let biography { about(biography) }
                if let similar = info?.similarArtists, !similar.isEmpty, !model.isOffline { related(similar) }
            }
            .padding(.top, Theme.Space.standard)
            .background(alignment: .top) { TintedBackdrop(artworkID: cover) }
        }
        .screenTitle(verbatim: artist.name)
        .task(id: artist.id) { await load() }
        #if os(iOS)
        .fullScreenCover(isPresented: $showsPicture) {
            viewer.navigationTransition(.zoom(sourceID: "picture", in: namespace))
        }
        #else
        .sheet(isPresented: $showsPicture) { viewer }
        #endif
    }

    @ViewBuilder private var viewer: some View {
        if let cover { PictureViewer(id: cover, name: artist.name).environment(model) }
    }

    private var picture: some View {
        let side: CGFloat = layoutMode == .compact ? 104 : 148
        return Button { showsPicture = true } label: {
            ArtworkView(id: cover, size: .medium, isCircle: true)
                .frame(width: side)
                #if os(iOS)
                .matchedTransitionSource(id: "picture", in: namespace) { $0.clipShape(.rect(cornerRadius: side / 2)) }
                #endif
                .shadow(color: .black.opacity(0.18), radius: 20, y: 10)
        }
        .buttonStyle(PressableStyle())
        .disabled(cover == nil)
        .accessibilityLabel("Show picture")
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
        info = await model.library.artistInfo(id: artist.id)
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
                picture
            }
            HStack(spacing: Theme.Space.medium) {
                Button("Play", systemImage: "play.fill") { Task { await model.play(artist: artist) } }
                    .buttonStyle(CapsuleActionStyle(.filled))
                Button("Shuffle", systemImage: "shuffle") { Task { await model.play(artist: artist, shuffled: true) } }
                    .buttonStyle(CapsuleActionStyle(.outlined))
            }
            .frame(maxWidth: 520)
            .disabled(albums.isEmpty)
        }
        .padding(.horizontal, Theme.Space.screen)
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
