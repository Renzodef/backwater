import BackwaterKit
import SwiftUI

/// Finds names on the device while the text changes, and lets the server add what it knows.
@MainActor
@Observable
final class Finder {
    struct Input: Equatable, Sendable {
        var filters: Set<LibraryFilter>
        var facts: LibraryFacts
        var artists: [Artist]
        var albums: [Album]
        var playlists: [Playlist]
        var songs: [Song]

        /// Playlists have no year or genre, so most filters leave them out.
        var index: SearchIndex {
            SearchIndex(
                artists: artists.filtered(by: filters, facts: facts, albums: albums),
                albums: albums.filtered(by: filters, facts: facts),
                playlists: filters.allSatisfy { $0 == .downloaded } ? playlists.filtered(by: filters, facts: facts) : [],
                songs: songs.filtered(by: filters, facts: facts)
            )
        }

        func narrowed(_ results: SearchResults) -> SearchResults {
            guard !filters.isEmpty else { return results }
            return SearchResults(
                artists: results.artists.filtered(by: filters, facts: facts, albums: albums),
                albums: results.albums.filtered(by: filters, facts: facts),
                songs: results.songs.filtered(by: filters, facts: facts)
            )
        }
    }

    private(set) var hits: [SearchHit] = []
    /// The text the hits belong to.
    private(set) var text = ""
    private(set) var isAsking = false
    private(set) var revision = 0
    @ObservationIgnored private var index = SearchIndex()
    @ObservationIgnored private var input: Input?
    /// What the server said to the last searches, so that its results do not vanish while it is asked again.
    @ObservationIgnored private var answers: [(query: String, results: SearchResults)] = []
    @ObservationIgnored private var finished: (text: String, revision: Int)?

    /// Coming back from a result asks for the same thing again, and then everything can stay as it is.
    func prepare(_ input: Input) async {
        guard input != self.input else { return }
        let index = await Task.detached(priority: .userInitiated) { input.index }.value
        guard !Task.isCancelled else { return }
        self.index = index
        self.input = input
        revision += 1
    }

    func find(_ text: String, asking server: (String) async -> SearchResults?) async {
        guard !text.isEmpty else {
            hits = []
            self.text = ""
            return
        }
        if let finished, finished == (text, revision) { return }
        // The results on the screen are about to change, so going back to that text has to ask again.
        finished = nil
        let revision = revision
        // Waiting for the index would hide results that the server could already give.
        isAsking = true
        let queries = SearchQuery.candidates(for: text)
        let earlier = answers.reduce(into: SearchResults()) { all, answer in
            all.artists += answer.results.artists
            all.albums += answer.results.albums
            all.songs += answer.results.songs
        }
        if answer(to: text) == nil { await show(text, extra: earlier, isAnswer: false, for: text) }
        var hasWaited = false
        var isAnswered = true
        for query in queries {
            if answer(to: query) == nil {
                if !hasWaited { try? await Task.sleep(for: .milliseconds(300)) }
                hasWaited = true
                guard !Task.isCancelled else { return }
                let results = await server(query)
                guard !Task.isCancelled else { return }
                if let results { answers = answers.suffix(5) + [(query, results)] } else { isAnswered = false }
            }
            let answer = answer(to: query)
            await show(query, extra: answer ?? earlier, isAnswer: answer != nil, for: text)
            if !hits.isEmpty { break }
        }
        guard !Task.isCancelled else { return }
        isAsking = false
        // Without an answer it is worth asking again.
        if isAnswered { finished = (text, revision) }
    }

    private func answer(to query: String) -> SearchResults? { answers.last { $0.query == query }?.results }

    private func show(_ query: String, extra: SearchResults, isAnswer: Bool, for text: String) async {
        let index = index
        let extra = input?.narrowed(extra) ?? extra
        let found = await Task.detached(priority: .userInitiated) { index.hits(for: query, extra: extra, trustsExtra: isAnswer) }.value
        guard !Task.isCancelled else { return }
        hits = found
        self.text = text
    }
}

