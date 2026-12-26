import SwiftUI

/// Which end of a long page the button leads to: the one the finger is heading for.
struct EndFinder: Equatable {
    enum End {
        case top, bottom

        func move(_ scroll: inout ScrollPosition) {
            scroll.scrollTo(edge: self == .top ? .top : .bottom)
        }
    }

    private(set) var end: End?
    private var last: CGFloat = 0

    /// `offset` is how far the page is from its top, `rest` how much of it lies below the view.
    mutating func move(to offset: CGFloat, rest: CGFloat, view: CGFloat) {
        let isDown = offset > last, isUp = offset < last
        last = offset
        // A short page needs no help, and neither does the way back from its first screen.
        guard view > 0, offset + rest > view * 2, offset > view / 2 else {
            end = nil
            return
        }
        if rest < view / 2 || isUp {
            end = .top
        } else if isDown {
            end = .bottom
        }
    }
}

/// Where a page is.
struct PagePlace: Equatable {
    let offset: CGFloat
    let rest: CGFloat
    let view: CGFloat

    /// In steps, so that a scroll does not ask for a new picture with every frame.
    init(_ geometry: ScrollGeometry) {
        func step(_ value: CGFloat) -> CGFloat { (value / 16).rounded() * 16 }
        offset = step(geometry.contentOffset.y + geometry.contentInsets.top)
        // Already without the insets, so what the dock covers does not count as part of the view.
        view = geometry.containerSize.height
        rest = step(geometry.contentSize.height - geometry.contentOffset.y - geometry.contentInsets.top - view)
    }
}

extension EnvironmentValues {
    /// For pictures, where nobody scrolls.
    @Entry public var keepsEndButton: Bool = false
}

/// The way to the top or to the end of a long page in one tap. It comes with a scroll and leaves when the page has rested.
private struct EndButton: ViewModifier {
    @Binding var scroll: ScrollPosition
    let brake: ScrollBrake

    @State private var finder: EndFinder
    @State private var isAwake: Bool
    @Environment(\.keepsEndButton) private var stays
    @Environment(\.accessibilityVoiceOverEnabled) private var hasVoiceOver

    init(scroll: Binding<ScrollPosition>, brake: ScrollBrake) {
        _scroll = scroll
        self.brake = brake
        _finder = State(initialValue: EndFinder())
        _isAwake = State(initialValue: false)
    }

    private struct Rest: Equatable {
        let isMoving: Bool
        let end: EndFinder.End?
    }

    func body(content: Content) -> some View {
        let end = isAwake || stays ? finder.end : nil
        content
            .onScrollGeometryChange(for: PagePlace.self, of: PagePlace.init) { _, place in
                finder.move(to: place.offset, rest: place.rest, view: place.view)
            }
            .onScrollPhaseChange { _, phase in
                brake.isRunning = phase != .idle
                if brake.isRunning { isAwake = true }
            }
            .task(id: Rest(isMoving: brake.isRunning, end: finder.end)) {
                guard isAwake, !brake.isRunning, !hasVoiceOver else { return }
                try? await Task.sleep(for: .seconds(2.5))
                if !Task.isCancelled { isAwake = false }
            }
            .overlay(alignment: .bottom) {
                if let end {
                    Button {
                        brake.jump { end.move(&scroll) }
                    } label: {
                        Image(systemName: end == .top ? "arrow.up.to.line" : "arrow.down.to.line")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(Theme.ink)
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 50, height: 50)
                            .contentShape(.circle)
                    }
                    .buttonStyle(PressableStyle())
                    .chrome(in: .circle, isInteractive: true)
                    .accessibilityLabel(end == .top ? Text("Go to the top") : Text("Go to the end"))
                    .padding(.bottom, Theme.Space.medium)
                    .transition(.opacity)
                }
            }
            .animation(Theme.Motion.quick, value: end)
    }
}

extension View {
    /// Belongs right after `scrollPosition`, with the same position. Other jumps on the page use the same brake,
    /// and what is inside the page needs `scrollBrake`.
    func endButton(_ scroll: Binding<ScrollPosition>, brake: ScrollBrake) -> some View {
        modifier(EndButton(scroll: scroll, brake: brake))
    }
}
