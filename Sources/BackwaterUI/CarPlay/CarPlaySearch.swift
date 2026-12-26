#if os(iOS)
import BackwaterKit
import CarPlay
import SwiftUI
import UIKit

/// Search in the car, behind one button: speak, or go on to the keyboard from there. Then a list of results opens.
@MainActor
final class CarPlaySearch: NSObject, CPSearchTemplateDelegate {
    private enum VoiceState: String {
        case permission
        case listening
        case searching

        var title: String {
            switch self {
            case .permission: String(localized: "No access to the microphone yet")
            case .listening: String(localized: "Say an artist, an album or a song")
            case .searching: String(localized: "Searching\u{2026}")
            }
        }

        var symbol: String {
            switch self {
            case .permission: "microphone.slash"
            case .listening: "waveform"
            case .searching: "magnifyingglass"
            }
        }
    }

    private final class RowAction {
        let run: (any CPSelectableListItem, @escaping () -> Void) -> Void
        init(_ run: @escaping (any CPSelectableListItem, @escaping () -> Void) -> Void) { self.run = run }
    }

    /// One voice search, from the tap to the results. It is over as soon as `flow` points elsewhere.
    private final class VoiceFlow {
        var screen: CPTemplate?
    }

    private unowned let controller: CarPlayController
    private let voice = VoiceSearch()
    private var flow: VoiceFlow?
    private var canType = true
    private var isOpeningKeyboard = false
    private var typed = ""
    private var typedResults = SearchResults()
    private var typing: Task<Void, Never>?

    init(controller: CarPlayController) {
        self.controller = controller
        super.init()
    }

    var button: CPBarButton? {
        guard let image = UIImage(systemName: "magnifyingglass") else { return nil }
        let button = CPBarButton(image: image) { [weak self] _ in self?.start() }
        button.accessibilityLabel = String(localized: "Search")
        return button
    }

