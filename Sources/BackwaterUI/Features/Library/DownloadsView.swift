import BackwaterKit
import SwiftUI

/// What is on its way to the device, song by song, and what did not get there.
struct DownloadsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var confirmsCancelling = false
    /// Everything on its way since the page was opened. What has arrived stays in its place, so that no row moves away under a finger.
    @State private var listed: [Song] = []

    var body: some View {
        let downloads = model.downloads
        let failed = downloads.failedSongs
        NavigationStack {
            List {
                if !listed.isEmpty {
                    Section {
                        if !downloads.arriving.isEmpty, model.isWaitingForWiFi {
                            Label("Waiting for Wi-Fi. You can allow mobile data in Settings.", systemImage: "wifi")
                                .font(.subheadline)
                                .foregroundStyle(Theme.inkSoft)
                                .modifier(PlainRow())
                        }
                        ForEach(listed) { ArrivingRow(song: $0).modifier(PlainRow()) }
                    } header: {
                        if downloads.arriving.isEmpty {
                            header("On this device") {}
                        } else {
                            header("\(downloads.arriving.count) downloads in progress") {
                                Button("Cancel all") { confirmsCancelling = true }
                            }
                        }
                    }
                }
                if !failed.isEmpty {
                    Section {
                        ForEach(failed) { ArrivingRow(song: $0).modifier(PlainRow()) }
                    } header: {
                        header("\(failed.count) downloads failed") {
                            Button("Retry") { downloads.retryFailed() }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .animation(Theme.Motion.settle, value: listed.count)
            .onChange(of: downloads.arriving.map(\.id), initial: true) { _, ids in
                let ids = Set(ids), known = Set(listed.map(\.id))
                listed = listed.filter { ids.contains($0.id) || downloads.index.contains($0.id) } + downloads.arriving.filter { !known.contains($0.id) }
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

    private func header(_ title: LocalizedStringKey, @ViewBuilder action: () -> some View) -> some View {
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
        .textCase(nil)
        .padding(.horizontal, Theme.Space.screen)
        .background(Theme.background)
        .listRowInsets(EdgeInsets())
    }
}

private struct PlainRow: ViewModifier {
    func body(content: Content) -> some View {
        content
            .listRowInsets(EdgeInsets(top: Theme.Space.tight, leading: Theme.Space.screen, bottom: Theme.Space.tight, trailing: Theme.Space.small))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

private struct ArrivingRow: View {
    let song: Song

    @Environment(AppModel.self) private var model

    var body: some View {
        let state = model.downloads.state(for: song.id)
        HStack(spacing: Theme.Space.medium) {
            ArtworkView(id: song.coverArt, size: .thumbnail, cornerRadius: 4)
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: Theme.Space.hair) {
                Text(verbatim: song.title)
                    .font(Theme.Typeface.rowTitle)
                    .foregroundStyle(Theme.ink)
                Text(verbatim: [song.artist, song.album].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: ", "))
                    .font(Theme.Typeface.rowDetail)
                    .foregroundStyle(Theme.inkSoft)
            }
            .lineLimit(1)
            Spacer(minLength: Theme.Space.small)
            DownloadBadge(state: state, side: 20)
                .font(.title3)
            Button("Cancel download", systemImage: "xmark") { model.downloads.cancel(songID: song.id) }
                .buttonStyle(IconButtonStyle(size: 44))
                .font(.subheadline)
                .foregroundStyle(Theme.inkSoft)
                .opacity(state == .downloaded ? 0 : 1)
                .disabled(state == .downloaded)
        }
        .accessibilityElement(children: .combine)
    }
}

/// In the dock, and so on every page, as long as something arrives.
struct ArrivingButton: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        Button { router.isDownloadsPresented = true } label: {
            ProgressRing(value: model.downloads.overallProgress)
                .overlay {
                    Image(systemName: "arrow.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Theme.accent)
                }
                .frame(width: 24, height: 24)
        }
        .buttonStyle(IconButtonStyle(size: 44))
        .accessibilityLabel("\(model.downloads.arriving.count) downloads in progress")
        .accessibilityHint("Shows the songs")
    }
}
