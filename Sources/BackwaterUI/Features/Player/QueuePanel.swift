import BackwaterKit
import SwiftUI

struct QueuePanel: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        let player = model.player
        let upNext = player.queue.upNext
        // A song that started playing in the meantime is no longer up for a choice.
        let chosen = (router.queueSelection ?? []).intersection(upNext.map(\.id))
        let isEditing = router.queueSelection != nil && !upNext.isEmpty
        let wanted = upNext.prefix { !$0.isSuggested }
        let suggested = upNext.dropFirst(wanted.count)
        VStack(spacing: 0) {
            List(selection: nativeSelection) {
                if let current = player.current {
                    header(Text("Now playing"))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .selectionDisabled()
                    QueueRow(item: current, isCurrent: true) {}
                        .selectionDisabled()
                }
                HStack(spacing: Theme.Space.standard) {
                    header(isEditing && !chosen.isEmpty ? Text("\(chosen.count) selected") : wanted.isEmpty && !suggested.isEmpty ? Text("Similar music") : Text("Up next"))
                    Spacer()
                    if isEditing {
                        Button(chosen.count == upNext.count ? "Deselect all" : "Select all") {
                            router.queueSelection = chosen.count == upNext.count ? [] : Set(upNext.map(\.id))
                        }
                        Button("Done") { setEditing(false) }
                    } else if !upNext.isEmpty {
                        Button("Edit") { setEditing(true) }
                        Button("Clear") { player.clearUpNext() }
                    }
                }
                .buttonStyle(.plain)
                .font(.footnote.weight(.semibold))
                .frame(minHeight: 44)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .selectionDisabled()
                rows(wanted, chosen: chosen, isEditing: isEditing)
                if !wanted.isEmpty, !suggested.isEmpty {
                    header(Text("Similar music"))
                        .frame(minHeight: 44)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .selectionDisabled()
                }
                rows(suggested, chosen: chosen, isEditing: isEditing)
                if upNext.isEmpty {
                    Text("Nothing queued. Use “Play next” or “Play last” on any song.")
                        .font(.subheadline)
                        .opacity(0.6)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .selectionDisabled()
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            #if os(iOS)
            .environment(\.editMode, .constant(isEditing ? .active : .inactive))
            #endif
            if isEditing {
                QueueEditBar(isEnabled: !chosen.isEmpty, onMove: { move(chosen, to: $0) }, onRemove: { remove(chosen) })
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .onChange(of: upNext.isEmpty) { _, isEmpty in
            if isEmpty { setEditing(false) }
        }
        .onDisappear { router.queueSelection = nil }
    }

    private func rows(_ items: ArraySlice<QueueItem>, chosen: Set<UUID>, isEditing: Bool) -> some View {
        ForEach(items) { item in
            QueueRow(item: item, isCurrent: false, choice: isEditing ? chosen.contains(item.id) : nil) {
                if isEditing { router.queueSelection = chosen.symmetricDifference([item.id]) } else { model.player.jump(to: item.id) }
            }
            .contextMenu {
                ForEach(QueuePlace.allCases, id: \.self) { place in
                    Button(place.moveTitle, systemImage: place.moveSymbol) { move([item.id], to: place) }
                }
                Divider()
                Button("Remove", systemImage: "trash", role: .destructive) { remove([item.id]) }
            }
            .deleteDisabled(isEditing)
        }
        .onMove { source, destination in
            model.player.moveUpNext(fromOffsets: IndexSet(source.map { $0 + items.startIndex }), toOffset: destination + items.startIndex)
        }
        .onDelete { offsets in model.player.remove(Set(offsets.map { items[$0 + items.startIndex].id })) }
    }

    /// iOS has its own ticks for this. On a Mac the rows draw them.
    private var nativeSelection: Binding<Set<UUID>>? {
        #if os(iOS)
        Binding { router.queueSelection ?? [] } set: { if router.queueSelection != nil { router.queueSelection = $0 } }
        #else
        nil
        #endif
    }

    private func setEditing(_ isEditing: Bool) {
        withAnimation(Theme.Motion.settle) { router.queueSelection = isEditing ? [] : nil }
    }

    private func move(_ ids: Set<UUID>, to place: QueuePlace) {
        withAnimation(Theme.Motion.settle) { model.player.moveUpNext(ids, to: place) }
        untick()
    }

    private func remove(_ ids: Set<UUID>) {
        withAnimation(Theme.Motion.settle) { model.player.remove(ids) }
        untick()
    }

    private func untick() {
        if router.queueSelection != nil { router.queueSelection = [] }
    }

    private func header(_ title: Text) -> some View {
        title
            .font(Theme.Typeface.eyebrow)
            .textCase(.uppercase)
            .tracking(1.4)
            .opacity(0.6)
    }
}

/// What can be done with the songs that are ticked.
private struct QueueEditBar: View {
    let isEnabled: Bool
    let onMove: (QueuePlace) -> Void
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(QueuePlace.allCases, id: \.self) { place in
                button(Text(verbatim: place.moveTitle), symbol: place.moveSymbol) { onMove(place) }
            }
            button(Text("Remove"), symbol: "trash", action: onRemove)
        }
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.45)
        .padding(.horizontal, Theme.Space.small)
        .chrome(in: .capsule, isOnArtwork: true)
        .frame(maxWidth: 420)
        .padding(.horizontal, 28)
        .padding(.vertical, Theme.Space.small)
    }

    private func button(_ title: Text, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: Theme.Space.tight) {
                Image(systemName: symbol)
                    .font(.body.weight(.medium))
                    .frame(height: 20)
                title
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 52)
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle())
    }
}

private struct QueueRow: View {
    let item: QueueItem
    let isCurrent: Bool
    /// Whether the row is ticked, while songs are being chosen.
    var choice: Bool?
    let action: () -> Void

    var body: some View {
        Group {
            #if os(iOS)
            // The list handles the tap when it shows its ticks.
            if choice == nil { Button(action: action) { content } } else { content }
            #else
            Button(action: action) {
                HStack(spacing: Theme.Space.medium) {
                    if let choice {
                        Image(systemName: choice ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(choice ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.secondary))
                    }
                    content
                }
            }
            .accessibilityAddTraits(choice == true ? .isSelected : [])
            #endif
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
        .listRowSeparatorTint(.white.opacity(0.12))
    }

    private var content: some View {
        HStack(spacing: Theme.Space.medium) {
            ArtworkView(id: item.song.coverArt, size: .thumbnail, cornerRadius: 4)
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.song.title)
                    .font(.body)
                    .foregroundStyle(isCurrent ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.primary))
                    .lineLimit(1)
                Text(item.song.artist ?? "")
                    .font(.subheadline)
                    .opacity(0.6)
                    .lineLimit(1)
            }
            Spacer(minLength: Theme.Space.small)
            if let duration = item.song.duration {
                Text(verbatim: Formatting.duration(duration))
                    .font(Theme.Typeface.numeric)
                    .opacity(0.6)
            }
        }
        .contentShape(.rect)
    }
}
