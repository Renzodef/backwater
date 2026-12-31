import BackwaterKit
import SwiftUI

/// Opens a page, or ticks what it stands for while several are being chosen.
struct ChoiceButton<Label: View>: View {
    let id: String
    let action: () -> Void
    @ViewBuilder let label: Label

    @Environment(Selection.self) private var selection: Selection?

    var body: some View {
        let isChoosing = selection?.isChoosing(id) == true
        Button {
            if isChoosing { selection?.toggle(id) } else { action() }
        } label: {
            label
        }
        .accessibilityAddTraits(isChoosing && selection?.contains(id) == true ? .isSelected : [])
    }
}

struct Tick: View {
    let isOn: Bool

    var body: some View {
        Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
            .font(.title2)
            .symbolRenderingMode(.palette)
            .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(Theme.inkFaint), Theme.accent)
            .contentTransition(.symbolEffect(.replace))
            .accessibilityHidden(true)
    }
}

/// The same over a picture, which has to be readable on any cover.
private struct PictureTick: ViewModifier {
    let id: String
    let shape: AnyShape
    let alignment: Alignment

    @Environment(Selection.self) private var selection: Selection?

    func body(content: Content) -> some View {
        let isChoosing = selection?.isChoosing(id) == true
        let isOn = isChoosing && selection?.contains(id) == true
        content
            .overlay {
                shape.fill(.black.opacity(isOn ? 0.45 : 0)).allowsHitTesting(false)
            }
            .overlay(alignment: alignment) {
                if isChoosing {
                    Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                        .font(.title2.weight(isOn ? .regular : .medium))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Theme.accent)
                        .shadow(color: .black.opacity(isOn ? 0 : 0.6), radius: 3)
                        .padding(alignment == .center ? 0 : 5)
                        .transition(.opacity)
                        .accessibilityHidden(true)
                }
            }
            .animation(Theme.Motion.quick, value: isChoosing)
            .animation(Theme.Motion.quick, value: isOn)
    }
}

extension View {
    /// A tick over the picture of something while it can be chosen.
    func tick(_ id: String, in shape: some Shape, alignment: Alignment = .center) -> some View {
        modifier(PictureTick(id: id, shape: AnyShape(shape), alignment: alignment))
    }
}

/// Begins choosing from the list that something is in, with that already ticked. Nothing where a list has no ticks.
struct SelectMenuItem: View {
    let item: Selection.Items

    @Environment(Router.self) private var router
    @Environment(Selection.self) private var selection: Selection?

    private var isOffered: Bool {
        switch (selection?.items, item) {
        case (.albums, .albums), (.artists, .artists), (.songs, .songs): true
        default: false
        }
    }

    var body: some View {
        if let selection, isOffered, let id = item.ids.first {
            Button("Select", systemImage: "checkmark.circle") {
                withAnimation(Theme.Motion.settle) { router.select(in: selection, startingWith: id) }
            }
            Divider()
        }
    }
}

/// The way in without holding a finger on anything. The same button ends it.
struct SelectButton: View {
    let selection: Selection

    @Environment(Router.self) private var router

    var body: some View {
        Button(selection.isActive ? "Done" : "Select", systemImage: selection.isActive ? "checkmark.circle.fill" : "checkmark.circle") {
            withAnimation(Theme.Motion.settle) {
                if selection.isActive { router.endSelection() } else { router.select(in: selection) }
            }
        }
        .buttonStyle(IconButtonStyle(size: 44))
        .font(.title3)
        .foregroundStyle(selection.isActive ? Theme.accent : Theme.inkSoft)
        // VoiceOver takes the symbol for a tick.
        .accessibilityRemoveTraits(.isSelected)
        .disabled(selection.items.isEmpty)
    }
}
