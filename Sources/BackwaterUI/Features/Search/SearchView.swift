import BackwaterKit
import SwiftUI

struct SearchView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var results = SearchResults()
    @State private var isSearching = false

    init() {}

    private var needle: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: Theme.Space.large) {
                LargeHeading("Search")
                InlineSearchField("Artists, albums, songs", text: $query)
                if needle.isEmpty {
                    idle
                } else if results.isEmpty {
                    if isSearching {
                        LoadingRow()
                    } else {
                        ContentUnavailableView.search(text: needle)
                    }
                } else {
                    found
                }
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .screenTitle("Search")
        .task(id: needle) { await search() }
    }

    @ViewBuilder private var idle: some View {
        if model.isOffline {
            OfflineNote()
        } else {
            let artists = model.library.starred.artists
            if !artists.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.standard) {
                    SectionHeader("Favorite artists")
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: Theme.Space.standard) {
                            ForEach(artists) { ArtistBubble(artist: $0) }
                        }
                        .padding(.horizontal, Theme.Space.screen)
                    }
                    .scrollIndicators(.hidden)
                    .scrollClipDisabled()
                }
            }
            if !model.library.discover.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.standard) {
                    SectionHeader("Discover")
                    AlbumGrid(albums: model.library.discover)
                }
            }
        }
    }

    private var found: some View {
        VStack(alignment: .leading, spacing: Theme.Space.section) {
            if !results.artists.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.standard) {
                    SectionHeader("Artists")
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: Theme.Space.standard) {
                            ForEach(results.artists) { ArtistBubble(artist: $0) }
                        }
                        .padding(.horizontal, Theme.Space.screen)
                    }
                    .scrollIndicators(.hidden)
                    .scrollClipDisabled()
                }
            }
            AlbumShelf(title: "Albums", albums: results.albums)
            if !results.songs.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.small) {
                    SectionHeader("Songs")
                    LazyVStack(spacing: 0) {
                        ForEach(results.songs) { song in
                            SongRow(song: song) { model.play(songs: [song]) }
                            Hairline().padding(.leading, 56)
                        }
                    }
                    .padding(.horizontal, Theme.Space.screen)
                }
            }
        }
    }

    private func search() async {
        let text = needle
        guard !text.isEmpty else {
            results = SearchResults()
            isSearching = false
            return
        }
        isSearching = true
        try? await Task.sleep(for: .milliseconds(320))
        guard !Task.isCancelled else { return }
        var found = SearchResults()
        if !model.isOffline, let remote = try? await model.library.search(text) {
            found = remote
        }
        guard !Task.isCancelled else { return }
        if found.isEmpty { found = local(text) }
        results = found
        isSearching = false
    }

    private func local(_ text: String) -> SearchResults {
        SearchResults(
            artists: Array(model.visibleArtists.filter { $0.name.localizedStandardContains(text) }.prefix(12)),
            albums: Array(model.visibleAlbums.filter {
                $0.name.localizedStandardContains(text) || ($0.artist ?? "").localizedStandardContains(text)
            }.prefix(20)),
            songs: Array(model.downloads.index.allSongs.filter {
                $0.title.localizedStandardContains(text) || ($0.artist ?? "").localizedStandardContains(text)
            }.prefix(30))
        )
    }
}
