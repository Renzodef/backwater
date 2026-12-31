import BackwaterKit
import SwiftUI

/// What is on its way to the device, album by album, and what did not get there.
struct DownloadsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var confirmsCancelling = false
    @Environment(\.scenePhase) private var scenePhase
    /// What is on its way, and what has arrived of the same albums since the page was opened.
    @State private var listed: [Song] = []

    var body: some View {
        let downloads = model.downloads
        let failed = downloads.failedSongs
        NavigationStack {
            List {
                if !listed.isEmpty {
                    if downloads.arriving.isEmpty {
                        summary("On this device") {}
                    } else {
                        summary("\(downloads.arriving.count) downloads in progress") {
                            Button("Cancel all") { confirmsCancelling = true }
                        }
                        if model.isWaitingForWiFi {
                            Label("Waiting for Wi-Fi. You can allow mobile data in Settings.", systemImage: "wifi")
                                .font(.subheadline)
                                .foregroundStyle(Theme.inkSoft)
                                .modifier(PlainRow())
                        }
                        if downloads.missingSpace > 0 {
                            Label("Not enough space for everything: about \(downloads.missingSpace.inBytes) more is needed. What does not fit waits.", systemImage: "exclamationmark.circle")
                                .font(.subheadline)
                                .foregroundStyle(Theme.ink)
                                .padding(.bottom, Theme.Space.small)
                                .modifier(PlainRow(trailing: Theme.Space.screen))
                        }
                    }
                    ForEach(listed.byAlbum()) { ArrivingAlbum(album: $0) }
                }
                if !failed.isEmpty {
                    summary("\(failed.count) downloads failed") {
                        Button("Retry") { Task { await model.retryFailedDownloads() } }
                    }
                    ForEach(failed.byAlbum()) { ArrivingAlbum(album: $0) }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .animation(Theme.Motion.settle, value: listed.count)
            .onChange(of: downloads.arriving.map(\.id), initial: true) {
                listed = listed.listed(arriving: downloads.arriving, isStored: downloads.index.contains)
            }
            .onChange(of: scenePhase) {
                // Whoever comes back sees the page as if it had just been opened.
                if scenePhase == .active, !downloads.arriving.isEmpty { listed = downloads.arriving }
            }
            .overlay {
                if listed.isEmpty, downloads.arriving.isEmpty, failed.isEmpty {
                    ContentUnavailableView("Nothing is downloading", systemImage: "arrow.down.circle",
                                           description: Text("The filter Downloaded shows what is on this device."))
                }
            }
            .navigationTitle("Downloads")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog("Cancel every download in progress?", isPresented: $confirmsCancelling, titleVisibility: .visible) {
                Button("Cancel all downloads", role: .destructive) { downloads.cancelAll() }
                Button("Keep downloading", role: .cancel) {}
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 480)
        #else
        .presentationDetents([.medium, .large])
        #endif
    }

    private func summary(_ title: LocalizedStringKey, @ViewBuilder action: () -> some View) -> some View {
        HStack {
            Text(title)
                .foregroundStyle(Theme.inkSoft)
            Spacer()
            action()
                .buttonStyle(.plain)
                .fontWeight(.semibold)
                .foregroundStyle(Theme.accent)
                .frame(minHeight: 44)
                .contentShape(.rect)
        }
        .frame(minHeight: 44)
        .font(.subheadline)
        .modifier(PlainRow(trailing: Theme.Space.screen))
    }
}

private struct PlainRow: ViewModifier {
    var trailing = Theme.Space.small

    func body(content: Content) -> some View {
        content
            .listRowInsets(EdgeInsets(top: 0, leading: Theme.Space.screen, bottom: 0, trailing: trailing))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

/// One album with the songs of it that were asked for. Its name stays on top while they scroll by.
private struct ArrivingAlbum: View {
    let album: AlbumSongs

    @Environment(AppModel.self) private var model

    var body: some View {
        Section {
            ForEach(album.songs) { ArrivingRow(song: $0, showsArtist: album.artist == nil).modifier(PlainRow()) }
        } header: {
            header
                .textCase(nil)
                .padding(.leading, Theme.Space.screen)
                .padding(.trailing, Theme.Space.small)
                .padding(.vertical, Theme.Space.small)
                .background(Theme.background)
                .listRowInsets(EdgeInsets())
        }
    }

    private var header: some View {
        let missing = album.songs.map(\.id).filter { !model.downloads.index.contains($0) }
        let arrived = album.songs.count - missing.count
        return HStack(spacing: Theme.Space.medium) {
            ArtworkView(id: album.coverArt, size: .thumbnail, cornerRadius: 4)
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: Theme.Space.hair) {
                Text(verbatim: album.title ?? album.songs.first?.title ?? "")
                    .font(Theme.Typeface.rowTitle.weight(.semibold))
                    .foregroundStyle(Theme.ink)
                if let artist = album.artist, !artist.isEmpty {
                    Text(verbatim: artist)
                        .font(Theme.Typeface.rowDetail)
                        .foregroundStyle(Theme.inkSoft)
                }
            }
            .lineLimit(1)
            Spacer(minLength: Theme.Space.small)
            Text(verbatim: "\(arrived)/\(album.songs.count)")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(Theme.inkSoft)
                .accessibilityLabel("\(arrived) of \(album.songs.count)")
            CancelButton(title: "Cancel the album", isDone: missing.isEmpty) { model.downloads.cancel(songIDs: missing) }
        }
    }
}

private struct CancelButton: View {
    let title: LocalizedStringKey
    /// The place stays, so that nothing moves when a song arrives.
    let isDone: Bool
    let action: () -> Void

    var body: some View {
        Button(title, systemImage: "xmark", action: action)
            .buttonStyle(IconButtonStyle(size: 44))
            .font(.subheadline)
            .foregroundStyle(Theme.inkSoft)
            .opacity(isDone ? 0 : 1)
            .disabled(isDone)
            .accessibilityHidden(isDone)
    }
}

private struct ArrivingRow: View {
    let song: Song
    let showsArtist: Bool

    @Environment(AppModel.self) private var model

    var body: some View {
        let state = model.downloads.state(for: song.id)
        HStack(spacing: Theme.Space.medium) {
            Text(verbatim: song.track.map(String.init) ?? "")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(Theme.inkFaint)
                .frame(width: 44)
            VStack(alignment: .leading, spacing: Theme.Space.hair) {
                Text(verbatim: song.title)
                    .font(Theme.Typeface.rowTitle)
                    .foregroundStyle(Theme.ink)
                if showsArtist, let artist = song.artist, !artist.isEmpty {
                    Text(verbatim: artist)
                        .font(Theme.Typeface.rowDetail)
                        .foregroundStyle(Theme.inkSoft)
                }
            }
            .lineLimit(1)
            Spacer(minLength: Theme.Space.small)
            DownloadBadge(state: state, side: 20)
                .font(.title3)
            CancelButton(title: "Cancel download", isDone: state == .downloaded) { model.downloads.cancel(songID: song.id) }
        }
        .frame(minHeight: 48)
        .accessibilityElement(children: .combine)
    }
}

/// In the dock, and so on every page, as long as something arrives.
struct ArrivingButton: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        let isShort = model.downloads.missingSpace > 0
        Button { router.isDownloadsPresented = true } label: {
            ProgressRing(value: model.downloads.overallProgress)
                .overlay {
                    Image(systemName: isShort ? "exclamationmark" : "arrow.down")
                        .font(.system(size: isShort ? 13 : 10, weight: .bold))
                        .foregroundStyle(Theme.accent)
                }
                .frame(width: 24, height: 24)
        }
        .buttonStyle(IconButtonStyle(size: 44))
        .accessibilityLabel("\(model.downloads.arriving.count) downloads in progress")
        .accessibilityValue(isShort ? Text("Not enough space for all downloads") : Text(verbatim: ""))
        .accessibilityHint("Shows the songs")
    }
}
