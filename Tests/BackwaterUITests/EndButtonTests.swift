import AppKit
import SwiftUI
import Testing
@testable import BackwaterUI

/// Where the button leads on a real page, drawn in a window that never comes to the screen.
@MainActor
@Suite struct EndButtonTests {
    @MainActor @Observable
    final class Remote {
        var end: EndFinder.End?
    }

    private struct LongPage: View {
        let remote: Remote
        @State private var scroll: ScrollPosition
        @State private var brake: ScrollBrake

        init(remote: Remote) {
            self.remote = remote
            _scroll = State(initialValue: ScrollPosition(idType: String.self))
            _brake = State(initialValue: ScrollBrake())
        }

        var body: some View {
            ScrollView {
                LazyVStack(spacing: 0) {
                    // Rows of different heights, so that a lazy list has to guess how long it is.
                    ForEach(0..<900) { Text(verbatim: "Song \($0)").frame(height: $0 % 7 == 0 ? 90 : 44) }
                }
                .padding(.bottom, Theme.Space.section)
                .scrollBrake(brake)
            }
            .scrollPosition($scroll)
            .endButton($scroll, brake: brake)
            .onChange(of: remote.end) { _, end in
                guard let end else { return }
                brake.jump { end.move(&scroll) }
            }
        }
    }

    private func scrollView(in view: NSView) -> NSScrollView? {
        view as? NSScrollView ?? view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }

    @Test func leadsToBothEndsOfALongPage() async throws {
        let remote = Remote()
        let host = NSHostingView(rootView: LongPage(remote: remote))
        host.frame = CGRect(x: 0, y: 0, width: 393, height: 800)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer {
            window.contentView = nil
            window.close()
        }
        func settle(_ what: String, until isTrue: () -> Bool) async throws {
            for _ in 0..<80 {
                host.layoutSubtreeIfNeeded()
                if isTrue() { return }
                try await Task.sleep(for: .milliseconds(50))
            }
            Issue.record(Comment(rawValue: what))
        }

        try await settle("There is a page") { (scrollView(in: host)?.documentView?.frame.height ?? 0) > 20_000 }
        let page = try #require(scrollView(in: host))
        page.contentView.scroll(to: NSPoint(x: 0, y: 1500))
        page.reflectScrolledClipView(page.contentView)
        try await settle("The page has moved") { page.contentView.bounds.minY > 1400 }

        remote.end = .bottom
        try await settle("The page is at its end") {
            page.contentView.bounds.minY > 20_000 && page.contentView.bounds.maxY >= (page.documentView?.frame.maxY ?? .infinity) - 1
        }
        remote.end = .top
        try await settle("The page is back at its top") { page.contentView.bounds.minY < 1 }

        // The same way once more, after the page was moved by hand.
        page.contentView.scroll(to: NSPoint(x: 0, y: 1500))
        page.reflectScrolledClipView(page.contentView)
        try await settle("The page has moved again") { page.contentView.bounds.minY > 1400 }
        remote.end = nil
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        remote.end = .top
        try await settle("The page is at its top again") { page.contentView.bounds.minY < 1 }
    }

    /// The numbers of an iPhone, where the size of the container leaves out what the clock and the dock cover.
    @Test(arguments: [(CGFloat(-62), 0, 2664, nil), (1200, 1262, 1402, .bottom), (2602, 2664, 0, .top)] as [(CGFloat, CGFloat, CGFloat, EndFinder.End?)])
    func knowsWhereAPageUnderTheDockEnds(y: CGFloat, offset: CGFloat, rest: CGFloat, end: EndFinder.End?) {
        let place = PagePlace(ScrollGeometry(contentOffset: CGPoint(x: 0, y: y), contentSize: CGSize(width: 402, height: 3378),
                                             contentInsets: EdgeInsets(top: 62, leading: 0, bottom: 98, trailing: 0),
                                             containerSize: CGSize(width: 402, height: 714)))
        #expect(abs(place.offset - offset) <= 8 && abs(place.rest - rest) <= 8)
        var finder = EndFinder()
        finder.move(to: place.offset, rest: place.rest, view: place.view)
        #expect(finder.end == end)
    }

    @Test func remembersTheStopOfAJumpUntilThePageMovesOn() {
        let brake = ScrollBrake()
        var moves = 0
        brake.isRunning = true
        brake.jump(to: 7) { moves += 1 }
        brake.isRunning = false
        #expect(brake.goal == 7 && moves == 1)
        brake.isRunning = true
        #expect(brake.goal == nil, "A finger moves the page")

        brake.jump(to: 3) { moves += 1 }
        brake.jump { moves += 1 }
        #expect(brake.goal == nil && moves == 3, "To the top or to the end")
    }
}
