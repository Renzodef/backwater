#if os(iOS)
import BackwaterKit
import CarPlay
import UIKit

/// A button above a list.
struct CarPlayAction {
    /// The longest first. CarPlay takes the one that fits.
    let titles: [String]
    let symbol: String
    var isEnabled = true
    /// Shown in the app's color, for the part of the library that is open.
    var isSelected = false
    let run: @MainActor () -> Void
}

extension CarPlayController {
    /// Shows as many buttons above the list as CarPlay has room for, and returns rows for the others.
    func show(_ actions: [CarPlayAction], above template: CPListTemplate) -> [CPListItem] {
        let room = CPListTemplate.maximumHeaderGridButtonCount
        template.headerGridButtons = actions.prefix(room).map { action in
            let button = CPGridButton(titleVariants: action.titles, image: badge(for: action)) { _ in action.run() }
            button.isEnabled = action.isEnabled
            return button
        }
        return actions.dropFirst(room).map { action in
            let item = CPListItem(text: action.titles[0], detailText: nil, image: UIImage(systemName: action.symbol))
            item.isEnabled = action.isEnabled
            if action.isSelected { item.setAccessoryImage(UIImage(systemName: "checkmark")) }
            item.handler = { _, completion in
                action.run()
                completion()
            }
            return item
        }
    }

    /// A white symbol on a disc, which reads well on light and dark backgrounds.
    private func badge(for action: CarPlayAction) -> UIImage {
        let room = CPListTemplate.maximumGridButtonImageSize
        let side = max(44, min(room.width, room.height))
        let format = UIGraphicsImageRendererFormat()
        format.scale = max(1, interfaceController?.carTraitCollection.displayScale ?? 2)
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            (action.isSelected ? UIColor(Theme.accent.color(for: .light)) : .systemGray).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 0, y: 0, width: side, height: side))
            let configuration = UIImage.SymbolConfiguration(pointSize: side * 0.4, weight: .medium)
            guard let symbol = UIImage(systemName: action.symbol, withConfiguration: configuration)?
                .withTintColor(.white, renderingMode: .alwaysOriginal) else { return }
            symbol.draw(at: CGPoint(x: (side - symbol.size.width) / 2, y: (side - symbol.size.height) / 2))
        }
    }

    // MARK: Music

    /// What can be done with all songs of an album, an artist or a playlist.
    func playActions(from playlist: Playlist? = nil, _ songs: @escaping @MainActor () async -> [Song]) -> [CarPlayAction] {
        func play(shuffled: Bool) {
            Task {
                let songs = model.playable(await songs())
                guard !songs.isEmpty else { return await alert(String(localized: "Nothing to play here")) }
                model.play(songs: songs, shuffled: shuffled, from: playlist)
                showNowPlaying()
            }
        }
        return [
            CarPlayAction(titles: [String(localized: "Play")], symbol: "play.fill") { play(shuffled: false) },
            CarPlayAction(titles: [String(localized: "Shuffle")], symbol: "shuffle") { play(shuffled: true) },
        ] + QueuePlace.allCases.map { place in
            CarPlayAction(titles: [place.title, place.shortTitle], symbol: place.symbol) { [weak self] in
                Task { self?.enqueue(await songs(), place, from: playlist) }
            }
        }
    }

    func enqueue(_ songs: [Song], _ place: QueuePlace, from playlist: Playlist? = nil) {
        let startsNow = model.player.queue.isEmpty
        let isAdded = model.enqueue(songs, place, from: playlist)
        // The confirmation belongs in the car, not on the phone when it is unlocked later.
        let message = model.library.notice
        model.library.notice = nil
        if startsNow, isAdded { return showNowPlaying() }
        guard let message else { return }
        Task { await alert(message, closesAfter: .seconds(1.6)) }
    }

    /// Without `playsAll` a tap plays that song alone, not the ones after it.
    func songList(title: String, songs: [Song], playsAll: Bool = true, showsArtwork: Bool = true, header: String? = nil, playlist: Playlist? = nil,
                  before: [CPListSection] = [], actions: [CarPlayAction]) -> CPListTemplate {
        let template = CPListTemplate(title: title, sections: [])
        // A song can be in a playlist more than once, so its place in the list tells which one is meant.
        let list = CarPlaySongList(template: template, controller: self) {
            songs.enumerated().map { .init(id: $0.offset, song: $0.element) }
        } play: { [weak self] index in
            self?.model.play(songs: playsAll ? songs : [songs[index]], startAt: songs[index], from: playlist)
            self?.showNowPlaying()
        }
        list.header = header
        list.showsArtwork = showsArtwork
        list.sectionsBefore = { before }
        list.actions = actions
        list.commands = QueuePlace.allCases.map { place in
            .init(titles: [place.title, place.shortTitle], symbol: place.symbol) { [weak self] ticked in
                self?.enqueue(ticked.sorted().map { songs[$0] }, place, from: playlist)
            }
        }
        list.reload()
        template.emptyViewTitleVariants = [String(localized: "Nothing to play here")]
        return template
    }

    // MARK: Queue

    func showUpNext() {
        let player = model.player
        let template = CPListTemplate(title: String(localized: "Queue"), sections: [])
        template.emptyViewTitleVariants = [String(localized: "Nothing queued")]
        let list = CarPlaySongList(template: template, controller: self) {
            player.queue.upNext.map { .init(id: $0.id, song: $0.song) }
        } play: { [weak self] id in
            player.jump(to: id)
            Task { await self?.popNow() }
        }
        list.header = String(localized: "Up next")
        list.sectionsBefore = { [weak self] in
            guard let self, let song = player.currentSong else { return [] }
            let item = CPListItem(text: song.title, detailText: song.artist)
            item.isPlaying = true
            item.handler = { [weak self] _, completion in
                Task { await self?.popNow() }
                completion()
            }
            self.loadImage(song.coverArt, into: item)
            return self.section(String(localized: "Now playing"), [item])
        }
        list.choosingTitle = String(localized: "Edit")
        // The same song can be further down as well.
        list.marksCurrentSong = false
        list.commands = [.init(titles: [String(localized: "Remove")], symbol: "trash") { player.remove($0) }]
            + QueuePlace.allCases.map { place in
                .init(titles: [place.moveTitle], symbol: place.moveSymbol) { player.moveUpNext($0, to: place) }
            }
        list.reload()
        observe(while: { [weak list] in list != nil }) {
            _ = player.queue.upNext
            _ = player.currentSong?.id
        } onChange: { [weak list] in list?.reload() }
        push(template)
    }
}
#endif
