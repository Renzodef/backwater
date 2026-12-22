#if os(iOS)
import CarPlay
import Observation
import BackwaterKit
import CarPlayGuard
import UIKit

@MainActor
public final class CarPlayController: NSObject, CPNowPlayingTemplateObserver, CPInterfaceControllerDelegate {
    public typealias ButtonProvider = @MainActor (CarPlayController) -> [CPNowPlayingButton]

    public static var nowPlayingButtonProviders: [ButtonProvider] = []
    public static var disconnectHandlers: [@MainActor (CarPlayController) -> Void] = []

    public let model: AppModel
    public private(set) var interfaceController: CPInterfaceController?

    private var isConnected = false
    private var isNavigating = false
    private let home = CPListTemplate(title: String(localized: "Home"), sections: [])
    private let library = CPListTemplate(title: String(localized: "Library"), sections: [])
    private let playlists = CPListTemplate(title: String(localized: "Playlists"), sections: [])
    private lazy var search = CarPlaySearch(controller: self)

    public init(model: AppModel? = nil) {
        self.model = model ?? .shared
        super.init()
        home.tabImage = UIImage(systemName: "house")
        library.tabImage = UIImage(systemName: "square.stack")
        playlists.tabImage = UIImage(systemName: "music.note.list")
    }

    public func connect(_ interfaceController: CPInterfaceController) {
        self.interfaceController = interfaceController
        interfaceController.delegate = self
        isConnected = true
        model.isCarPlayConnected = true
        Task {
            await model.start()
            await model.syncIfDue(after: AppModel.syncAfterReturn)
        }
        let nowPlaying = CPNowPlayingTemplate.shared
        nowPlaying.add(self)
        nowPlaying.isUpNextButtonEnabled = true
        nowPlaying.isAlbumArtistButtonEnabled = true
        nowPlaying.upNextTitle = String(localized: "Up next")
        interfaceController.setRootTemplate(CPTabBarTemplate(templates: showsSearchTab ? tabs + [search.template] : tabs), animated: false, completion: nil)
        observe { [weak self] in self?.readLibrary() } onChange: { [weak self] in self?.reloadRoot() }
        observe { [weak self] in self?.readNowPlaying() } onChange: { [weak self] in self?.reloadNowPlayingButtons() }
        reloadRoot()
        reloadNowPlayingButtons()
    }

    public func disconnect() {
        isConnected = false
        model.isCarPlayConnected = false
        search.stop()
        Self.disconnectHandlers.forEach { $0(self) }
        CPNowPlayingTemplate.shared.remove(self)
        interfaceController = nil
    }

