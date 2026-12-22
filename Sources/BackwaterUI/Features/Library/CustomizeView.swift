import BackwaterKit
import SwiftUI

/// What the main screen shows, and in which order.
public struct CustomizeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    public init() {}

    public var body: some View {
        @Bindable var preferences = model.preferences
        NavigationStack {
            List {
                Section {
                    ForEach(preferences.home.rows) { item in
                        Toggle(isOn: Binding { item.isShown } set: { preferences.home.setShown(item.row, $0) }) {
                            VStack(alignment: .leading, spacing: Theme.Space.hair) {
                                Text(item.row.title).foregroundStyle(Theme.ink)
                                Text(item.row.explanation).font(.subheadline).foregroundStyle(Theme.inkSoft)
                            }
                        }
                    }
                    .onMove { preferences.home.moveRows(from: $0, to: $1) }
                } header: {
                    Text("On top, before the library")
                } footer: {
                    Text("Drag to change the order.")
                }
                Section("Library") {
                    Picker("Opens on", selection: Binding { preferences.home.opening } set: { preferences.home.setOpening($0) }) {
                        ForEach(LibraryKind.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Picker("Album order", selection: Binding { preferences.albumSort.key } set: {
                        preferences.albumSort = SortChoice(key: $0, ascending: $0.defaultAscending)
                    }) {
                        ForEach(AlbumSortKey.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Picker("Cover size", selection: $preferences.coverSize) {
                        ForEach(CoverSize.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                }
                Section("Parts of the library") {
                    ForEach(preferences.home.parts) { part in
                        Toggle(isOn: Binding { part.isShown } set: { preferences.home.setShown(part.kind, $0) }) {
                            Text(part.kind.title).foregroundStyle(Theme.ink)
                        }
                        .disabled(preferences.home.shownKinds == [part.kind])
                    }
                    .onMove { preferences.home.moveParts(from: $0, to: $1) }
                }
                if !preferences.home.pins.isEmpty {
                    Section("Pinned") {
                        ForEach(preferences.home.pins) { pin in
                            HStack(spacing: Theme.Space.medium) {
                                ArtworkView(id: pin.coverArt, size: .thumbnail, cornerRadius: pin.kind == .playlist ? 10 : 4, isCircle: pin.kind == .artist)
                                    .frame(width: 40, height: 40)
                                Text(verbatim: pin.name).foregroundStyle(Theme.ink).lineLimit(1)
                                #if os(macOS)
                                Spacer()
                                Button("Unpin", systemImage: "pin.slash") { preferences.home.toggle(pin) }
                                    .labelStyle(.iconOnly)
                                    .buttonStyle(.borderless)
                                #endif
                            }
                        }
                        .onMove { preferences.home.movePins(from: $0, to: $1) }
                        .onDelete { preferences.home.removePins(at: $0) }
                    }
                }
            }
            .navigationTitle("Customize")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            #if os(iOS)
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationBarTitleDisplayMode(.inline)
            .environment(\.editMode, .constant(.active))
            #endif
        }
        .tint(Theme.accent)
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 560)
        #endif
    }
}
