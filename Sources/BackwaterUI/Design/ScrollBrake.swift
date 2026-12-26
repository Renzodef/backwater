import SwiftUI

/// Stops a page before a jump. While a page still runs on from a swipe, iOS goes on moving it and the jump is lost.
/// SwiftUI has no way to stop it: a page that must not scroll for a moment runs on all the same.
@MainActor
@Observable
final class ScrollBrake {
    /// Whether a finger or its swipe moves the page.
    var isRunning = false {
        didSet { if isRunning { goal = nil } }
    }
    /// The stop the last jump led to, until the page moves on. Several stops may share a row, and the last ones never
    /// reach the top of the page, so the row on top does not say which one it was.
    private(set) var goal: Int?
    #if os(iOS)
    @ObservationIgnored fileprivate weak var page: UIScrollView?
    #endif

    func jump(to stop: Int? = nil, _ move: () -> Void) {
        #if os(iOS)
        // To where it is already, which ends the run of the page.
        if let page { page.setContentOffset(page.contentOffset, animated: false) }
        #endif
        move()
        goal = stop
    }

    func forgetGoal() {
        goal = nil
    }
}

extension View {
    /// Belongs on what is inside the scroll view, so that the brake finds the page around it.
    @ViewBuilder func scrollBrake(_ brake: ScrollBrake) -> some View {
        #if os(iOS)
        background { PageFinder(brake: brake).accessibilityHidden(true) }
        #else
        self
        #endif
    }
}

#if os(iOS)
private struct PageFinder: UIViewRepresentable {
    let brake: ScrollBrake

    final class Probe: UIView {
        var brake: ScrollBrake?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            var view = superview
            while let next = view, !(next is UIScrollView) { view = next.superview }
            brake?.page = view as? UIScrollView
        }
    }

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.isUserInteractionEnabled = false
        probe.brake = brake
        return probe
    }

    func updateUIView(_ probe: Probe, context: Context) {}
}
#endif
