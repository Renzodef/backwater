import BackwaterKit
import SwiftUI

/// How many are ticked and what can be done with them. It takes the place of the player and the search field.
struct SelectionBar: View {
    let selection: Selection

    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        let chosen = selection.chosen
        let count = model.downloadCount(of: chosen)
        VStack(spacing: 0) {
            HStack(spacing: Theme.Space.small) {
                Button("Done", systemImage: "xmark", action: finish)
                    .buttonStyle(IconButtonStyle(size: 44))
                    .keyboardShortcut(.cancelAction)
                    .foregroundStyle(Theme.inkSoft)
                VStack(alignment: .leading, spacing: 1) {
                    title(chosen)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.ink)
                    DownloadCountLabel(count: count)
                }
                .lineLimit(1)
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                Button(selection.hasAll ? "Deselect all" : "Select all") { selection.toggleAll() }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.accent)
                    .buttonStyle(PressableStyle())
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                    .keyboardShortcut("a")
            }
            .padding(.leading, Theme.Space.small)
            .padding(.trailing, Theme.Space.standard)
            Hairline()
                .padding(.horizontal, Theme.Space.standard)
            HStack(spacing: 0) {
                action("Download", symbol: "arrow.down.circle", isEnabled: !model.isOffline) {
                    Task { await model.download(chosen) }
                    finish()
                }
                action("Remove", symbol: "trash", hint: "Remove downloads", isEnabled: count.songs > 0) {
                    model.askToRemoveDownloads(of: chosen, finish: finish)
                }
                action("Playlist", symbol: "text.badge.plus", hint: "Add to playlist") {
                    Task { router.playlistPickerSongs = await model.songs(of: chosen) }
                    finish()
                }
                if case .songs(let songs) = chosen { heart(songs) }
                more(chosen)
            }
            .disabled(selection.count == 0)
            .padding(.horizontal, Theme.Space.small)
        }
        .padding(.vertical, Theme.Space.tight)
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: selection.count)
        #endif
    }

    private func finish() {
        withAnimation(Theme.Motion.settle) { router.endSelection() }
    }

    private func title(_ chosen: Selection.Items) -> Text {
        guard selection.count > 0 else { return Text("Nothing selected") }
        return switch chosen {
        case .albums: Text("\(selection.count) albums")
        case .artists: Text("\(selection.count) artists")
        case .songs: Text("\(selection.count) songs")
        }
    }

    @ViewBuilder private func heart(_ songs: [Song]) -> some View {
        if !songs.isEmpty, songs.allSatisfy({ model.library.starredSongs.contains($0.id) }) {
            action("Favorites", symbol: "heart.slash", hint: "Remove from favorites") {
                model.library.unstar(songs)
                finish()
            }
        } else {
            action("Favorites", symbol: "heart", hint: "Add to favorites") {
                model.library.star(songs)
                finish()
            }
        }
    }

    private func more(_ chosen: Selection.Items) -> some View {
        Menu {
            Button("Play", systemImage: "play") { play(chosen) }
            Button("Shuffle", systemImage: "shuffle") { play(chosen, shuffled: true) }
            QueueButtons {
                finish()
                return await model.songs(of: chosen)
            }
            if case .songs(let songs) = chosen, let takeOut = selection.takeOut {
                Divider()
                Button("Remove from playlist", systemImage: "minus.circle", role: .destructive) {
                    takeOut(songs)
                    finish()
                }
            }
        } label: {
            BarLabel(title: "More", symbol: "ellipsis.circle")
        }
        .buttonStyle(PressableStyle())
        .menuIndicator(.hidden)
        .foregroundStyle(Theme.ink)
        .opacity(selection.count > 0 ? 1 : 0.4)
    }

    private func play(_ chosen: Selection.Items, shuffled: Bool = false) {
        Task { model.play(songs: await model.songs(of: chosen), shuffled: shuffled) }
        finish()
    }

    private func action(_ title: LocalizedStringKey, symbol: String, hint: LocalizedStringKey? = nil, isEnabled: Bool = true,
                        perform: @escaping () -> Void) -> some View {
        Button(action: perform) { BarLabel(title: title, symbol: symbol) }
            .buttonStyle(PressableStyle())
            .foregroundStyle(Theme.ink)
            .accessibilityLabel(hint ?? title)
            .disabled(!isEnabled)
            .opacity(isEnabled && selection.count > 0 ? 1 : 0.4)
    }
}

/// A symbol with its name below, as wide as there is room.
private struct BarLabel: View {
    let title: LocalizedStringKey
    let symbol: String

    var body: some View {
        VStack(spacing: Theme.Space.tight) {
            Image(systemName: symbol)
                .font(.title3)
                .frame(height: 24)
            Text(title)
                .font(.caption2.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, minHeight: 56)
        .contentShape(.rect)
    }
}