    public func observe(_ read: @escaping @MainActor () -> Void, onChange: @escaping @MainActor () -> Void) {
        withObservationTracking {
            read()
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.isConnected else { return }
                onChange()
                self.observe(read, onChange: onChange)
            }
        }
    }

    public func push(_ template: CPTemplate) {
        Task { await pushNow(template) }
    }

    @discardableResult
    func pushNow(_ template: CPTemplate) async -> Bool {
        guard let interfaceController, interfaceController.templates.count < 5 else { return false }
        return (try? await interfaceController.pushTemplate(template, animated: true)) ?? false
    }

    func popNow() async {
        _ = try? await interfaceController?.popTemplate(animated: true)
    }

    enum PushOutcome {
        case shown
        case failed
        case refused
    }

    /// Like `pushNow`, for templates that CarPlay may refuse for this kind of app.
    func tryPush(_ template: CPTemplate) async -> PushOutcome {
        guard let interfaceController, interfaceController.templates.count < 5 else { return .failed }
        return await withCheckedContinuation { continuation in
            if !BWPushTemplate(interfaceController, template, { continuation.resume(returning: $0 ? .shown : .failed) }) {
                continuation.resume(returning: .refused)
            }
        }
    }

    func tryPresent(_ template: CPTemplate) async -> Bool {
        guard let interfaceController else { return false }
        return await withCheckedContinuation { continuation in
            if !BWPresentTemplate(interfaceController, template, { continuation.resume(returning: $0) }) {
                continuation.resume(returning: false)
            }
        }
    }

    func dismissPresented() async {
        guard let interfaceController, interfaceController.presentedTemplate != nil else { return }
        _ = try? await interfaceController.dismissTemplate(animated: true)
    }

    func alert(_ message: String) async {
        let close = CPAlertAction(title: String(localized: "OK"), style: .cancel) { [weak self] _ in
            Task { await self?.dismissPresented() }
        }
        _ = await tryPresent(CPAlertTemplate(titleVariants: [message], actions: [close]))
    }

    public func templateDidDisappear(_ template: CPTemplate, animated: Bool) {
        search.disappeared(template)
    }

    private func navigate(_ completion: @escaping () -> Void, _ work: @escaping @MainActor () async -> Void) {
        guard !isNavigating else {
            completion()
            return
        }
        isNavigating = true
        Task {
            await work()
            isNavigating = false
            completion()
        }
    }

    public func showNowPlaying() {
        guard let interfaceController else { return }
        let nowPlaying = CPNowPlayingTemplate.shared
        guard interfaceController.topTemplate !== nowPlaying else { return }
        Task {
            if interfaceController.templates.contains(where: { $0 === nowPlaying }) {
                _ = try? await interfaceController.pop(to: nowPlaying, animated: true)
                return
            }
            if interfaceController.templates.count >= 4 {
                _ = try? await interfaceController.popToRootTemplate(animated: false)
            }
            _ = try? await interfaceController.pushTemplate(nowPlaying, animated: true)
        }
    }

    // MARK: Root lists

    private var tabs: [CPListTemplate] { [home, library, playlists] }
    private var showsSearchTab: Bool { CPTabBarTemplate.maximumTabCount > tabs.count }

    func reloadSearch() {
        reloadRoot()
    }

    private func readLibrary() {
        _ = model.phase
        _ = model.isOffline
        _ = model.library.recentlyPlayed
        _ = model.library.recentlyAdded
        _ = model.library.playlists
        _ = model.downloads.index.count
        _ = model.artworkRevision
    }

    private func reloadRoot() {
        guard model.phase == .ready else {
            let message = [String(localized: "Open Backwater on your iPhone to connect to your server.")]
            for template in tabs + [search.template] {
                template.emptyViewTitleVariants = message
                template.updateSections([])
            }
            return
        }
        let limit = max(4, CPListTemplate.maximumItemCount / 2)
        if model.isOffline {
            home.emptyViewTitleVariants = [String(localized: "Nothing downloaded")]
            home.updateSections(section(String(localized: "Downloads"), model.downloads.index.albums.prefix(limit * 2).map(albumItem)))
        } else {
            home.emptyViewTitleVariants = [String(localized: "Your library is empty")]
            home.updateSections(
                section(String(localized: "Jump back in"), model.library.recentlyPlayed.prefix(limit).map(albumItem))
                    + section(String(localized: "Recently added"), model.library.recentlyAdded.prefix(limit).map(albumItem))
            )
        }
        search.template.updateSections(section(nil, search.rows))
        library.updateSections([CPListSection(items: (showsSearchTab ? [] : search.rows) + [
            menuItem(String(localized: "Artists"), symbol: "music.microphone") { [weak self] in self?.showArtists() },
            menuItem(String(localized: "Albums"), symbol: "square.stack") { [weak self] in self?.showAlbums() },
            menuItem(String(localized: "Favorites"), symbol: "heart") { [weak self] in self?.showFavorites() },
            menuItem(String(localized: "Downloads"), symbol: "arrow.down.circle") { [weak self] in self?.showDownloads() },
        ])])
        let lists = model.isOffline ? Array(model.downloads.index.pinnedPlaylists.values).sorted { $0.name < $1.name } : model.library.playlists
        playlists.emptyViewTitleVariants = [String(localized: "No playlists")]
        playlists.updateSections(section(nil, lists.prefix(CPListTemplate.maximumItemCount).map(playlistItem)))
    }

    func section(_ title: String?, _ items: [CPListItem]) -> [CPListSection] {
        items.isEmpty ? [] : [CPListSection(items: items, header: title, sectionIndexTitle: nil)]
    }

    func menuItem(_ title: String, symbol: String, action: @escaping @MainActor () -> Void) -> CPListItem {
        let item = CPListItem(text: title, detailText: nil, image: UIImage(systemName: symbol))
        item.accessoryType = .disclosureIndicator
        item.handler = { _, completion in
            action()
            completion()
        }
        return item
    }

    // MARK: Items

    func albumItem(_ album: Album) -> CPListItem {
        let item = CPListItem(text: album.name, detailText: album.artist)
        item.accessoryType = .disclosureIndicator
        item.handler = { [weak self] _, completion in
            guard let self else { return completion() }
            self.navigate(completion) { await self.showAlbum(album) }
        }
        loadImage(album.coverArt, into: item)
        return item
    }

    func artistItem(_ artist: Artist) -> CPListItem {
        let item = CPListItem(text: artist.name, detailText: nil)
        item.accessoryType = .disclosureIndicator
        item.handler = { [weak self] _, completion in
            guard let self else { return completion() }
            self.navigate(completion) { await self.showArtist(artist) }
        }
        return item
    }

    private func playlistItem(_ playlist: Playlist) -> CPListItem {
        let count = playlist.songCount ?? 0
        let item = CPListItem(text: playlist.name, detailText: String(localized: "\(count) songs"))
        item.accessoryType = .disclosureIndicator
        item.handler = { [weak self] _, completion in
            guard let self else { return completion() }
            self.navigate(completion) { await self.showPlaylist(playlist) }
        }
        loadImage(playlist.coverArt, into: item)
        return item
    }

    func songItem(_ song: Song, in songs: [Song], showsArtwork: Bool) -> CPListItem {
        let item = CPListItem(text: song.title, detailText: song.artist)
        item.isPlaying = model.player.currentSong?.id == song.id
        item.isEnabled = model.isPlayable(song)
        item.handler = { [weak self] _, completion in
            self?.model.play(songs: songs, startAt: song)
            self?.showNowPlaying()
            completion()
        }
        if showsArtwork { loadImage(song.coverArt, into: item) }
        return item
    }

    private func loadImage(_ id: String?, into item: CPListItem) {
        guard let id else { return }
        if let cached = model.artwork.cached(id: id, size: .thumbnail) {
            item.setImage(UIImage(cgImage: cached.image))
            return
        }
        Task { [model] in
            guard let loaded = await model.artwork.artwork(id: id, size: .thumbnail) else { return }
            item.setImage(UIImage(cgImage: loaded.image))
        }
    }

    // MARK: Drill-down

    private func songList(title: String, songs: [Song], showsArtwork: Bool) -> CPListTemplate {
        let playable = model.playable(songs)
        let play = CPListItem(text: String(localized: "Play"), detailText: nil, image: UIImage(systemName: "play.fill"))
        play.handler = { [weak self] _, completion in
            self?.model.play(songs: playable)
            self?.showNowPlaying()
            completion()
        }
        let shuffle = CPListItem(text: String(localized: "Shuffle"), detailText: nil, image: UIImage(systemName: "shuffle"))
        shuffle.handler = { [weak self] _, completion in
            self?.model.play(songs: playable, shuffled: true)
            self?.showNowPlaying()
            completion()
        }
        let rows = songs.prefix(max(1, CPListTemplate.maximumItemCount - 2)).map { songItem($0, in: songs, showsArtwork: showsArtwork) }
        let template = CPListTemplate(title: title, sections: playable.isEmpty ? [] : [
            CPListSection(items: [play, shuffle]),
            CPListSection(items: rows),
        ])
        template.emptyViewTitleVariants = [String(localized: "Nothing to play here")]
        return template
    }

    private func showAlbum(_ album: Album) async {
        var songs = await model.library.songs(forAlbum: album)
        if songs.isEmpty { songs = model.downloads.index.songs(inAlbum: album.id) }
        await pushNow(songList(title: album.name, songs: songs, showsArtwork: false))
    }

    private func showPlaylist(_ playlist: Playlist) async {
        let songs = (try? await model.library.playlistDetail(id: playlist.id))?.songs ?? []
        await pushNow(songList(title: playlist.name, songs: songs, showsArtwork: true))
    }

    private func showArtist(_ artist: Artist) async {
        var albums = model.isOffline ? [] : (try? await model.library.artistDetail(id: artist.id))?.albums ?? []
        if albums.isEmpty { albums = model.visibleAlbums.filter { $0.artistId == artist.id } }
        let items = albums.sorted(by: SortChoice(key: .year, ascending: false)).prefix(CPListTemplate.maximumItemCount).map(albumItem)
        let template = CPListTemplate(title: artist.name, sections: section(nil, Array(items)))
        template.emptyViewTitleVariants = [String(localized: "No albums")]
        await pushNow(template)
    }

    private func indexed<Element>(_ elements: [Element], name: (Element) -> String, item: (Element) -> CPListItem) -> [CPListSection] {
        var sections: [(title: String, items: [CPListItem])] = []
        for element in elements.prefix(CPListTemplate.maximumItemCount) {
            let title = LibrarySort.sectionTitle(name(element))
            if sections.last?.title == title {
                sections[sections.count - 1].items.append(item(element))
            } else {
                sections.append((title, [item(element)]))
            }
        }
        return sections.prefix(CPListTemplate.maximumSectionCount).map {
            CPListSection(items: $0.items, header: $0.title, sectionIndexTitle: $0.title)
        }
    }

    private func showArtists() {
        let artists = model.visibleArtists.sorted(by: SortChoice(key: .name, ascending: true))
        let template = CPListTemplate(title: String(localized: "Artists"),
                                      sections: indexed(artists, name: { $0.sortName ?? $0.name }, item: artistItem))
        template.emptyViewTitleVariants = [String(localized: "No artists")]
        push(template)
    }

    private func showAlbums() {
        let albums = model.visibleAlbums.sorted(by: SortChoice(key: .title, ascending: true))
        let template = CPListTemplate(title: String(localized: "Albums"),
                                      sections: indexed(albums, name: { $0.sortName ?? $0.name }, item: albumItem))
        template.emptyViewTitleVariants = [String(localized: "No albums")]
        push(template)
    }

    private func showFavorites() {
        let limit = max(4, CPListTemplate.maximumItemCount / 2)
        let songs = model.playable(model.library.starred.songs)
        let shown = Array(songs.prefix(limit))
        let template = CPListTemplate(title: String(localized: "Favorites"), sections:
            section(String(localized: "Songs"), shown.map { songItem($0, in: songs, showsArtwork: true) })
                + section(String(localized: "Albums"), model.library.starred.albums.prefix(limit).map(albumItem)))
        template.emptyViewTitleVariants = [String(localized: "No favorites yet")]
        push(template)
    }

    private func showDownloads() {
        let albums = model.downloads.index.albums.sorted(by: SortChoice(key: .title, ascending: true))
        let template = CPListTemplate(title: String(localized: "Downloads"),
                                      sections: indexed(albums, name: { $0.sortName ?? $0.name }, item: albumItem))
        template.emptyViewTitleVariants = [String(localized: "Nothing downloaded")]
        push(template)
    }

    // MARK: Now playing

    private func readNowPlaying() {
        _ = model.player.currentSong?.id
        _ = model.player.lyricsState
        _ = model.library.starredSongs
    }

    public func reloadNowPlayingButtons() {
        let player = model.player
        var buttons: [CPNowPlayingButton] = [
            CPNowPlayingShuffleButton { [weak player] _ in player?.toggleShuffle() },
            CPNowPlayingRepeatButton { [weak player] _ in player?.cycleRepeat() },
        ]
        if let song = player.currentSong {
            let isStarred = model.library.starredSongs.contains(song.id)
            if let image = UIImage(systemName: isStarred ? "heart.fill" : "heart") {
                buttons.append(CPNowPlayingImageButton(image: image) { [weak self] _ in
                    self?.model.library.toggleStar(song: song)
                })
            }
        }
        for provider in Self.nowPlayingButtonProviders {
            buttons.append(contentsOf: provider(self))
        }
        CPNowPlayingTemplate.shared.updateNowPlayingButtons(Array(buttons.prefix(5)))
    }

    public nonisolated func nowPlayingTemplateUpNextButtonTapped(_ nowPlayingTemplate: CPNowPlayingTemplate) {
        Task { @MainActor in self.showUpNext() }
    }

    public nonisolated func nowPlayingTemplateAlbumArtistButtonTapped(_ nowPlayingTemplate: CPNowPlayingTemplate) {
        Task { @MainActor in
            guard let song = self.model.player.currentSong, let albumID = song.albumId else { return }
            await self.showAlbum(Album(id: albumID, name: song.album ?? "", artist: song.artist, artistId: song.artistId, coverArt: song.coverArt))
        }
    }

    private func showUpNext() {
        let player = model.player
        let items = player.queue.upNext.prefix(CPListTemplate.maximumItemCount).map { entry in
            let item = CPListItem(text: entry.song.title, detailText: entry.song.artist)
            item.handler = { [weak self] _, completion in
                player.jump(to: entry.id)
                if let interfaceController = self?.interfaceController {
                    Task { _ = try? await interfaceController.popTemplate(animated: true) }
                }
                completion()
            }
            loadImage(entry.song.coverArt, into: item)
            return item
        }
        let template = CPListTemplate(title: String(localized: "Up next"), sections: section(nil, Array(items)))
        template.emptyViewTitleVariants = [String(localized: "Nothing queued")]
        push(template)
    }
}

open class BackwaterCarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var controller: CarPlayController?

    public func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                         didConnect interfaceController: CPInterfaceController) {
        let controller = CarPlayController()
        controller.connect(interfaceController)
        self.controller = controller
    }

    public func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                         didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        controller?.disconnect()
        controller = nil
    }
}
#endif