    private func start() {
        guard #unavailable(iOS 26.4), canType else {
            Task { await listen() }
            return
        }
        // Here the voice screen has no room for a button, so ask first.
        let controller = controller
        func choice(_ title: String, _ run: @escaping @MainActor () async -> Void) -> CPAlertAction {
            CPAlertAction(title: title, style: .default) { _ in
                Task {
                    await controller.dismissPresented()
                    await run()
                }
            }
        }
        let sheet = CPActionSheetTemplate(title: String(localized: "Search"), message: nil, actions: [
            choice(String(localized: "Voice")) { [weak self] in await self?.listen() },
            choice(String(localized: "Keyboard")) { [weak self] in await self?.type() },
            CPAlertAction(title: String(localized: "Cancel"), style: .cancel) { _ in Task { await controller.dismissPresented() } },
        ])
        Task { if await !controller.tryPresent(sheet) { await listen() } }
    }

    /// The car went away: nothing should keep listening, and music must not start on the phone's speaker.
    func stop() {
        flow = nil
        voice.cancel(resumesPlayback: false)
        typing?.cancel()
    }

    func disappeared(_ template: CPTemplate) {
        guard let screen = flow?.screen, screen === template else { return }
        flow = nil
        voice.cancel()
        (template as? CPListTemplate)?.emptyViewTitleVariants = [VoiceSearch.Failure.nothingHeard.message]
    }

    // MARK: Voice

    private func listen() async {
        // The controller goes away when the car disconnects, so hold on to it while waiting.
        let controller = controller
        guard flow == nil, !voice.isListening else { return }
        let flow = VoiceFlow()
        self.flow = flow
        let asksPermission = VoiceSearch.needsPermission
        let screen = voiceScreen(asksPermission: asksPermission)
        flow.screen = screen
        var fallback: CPListTemplate?
        if await !controller.tryPresent(screen) {
            guard self.flow === flow else { return }
            // Some iOS versions keep the voice screen for other kinds of app. A plain list does the same job.
            let list = CPListTemplate(title: String(localized: "Voice search"), sections: [])
            list.emptyViewTitleVariants = [(asksPermission ? VoiceState.permission : .listening).title]
            if canType, let image = UIImage(systemName: "keyboard") {
                list.trailingNavigationBarButtons = [CPBarButton(image: image) { [weak self] _ in self?.typeInstead() }]
            }
            flow.screen = list
            fallback = list
            guard await controller.pushNow(list) else {
                if self.flow === flow { self.flow = nil }
                return
            }
        }
        func show(_ state: VoiceState) {
            if let fallback {
                fallback.emptyViewTitleVariants = [state.title]
            } else {
                screen.activateVoiceControlState(withIdentifier: state.rawValue)
            }
        }
        do {
            if asksPermission {
                guard await VoiceSearch.requestAccess() else { throw VoiceSearch.Failure.notAllowed }
                guard self.flow === flow else { return }
                show(.listening)
            }
            guard self.flow === flow else { return }
            let text = try await voice.listen(hints: controller.model.spokenHints, player: controller.model.player)
            guard self.flow === flow else { return }
            show(.searching)
            let results = await controller.model.search(text)
            guard self.flow === flow else { return }
            self.flow = nil
            if let fallback {
                fallback.emptyViewTitleVariants = [String(localized: "No results for \u{201C}\(text)\u{201D}")]
                fallback.updateSections(sections(for: results))
            } else {
                await controller.dismissPresented()
                await controller.pushNow(resultList(for: text, results))
            }
        } catch {
            guard self.flow === flow else { return }
            self.flow = nil
            if fallback != nil { await controller.popNow() } else { await controller.dismissPresented() }
            guard let failure = error as? VoiceSearch.Failure else { return }
            // Without the microphone, the one search button would otherwise lead nowhere.
            if failure == .notAllowed, canType { return await type() }
            // Messages in the car may state a problem, but not ask the driver to do something on the phone.
            await controller.alert(failure == .notAllowed ? String(localized: "Voice search has no access to the microphone.") : failure.message)
        }
    }

    private func voiceScreen(asksPermission: Bool) -> CPVoiceControlTemplate {
        let states: [VoiceState] = asksPermission ? [.permission, .listening, .searching] : [.listening, .searching]
        let screen = CPVoiceControlTemplate(voiceControlStates: states.map(state))
        if #available(iOS 26.4, *) {
            screen.trailingNavigationBarButtons = [CPBarButton(title: String(localized: "Cancel")) { [weak self] _ in
                self?.cancelListening()
            }]
        }
        return screen
    }

    private func cancelListening() {
        let controller = controller
        flow = nil
        voice.cancel()
        Task { await controller.dismissPresented() }
    }

    private func typeInstead() {
        let controller = controller
        let list = flow?.screen as? CPListTemplate
        flow = nil
        voice.cancel()
        Task {
            if list != nil { await controller.popNow() } else { await controller.dismissPresented() }
            await type()
        }
    }

    private func state(_ state: VoiceState) -> CPVoiceControlState {
        let configuration = UIImage.SymbolConfiguration(pointSize: 64, weight: .regular)
        let image = UIImage(systemName: state.symbol, withConfiguration: configuration)?
            .withTintColor(controller.accent, renderingMode: .alwaysOriginal)
        let screen = CPVoiceControlState(identifier: state.rawValue, titleVariants: [state.title], image: image, repeats: false)
        if #available(iOS 26.4, *), state != .searching, canType, let image = UIImage(systemName: "keyboard") {
            screen.actionButtons = [CPButton(image: image) { [weak self] _ in self?.typeInstead() }]
        }
        return screen
    }

    // MARK: Typing

    private func type() async {
        let controller = controller
        guard !isOpeningKeyboard else { return }
        isOpeningKeyboard = true
        defer { isOpeningKeyboard = false }
        let screen = CPSearchTemplate()
        screen.delegate = self
        typed = ""
        typedResults = SearchResults()
        guard await controller.tryPush(screen) == .refused else { return }
        canType = false
        await controller.alert(String(localized: "Typing is not available on this version of iOS. Use voice search."))
    }

    func searchTemplate(_ searchTemplate: CPSearchTemplate, updatedSearchText searchText: String,
                        completionHandler: @escaping ([CPListItem]) -> Void) {
        typing?.cancel()
        let text = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        typed = text
        guard !text.isEmpty else {
            typedResults = SearchResults()
            completionHandler([])
            return
        }
        let controller = controller
        typing = Task {
            try? await Task.sleep(for: .milliseconds(320))
            guard !Task.isCancelled else { return completionHandler([]) }
            let results = await controller.model.search(text)
            guard !Task.isCancelled else { return completionHandler([]) }
            typedResults = results
            completionHandler(sections(for: results).flatMap(\.items).compactMap { $0 as? CPListItem }.prefix(12).map { item in
                // The search screen reports selections to its delegate, not to the row.
                if let handler = item.handler { item.userInfo = RowAction(handler) }
                item.handler = nil
                return item
            })
        }
    }

    func searchTemplate(_ searchTemplate: CPSearchTemplate, selectedResult item: CPListItem, completionHandler: @escaping () -> Void) {
        guard let action = item.userInfo as? RowAction else { return completionHandler() }
        action.run(item, completionHandler)
    }

    func searchTemplateSearchButtonPressed(_ searchTemplate: CPSearchTemplate) {
        guard !typed.isEmpty else { return }
        let text = typed
        let controller = controller
        Task {
            await typing?.value
            await controller.pushNow(resultList(for: text, typedResults))
        }
    }

    // MARK: Results

    private func resultList(for text: String, _ results: SearchResults) -> CPListTemplate {
        let list = controller.songList(title: text, songs: results.songs, playsAll: false, header: String(localized: "Songs"),
                                       before: sections(for: results, includesSongs: false), actions: [])
        list.emptyViewTitleVariants = [String(localized: "No results for \u{201C}\(text)\u{201D}")]
        return list
    }

    private func sections(for results: SearchResults, includesSongs: Bool = true) -> [CPListSection] {
        let limit = CPListTemplate.maximumItemCount
        let artists = results.artists.prefix(min(3, limit))
        let albums = results.albums.prefix(min(5, limit - artists.count))
        let songs = includesSongs ? results.songs.prefix(limit - artists.count - albums.count) : []
        return controller.section(String(localized: "Artists"), artists.map { artist in
            let item = controller.artistItem(artist)
            item.setDetailText(String(localized: "Artist"))
            return item
        })
            + controller.section(String(localized: "Albums"), albums.map { controller.albumItem($0) })
            + controller.section(String(localized: "Songs"), songs.map(songItem))
    }

    private func songItem(_ song: Song) -> CPListItem {
        let item = CPListItem(text: song.title, detailText: song.artist)
        item.isEnabled = controller.model.isPlayable(song)
        item.handler = { [weak controller] _, completion in
            controller?.model.play(songs: [song])
            controller?.showNowPlaying()
            completion()
        }
        controller.loadImage(song.coverArt, into: item)
        return item
    }
}
#endif
