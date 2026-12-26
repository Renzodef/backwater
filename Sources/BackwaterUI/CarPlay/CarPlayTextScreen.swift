#if os(iOS)
import BackwaterKit
import CarPlay
import UIKit

/// One large text at a time over the whole car screen.
///
/// An audio app cannot draw in the car. Of the screens it may use, only the one made for voice control has large text
/// and nothing else. That screen holds five texts and cannot be given others, so a new one goes on top when they are used up.
@MainActor
public final class CarPlayTextScreen {
    public struct Page {
        /// The first is shown, the others are what comes after it.
        public var cards: [TextDeck.Card]
        /// Blurred by CarPlay, so it can be small.
        public var background: UIImage?

        public init(cards: [TextDeck.Card], background: UIImage? = nil) {
            self.cards = cards
            self.background = background
        }
    }

    /// The driver left the screen.
    public var onClose: (@MainActor () -> Void)?

    private weak var controller: CarPlayController?
    /// Empty and below the others, so what shows between two of them is a short pause and not another screen.
    private var base: CPVoiceControlTemplate?
    private var top: CPVoiceControlTemplate?
    private var deck = TextDeck()
    private var wanted: Page?
    private var worker: Task<Void, Never>?
    private var isMoving = false
    private var lastChange: ContinuousClock.Instant?
    /// CarPlay ignores a change that comes less than half a second after the last one.
    private static let pause = Duration.milliseconds(540)

    public init(controller: CarPlayController) {
        self.controller = controller
    }

    public var isOpen: Bool { base != nil }

    /// Returns false where CarPlay has no such screen for this app.
    public func open(_ page: Page) async -> Bool {
        guard #available(iOS 26.4, *), let controller, base == nil else { return false }
        isMoving = true
        defer { isMoving = false }
        await controller.makeRoomAboveNowPlaying(for: 2)
        let base = screen([TextDeck.Card(id: "empty", text: " ")], background: page.background)
        guard await controller.tryPush(base) == .shown else { return false }
        self.base = base
        controller.textScreen = self
        show(page)
        return true
    }

    public func show(_ page: Page) {
        wanted = page
        guard worker == nil else { return }
        worker = Task { [weak self] in
            await self?.work()
            self?.worker = nil
        }
    }

    public func close() {
        guard let base else { return }
        let below = controller?.template(below: base)
        forget()
        Task { [controller] in
            if let below { await controller?.popNow(to: below, animated: true) }
        }
    }

    /// Something else appeared or went away. Also called when the car shows this app again.
    func screensChanged() {
        guard let base, !isMoving, let controller else { return }
        let screens = controller.interfaceController?.templates ?? []
        guard screens.contains(where: { $0 === top ?? base }) else {
            // Back leaves the empty screen, or an earlier one.
            let below = screens.contains { $0 === base } ? controller.template(below: base) : nil
            forget()
            Task { if let below { await controller.popNow(to: below, animated: true) } }
            onClose?()
            return
        }
        if let wanted { show(wanted) }
    }

    private func forget() {
        worker?.cancel()
        worker = nil
        base = nil
        top = nil
        wanted = nil
        deck.clear()
        if controller?.textScreen === self { controller?.textScreen = nil }
    }

    private func work() async {
        while !Task.isCancelled, let page = wanted, let base, let controller,
              controller.isOnScreen, controller.interfaceController?.topTemplate === top ?? base {
            if let lastChange, case let rest = Self.pause - (ContinuousClock.now - lastChange), rest > .zero {
                // The next text may come meanwhile, so look again afterwards.
                try? await Task.sleep(for: rest)
                continue
            }
            wanted = nil
            switch deck.show(page.cards) {
            case .stay:
                break
            case .turn(let id):
                top?.activateVoiceControlState(withIdentifier: id)
                lastChange = .now
            case .deal(let cards):
                await deal(cards, page.background, above: base, in: controller)
            }
        }
    }

    private func deal(_ cards: [TextDeck.Card], _ background: UIImage?, above base: CPVoiceControlTemplate, in controller: CarPlayController) async {
        isMoving = true
        defer { isMoving = false }
        if !controller.hasRoom {
            await controller.popNow(to: base, animated: false)
            top = nil
        }
        let next = screen(cards, background: background)
        let isShown = await controller.tryPush(next, animated: false) == .shown
        guard self.base === base else { return }
        if isShown {
            top = next
            lastChange = .now
        } else {
            deck.clear()
        }
    }

    private func screen(_ cards: [TextDeck.Card], background: UIImage?) -> CPVoiceControlTemplate {
        // CarPlay adds the back arrow. One set here would come next to it, not instead of it.
        CPVoiceControlTemplate(voiceControlStates: cards.map { card in
            if #available(iOS 27, *) {
                CPVoiceControlState(identifier: card.id, titleVariants: [card.text], image: nil, backgroundImage: background, repeats: false)
            } else {
                CPVoiceControlState(identifier: card.id, titleVariants: [card.text], image: nil, repeats: false)
            }
        })
    }
}
#endif
