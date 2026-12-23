#if os(iOS)
import BackwaterKit
import CarPlay
import UIKit

/// Songs in the car. A tap plays one. After the button in the corner, taps tick songs instead,
/// and the buttons above the list act on all that are ticked. Rows in CarPlay cannot be swiped or dragged.
@MainActor
final class CarPlaySongList<ID: Hashable> {
    struct Entry {
        let id: ID
        let song: Song
    }

    /// Something to do with the ticked songs.
    struct Command {
        let titles: [String]
        let symbol: String
        let run: @MainActor (Set<ID>) -> Void
    }

    var actions: [CarPlayAction] = []
    var commands: [Command] = []
    var sectionsBefore: [CPListSection] = []
    var sectionsAfter: [CPListSection] = []
    var header: String?
    var choosingTitle = String(localized: "Select")
    var showsArtwork = true
    var marksCurrentSong = true

    /// The template owns this object through its `userInfo`.
    private unowned let template: CPListTemplate
    private weak var controller: CarPlayController?
    private let read: @MainActor () -> [Entry]
    private let play: @MainActor (ID) -> Void
    private var ticked: Set<ID>?

    init(template: CPListTemplate, controller: CarPlayController, read: @escaping @MainActor () -> [Entry],
         play: @escaping @MainActor (ID) -> Void) {
        self.template = template
        self.controller = controller
        self.read = read
        self.play = play
        template.userInfo = self
    }

    func reload() {
        guard let controller else { return }
        let entries = read()
        ticked = entries.isEmpty ? nil : ticked?.intersection(entries.map(\.id))
        let isChoosing = ticked != nil
        let extra = controller.section(nil, controller.show(buttons(for: entries), above: template))
        let before = extra + (isChoosing ? [] : sectionsBefore)
        let after = isChoosing ? [] : sectionsAfter
        let others = (before + after).reduce(0) { $0 + $1.items.count }
        let rows = entries.prefix(max(1, CPListTemplate.maximumItemCount - others)).map { row($0, in: controller) }
        template.updateSections(before + controller.section(isChoosing ? nil : header, rows) + after)
        template.trailingNavigationBarButtons = entries.isEmpty ? [] : [
            CPBarButton(title: isChoosing ? String(localized: "Done") : choosingTitle) { [weak self] _ in self?.setChoosing(!isChoosing) },
        ]
    }

    private func setChoosing(_ isChoosing: Bool) {
        ticked = isChoosing ? [] : nil
        reload()
    }

    private func buttons(for entries: [Entry]) -> [CarPlayAction] {
        guard let ticked else { return actions }
        return commands.map { command in
            CarPlayAction(titles: command.titles, symbol: command.symbol, isEnabled: !ticked.isEmpty) { [weak self] in
                guard let self, let ticked = self.ticked, !ticked.isEmpty else { return }
                self.ticked = nil
                command.run(ticked)
                self.reload()
            }
        } + [CarPlayAction(titles: [String(localized: "Select all"), String(localized: "All")], symbol: "checklist") { [weak self] in
            guard let self else { return }
            let all = Set(self.read().map(\.id))
            self.ticked = self.ticked == all ? [] : all
            self.reload()
        }]
    }

    private func row(_ entry: Entry, in controller: CarPlayController) -> CPListItem {
        let item = CPListItem(text: entry.song.title, detailText: entry.song.artist)
        if showsArtwork { controller.loadImage(entry.song.coverArt, into: item) }
        if let ticked {
            item.setAccessoryImage(Self.tick(ticked.contains(entry.id)))
        } else {
            item.isPlaying = marksCurrentSong && controller.model.player.currentSong?.id == entry.song.id
            item.isEnabled = controller.model.isPlayable(entry.song)
        }
        item.handler = { [weak self, weak item] _, completion in
            self?.tapped(entry.id, item)
            completion()
        }
        return item
    }

    private func tapped(_ id: ID, _ item: CPListItem?) {
        guard let ticked else { return play(id) }
        let changed = ticked.symmetricDifference([id])
        self.ticked = changed
        item?.setAccessoryImage(Self.tick(changed.contains(id)))
        // The buttons only change when there is something to act on, or no longer.
        guard changed.isEmpty != ticked.isEmpty, let controller else { return }
        if !controller.show(buttons(for: read()), above: template).isEmpty { reload() }
    }

    private static func tick(_ isOn: Bool) -> UIImage? {
        let image = UIImage(systemName: isOn ? "checkmark.circle.fill" : "circle")
        return image?.withTintColor(isOn ? UIColor(Theme.accent.color(for: .dark)) : .systemGray, renderingMode: .alwaysOriginal)
    }
}
#endif
