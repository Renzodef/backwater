import BackwaterKit
import SwiftUI

/// What sits above the library. Order, filters and cover size have their own menu on the main screen.
public struct CustomizeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    public init() {}

    public var body: some View {
        @Bindable var preferences = model.preferences
        let offered = model.offeredRows
        NavigationStack {
            List {
                Section {
                    ForEach(preferences.home.rows.filter { offered.contains($0.row) }) { item in
                        Toggle(isOn: Binding { item.isShown } set: { preferences.home.setShown(item.row, $0) }) {
                            VStack(alignment: .leading, spacing: Theme.Space.hair) {
                                Text(item.row.title).foregroundStyle(Theme.ink)
                                Text(item.row.explanation).font(.subheadline).foregroundStyle(Theme.inkSoft)
                            }
                        }
                    }
                    .onMove(perform: offered.count == HomeRow.allCases.count ? { preferences.home.moveRows(from: $0, to: $1) } : nil)
                } header: {
                    Text("On top, before the library")
                } footer: {
                    if offered.count > 1 {
                        Text("Drag to change the order.")
                    } else {
                        Text("Your server does not keep a play history, so there is nothing to suggest from it.")
                    }
                }
                if !preferences.home.pins.isEmpty {
                    Section("Pinned") {
                        ForEach(preferences.home.pins) { pin in
                            HStack(spacing: Theme.Space.medium) {
                                ArtworkView(id: model.cover(of: pin), size: .thumbnail, cornerRadius: pin.kind == .playlist ? 10 : 4, isCircle: pin.kind == .artist)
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
