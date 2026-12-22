import BackwaterKit
import SwiftUI

struct SearchView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var results = SearchResults()
    @State private var isSearching = false
    #if os(iOS)
    @State private var voice = VoiceSearch()
    @State private var voiceFailure: VoiceSearch.Failure?
    #endif

    init() {}

    private var needle: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: Theme.Space.large) {
                LargeHeading("Search")
                #if os(iOS)
                InlineSearchField("Artists, albums, songs", text: $query, voice: voice) { listen() }
                #else
                InlineSearchField("Artists, albums, songs", text: $query)
                #endif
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
        #if os(iOS)
        .onChange(of: voice.transcript) { _, text in
            if !text.isEmpty { query = text }
        }
        .onDisappear { voice.cancel() }
        .alert(voiceFailure?.message ?? "", isPresented: Binding { voiceFailure != nil } set: { if !$0 { voiceFailure = nil } }) {
            if voiceFailure == .notAllowed, let settings = URL(string: UIApplication.openSettingsURLString) {
                Link("Open Settings", destination: settings)
            }
            Button("OK", role: .cancel) {}
        }
        #endif
    }

    #if os(iOS)
    private func listen() {
        guard !voice.isListening else { return voice.cancel() }
        Task {
            do {
                query = try await voice.listen(hints: model.spokenHints, player: model.player)
            } catch let failure as VoiceSearch.Failure {
                voiceFailure = failure
            } catch {}
        }
    }
    #endif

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
        let found = await model.search(text)
        guard !Task.isCancelled else { return }
        results = found
        isSearching = false
    }
}