struct ResultsView: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @State private var finder = Finder()
    @State private var scroll = ScrollPosition()
    @State private var brake = ScrollBrake()

    private struct Request: Equatable {
        var text: String
        var revision: Int
    }

    var body: some View {
        let needle = router.browser.needle
        let input = model.finderInput(filters: router.browser.filters)
        ScrollView {
            // While typing they are right above the field.
            if !router.isSearchFocused {
                ActiveFilters(isForSearch: true).padding(.top, Theme.Space.small)
            }
            LazyVStack(spacing: 0) {
                if finder.hits.isEmpty {
                    if finder.isAsking || finder.text != needle {
                        LoadingRow()
                    } else {
                        ContentUnavailableView.search(text: needle)
                    }
                }
                ForEach(finder.hits) { hit in
                    HitRow(hit: hit, text: finder.text)
                        .swipeToQueue(hit.song)
                    Hairline().padding(.leading, 62)
                }
            }
            .padding(.horizontal, Theme.Space.screen)
            .padding(.vertical, Theme.Space.small)
            .scrollBrake(brake)
        }
        .scrollPosition($scroll)
        .endButton($scroll, brake: brake)
        .scrollDismissesKeyboard(.immediately)
        .swipeToQueueContainer()
        .background(Theme.background)
        .task(id: input) { await finder.prepare(input) }
        .task(id: Request(text: needle, revision: finder.revision)) {
            await finder.find(needle) { [model] query in
                model.isOffline ? nil : try? await model.library.search(query)
            }
        }
    }
}

private struct HitRow: View {
    let hit: SearchHit
    let text: String

    @Environment(\.colorScheme) private var colorScheme
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        HStack(spacing: 0) {
            Button(action: open) {
                HStack(spacing: Theme.Space.medium) {
                    ArtworkView(id: cover, size: .thumbnail, cornerRadius: hit.isPlaylist ? 12 : 5, isCircle: hit.isArtist)
                        .frame(width: 50, height: 50)
                    VStack(alignment: .leading, spacing: Theme.Space.hair) {
                        Text(name)
                            .font(Theme.Typeface.rowTitle)
                            .foregroundStyle(Theme.ink)
                        detail
                            .font(Theme.Typeface.rowDetail)
                            .foregroundStyle(Theme.inkSoft)
                    }
                    .lineLimit(1)
                    Spacer(minLength: Theme.Space.small)
                    switch hit {
                    case .album(let album): DownloadCountLabel(count: model.downloadCount(of: album))
                    case .playlist(let playlist): DownloadCountLabel(count: model.downloadCount(of: playlist))
                    case .artist, .song: EmptyView()
                    }
                }
                .padding(.vertical, 6)
                .contentShape(.rect)
            }
            .buttonStyle(PressableStyle(scale: 0.99))
            Button("Play", systemImage: "play.fill", action: play)
                .font(.footnote)
                .buttonStyle(IconButtonStyle(size: 44))
                .foregroundStyle(Theme.inkSoft)
                .accessibilityLabel("Play \(hit.name)")
        }
        .contextMenu {
            switch hit {
            case .artist(let artist): ArtistMenuItems(artist: artist)
            case .album(let album): AlbumMenuItems(album: album)
            case .song(let song): SongMenuItems(song: song)
            case .playlist(let playlist):
                Button("Shuffle", systemImage: "shuffle") { Task { await model.play(playlist: playlist, shuffled: true) } }
                QueueButtons(playlist: playlist) { await model.songs(of: playlist) }
            }
        }
    }

    private var cover: String? {
        switch hit {
        case .artist(let artist): model.library.cover(of: artist)
        case .album(let album): album.coverArt
        case .playlist(let playlist): playlist.coverArt
        case .song(let song): song.coverArt
        }
    }

    private var name: AttributedString {
        var name = AttributedString(hit.name)
        if let range = SearchIndex.highlight(text, in: hit.name), let marked = Range(range, in: name) {
            name[marked].foregroundColor = Theme.accent.color(for: colorScheme)
            name[marked].inlinePresentationIntent = .stronglyEmphasized
        }
        return name
    }

    private var detail: Text {
        switch hit {
        case .artist(let artist):
            if let count = artist.albumCount, count > 0 { Text("Artist, \(count) albums") } else { Text("Artist") }
        case .album(let album):
            if let artist = album.artist, !artist.isEmpty { Text("Album, \(artist)") } else { Text("Album") }
        case .playlist(let playlist):
            Text("Playlist, \(playlist.songCount ?? 0) songs")
        case .song(let song):
            if let artist = song.artist, !artist.isEmpty { Text("Song, \(artist)") } else { Text("Song") }
        }
    }

    private func open() {
        switch hit {
        case .artist(let artist): router.open(.artist(artist))
        case .album(let album): router.open(.album(album))
        case .playlist(let playlist): router.open(.playlist(playlist))
        case .song: play()
        }
    }

    private func play() {
        // The keyboard makes room for the player.
        router.isSearchFocused = false
        switch hit {
        case .artist(let artist): Task { await model.play(artist: artist) }
        case .album(let album): Task { await model.play(album: album) }
        case .playlist(let playlist): Task { await model.play(playlist: playlist) }
        case .song(let song): model.play(songs: [song])
        }
    }
}

private extension SearchHit {
    var isArtist: Bool { if case .artist = self { true } else { false } }
    var isPlaylist: Bool { if case .playlist = self { true } else { false } }
    var song: Song? { if case .song(let song) = self { song } else { nil } }
}
