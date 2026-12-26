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

    private weak var scene: UIScene?
    /// A text over the whole screen, while there is one.
    weak var textScreen: CarPlayTextScreen?
    private var isConnected = false
    private var isNavigating = false
    private lazy var search = CarPlaySearch(controller: self)

    /// The library on one page, like on the phone.
    private let page = CPListTemplate(title: String(localized: "Library"), sections: [])
    private var kind = LibraryKind.albums
    private var isDownloadedOnly = false
    private var shown: PageInput?
    private var listing: Task<Void, Never>?
    private var pageImages: Task<Void, Never>?
    /// In the size of the car's lists.
    private let covers = NSCache<NSString, UIImage>()

    public init(model: AppModel? = nil) {
        self.model = model ?? .shared
        super.init()
    }

    public func connect(_ interfaceController: CPInterfaceController, scene: UIScene? = nil) {
        self.interfaceController = interfaceController
        self.scene = scene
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
        nowPlaying.upNextTitle = String(localized: "Queue")
        kind = model.preferences.libraryKind
        interfaceController.setRootTemplate(page, animated: false, completion: nil)
        observe { [weak self] in self?.readLibrary() } onChange: { [weak self] in self?.reloadPage() }
        observe { [weak self] in self?.readNowPlaying() } onChange: { [weak self] in self?.reloadNowPlayingButtons() }
        reloadPage()
        reloadNowPlayingButtons()
    }

    public func disconnect() {
        isConnected = false
        model.isCarPlayConnected = false
        search.stop()
        listing?.cancel()
        pageImages?.cancel()
        Self.disconnectHandlers.forEach { $0(self) }
        CPNowPlayingTemplate.shared.remove(self)
        interfaceController = nil
    }

    public func observe(while isNeeded: @escaping @MainActor () -> Bool = { true }, _ read: @escaping @MainActor () -> Void,
                        onChange: @escaping @MainActor () -> Void) {
        withObservationTracking {
            read()
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.isConnected, isNeeded() else { return }
                onChange()
                self.observe(while: isNeeded, read, onChange: onChange)
            }
        }
    }

    public func push(_ template: CPTemplate) {
        Task { await pushNow(template) }
    }

    /// False while the car shows its dashboard or another app.
    var isOnScreen: Bool {
        guard let scene else { return true }
        return scene.activationState == .foregroundActive || scene.activationState == .foregroundInactive
    }

    func sceneBecameActive() {
        textScreen?.screensChanged()
    }

    /// CarPlay allows five screens on top of each other.
    var hasRoom: Bool { (interfaceController?.templates.count ?? 5) < 5 }

    @discardableResult
    func pushNow(_ template: CPTemplate) async -> Bool {
        guard let interfaceController, interfaceController.templates.count < 5 else { return false }
        return (try? await interfaceController.pushTemplate(template, animated: true)) ?? false
    }

    func popNow() async {
        _ = try? await interfaceController?.popTemplate(animated: true)
    }

    func popNow(to template: CPTemplate, animated: Bool) async {
        guard let interfaceController, interfaceController.topTemplate !== template,
              interfaceController.templates.contains(where: { $0 === template }) else { return }
        _ = try? await interfaceController.pop(to: template, animated: animated)
    }

    func template(below template: CPTemplate) -> CPTemplate? {
        guard let templates = interfaceController?.templates, let index = templates.firstIndex(where: { $0 === template }), index > 0 else { return nil }
        return templates[index - 1]
    }

    /// Closes what is below the Now Playing screen when there would be no room for `count` more screens.
    func makeRoomAboveNowPlaying(for count: Int) async {
        guard let interfaceController, interfaceController.templates.count + count > 5 else { return }
        _ = try? await interfaceController.popToRootTemplate(animated: false)
        _ = try? await interfaceController.pushTemplate(CPNowPlayingTemplate.shared, animated: false)
    }

    enum PushOutcome {
        case shown
        case failed
        case refused
    }

    /// Like `pushNow`, for templates that CarPlay may refuse for this kind of app.
    func tryPush(_ template: CPTemplate, animated: Bool = true) async -> PushOutcome {
        guard let interfaceController, interfaceController.templates.count < 5 else { return .failed }
        return await withCheckedContinuation { continuation in
            if !BWPushTemplate(interfaceController, template, animated, { continuation.resume(returning: $0 ? .shown : .failed) }) {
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

    func alert(_ message: String, closesAfter delay: Duration? = nil) async {
        let close = CPAlertAction(title: String(localized: "OK"), style: .cancel) { [weak self] _ in
            Task { await self?.dismissPresented() }
        }
        let alert = CPAlertTemplate(titleVariants: [message], actions: [close])
        guard await tryPresent(alert), let delay else { return }
        try? await Task.sleep(for: delay)
        if interfaceController?.presentedTemplate === alert { await dismissPresented() }
    }

    public func templateDidDisappear(_ template: CPTemplate, animated: Bool) {
        search.disappeared(template)
        textScreen?.screensChanged()
    }

    public func templateDidAppear(_ template: CPTemplate, animated: Bool) {
        textScreen?.screensChanged()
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

    // MARK: The page

    private struct PageInput: Equatable {
        var listing: ListingInput
        var artworkRevision: Int
        /// In words, because it is on the button.
        var order: String?
    }

    /// Everything the page can show, whatever it shows now.
    private func readLibrary() {
        _ = readPage()
        for kind in LibraryKind.allCases {
            _ = model.listingInput(kind: kind, filters: [])
            _ = model.listingInput(kind: kind, filters: [.downloaded])
        }
        _ = model.downloads.index.count
    }

    private func readPage() -> PageInput? {
        guard model.phase == .ready else { return nil }
        return PageInput(listing: model.listingInput(kind: kind, filters: isDownloadedOnly && !model.isOffline ? [.downloaded] : []),
                         artworkRevision: model.artworkRevision, order: orderName)
    }

    func reloadPage() {
        listing?.cancel()
        guard let wanted = readPage() else {
            shown = nil
            pageImages?.cancel()
            page.emptyViewTitleVariants = [model.phase == .launching ? String(localized: "Loading…") : String(localized: "Not connected to a server")]
            page.headerGridButtons = nil
            page.trailingNavigationBarButtons = []
            page.updateSections([])
            return
        }
        // Hearts, downloads and syncs change a lot that is not on the page.
        guard shown != wanted else { return }
        if shown?.artworkRevision != wanted.artworkRevision { covers.removeAllObjects() }
        listing = Task {
            let listing = await Task.detached(priority: .userInitiated) { Listing(wanted.listing) }.value
            guard !Task.isCancelled else { return }
            shown = wanted
            show(listing, wanted)
        }
    }

    private func show(_ listing: Listing, _ input: PageInput) {
        pageImages?.cancel()
        var sections = section(nil, show(pageActions, above: page))
        var images: [(id: String, item: CPListItem)] = []
        let room = CPListTemplate.maximumItemCount - sections.reduce(0) { $0 + $1.items.count }
        for part in listing.sections(atMost: max(1, CPListTemplate.maximumSectionCount - sections.count), items: room) {
            let items = part.rows.compactMap { row -> CPListItem? in
                guard let (item, cover) = pageItem(row) else { return nil }
                if let cover {
                    if let image = covers.object(forKey: cover as NSString) { item.setImage(image) } else { images.append((cover, item)) }
                }
                return item
            }
            sections.append(CPListSection(items: items, header: part.title?.string, sectionIndexTitle: part.title?.letter))
        }
        let isAboutDownloads = isDownloadedOnly || model.isOffline
        page.emptyViewTitleVariants = [isAboutDownloads ? String(localized: "Nothing downloaded") : String(localized: "Your library is empty")]
        page.updateSections(sections)
        page.trailingNavigationBarButtons = [search.button, orderButton(input.order)].compactMap { $0 }
        // From the top down and one after the other. The page can be long, and what is opened from it should not have to wait.
        pageImages = Task {
            for (id, item) in images {
                guard !Task.isCancelled else { return }
                if let image = await image(id) { item.setImage(image) }
            }
        }
    }

    private func pageItem(_ row: LibraryRow) -> (item: CPListItem, cover: String?)? {
        switch row.content {
        case .album(let album): (albumItem(album, loadsImage: false), album.coverArt)
        case .artist(let artist): (artistItem(artist, loadsImage: false), model.library.cover(of: artist))
        case .playlist(let playlist): (playlistItem(playlist), playlist.coverArt)
        case .heading, .covers: nil
        }
    }

    private var pageActions: [CarPlayAction] {
        LibraryKind.allCases.map { kind in
            CarPlayAction(titles: [kind.name], symbol: kind.symbol, isSelected: kind == self.kind) { [weak self] in
                self?.kind = kind
                self?.reloadPage()
            }
        }
    }

    // MARK: The order

    /// Like the line under the title on the phone.
    private var orderName: String? {
        guard !isDownloadedOnly || model.isOffline else { return String(localized: LibraryFilter.downloaded.name) }
        guard let order = model.orderTitle(for: kind).map({ String(localized: $0) }), let first = order.first else { return nil }
        return first.uppercased() + order.dropFirst()
    }

    private var canShowDownloadedOnly: Bool { !model.isOffline && (isDownloadedOnly || model.downloads.index.count > 0) }

    private func orderButton(_ name: String?) -> CPBarButton? {
        guard name != nil || canShowDownloadedOnly else { return nil }
        return CPBarButton(title: name ?? String(localized: "Order")) { [weak self] _ in self?.showOrder() }
    }

    /// The same choices as on the phone, and the same settings: what is chosen here is also the order there.
    private func showOrder() {
        let preferences = model.preferences
        let choices = switch kind {
        case .albums:
            orderSections(AlbumSortKey.allCases.filter { !$0.needsHistory || model.usesPlayHistory || $0 == preferences.albumSort.key },
                          \.albumSort, name: \.title, startsAscending: \.defaultAscending)
        case .artists:
            orderSections(ArtistSortKey.allCases, \.artistSort, name: \.title, startsAscending: \.defaultAscending)
        case .playlists:
            model.canOrderPlaylists ? orderSections(PlaylistSortKey.allCases, \.playlistSort, name: \.title, startsAscending: \.defaultAscending) : []
        }
        let filter = canShowDownloadedOnly ? [choice(String(localized: LibraryFilter.downloaded.name), isOn: isDownloadedOnly) { [weak self] in
            self?.isDownloadedOnly.toggle()
            self?.reloadPage()
        }] : []
        push(CPListTemplate(title: String(localized: "Order"), sections: choices + section(String(localized: "Show only"), filter)))
    }

    private func orderSections<Key: Hashable & Codable & Sendable>(
        _ keys: [Key], _ setting: ReferenceWritableKeyPath<Preferences, SortChoice<Key>>, name: (Key) -> LocalizedStringResource,
        startsAscending: @escaping (Key) -> Bool
    ) -> [CPListSection] {
        let preferences = model.preferences
        let current = preferences[keyPath: setting]
        return section(nil, keys.map { key in
            choice(String(localized: name(key)), isOn: key == current.key) {
                guard key != preferences[keyPath: setting].key else { return }
                preferences[keyPath: setting] = SortChoice(key: key, ascending: startsAscending(key))
            }
        }) + section(nil, [true, false].map { isAscending in
            choice(isAscending ? String(localized: "Ascending") : String(localized: "Descending"), isOn: isAscending == current.ascending) {
                preferences[keyPath: setting].ascending = isAscending
            }
        })
    }

    /// A tap chooses and goes back to the library.
    private func choice(_ title: String, isOn: Bool, _ choose: @escaping @MainActor () -> Void) -> CPListItem {
        let mark = isOn ? UIImage(systemName: "checkmark")?.withTintColor(accent, renderingMode: .alwaysOriginal) : nil
        let item = CPListItem(text: title, detailText: nil, image: nil, accessoryImage: mark, accessoryType: .none)
        item.handler = { [weak self] _, completion in
            choose()
            completion()
            Task { await self?.popNow() }
        }
        return item
    }

    var accent: UIColor {
        UIColor(Theme.accent.color(for: interfaceController?.carTraitCollection.userInterfaceStyle == .light ? .light : .dark))
    }

    func section(_ title: String?, _ items: [CPListItem]) -> [CPListSection] {
        items.isEmpty ? [] : [CPListSection(items: items, header: title, sectionIndexTitle: nil)]
    }

    // MARK: Items

    func albumItem(_ album: Album, loadsImage: Bool = true) -> CPListItem {
        let item = CPListItem(text: album.name, detailText: album.artist)
        item.accessoryType = .disclosureIndicator
        item.handler = { [weak self] _, completion in
            guard let self else { return completion() }
            self.navigate(completion) { await self.showAlbum(album) }
        }
        if loadsImage { loadImage(album.coverArt, into: item) }
        return item
    }

    func artistItem(_ artist: Artist, loadsImage: Bool = true) -> CPListItem {
        let item = CPListItem(text: artist.name, detailText: nil)
        item.accessoryType = .disclosureIndicator
        item.handler = { [weak self] _, completion in
            guard let self else { return completion() }
            self.navigate(completion) { await self.showArtist(artist) }
        }
        if loadsImage { loadImage(model.library.cover(of: artist), into: item) }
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
        return item
    }

    func loadImage(_ id: String?, into item: CPListItem) {
        guard let id else { return }
        if let image = covers.object(forKey: id as NSString) { return item.setImage(image) }
        Task { if let image = await image(id) { item.setImage(image) } }
    }

    private func image(_ id: String) async -> UIImage? {
        guard let loaded = await model.artwork.artwork(id: id, size: .thumbnail) else { return nil }
        let image = fitted(loaded.image)
        covers.setObject(image, forKey: id as NSString)
        return image
    }

    /// No larger than the car shows it, because the page keeps hundreds of them.
    private func fitted(_ image: CGImage) -> UIImage {
        let scale = max(1, interfaceController?.carTraitCollection.displayScale ?? 2)
        let room = CPListItem.maximumImageSize
        let shrink = min(room.width * scale / CGFloat(image.width), room.height * scale / CGFloat(image.height))
        guard shrink > 0, shrink < 1 else { return UIImage(cgImage: image) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        let size = CGSize(width: CGFloat(image.width) * shrink / scale, height: CGFloat(image.height) * shrink / scale)
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIImage(cgImage: image).draw(in: CGRect(origin: .zero, size: size))
        }
    }

    // MARK: Drill-down

    private func showAlbum(_ album: Album) async {
        let songs = await model.songs(of: album)
        await pushNow(songList(title: album.name, songs: songs, showsArtwork: false, actions: songs.isEmpty ? [] : playActions { songs }))
    }

    private func showPlaylist(_ playlist: Playlist) async {
        let songs = model.sorted((try? await model.library.playlistDetail(id: playlist.id))?.songs ?? [], in: playlist)
        await pushNow(songList(title: playlist.name, songs: songs, playlist: playlist,
                               actions: songs.isEmpty ? [] : playActions(from: playlist) { songs }))
    }

    private func showArtist(_ artist: Artist) async {
        var albums = model.isOffline ? [] : (try? await model.library.artistDetail(id: artist.id))?.albums ?? []
        if albums.isEmpty { albums = model.visibleAlbums.filter { $0.artistId == artist.id } }
        let items = albums.sorted(by: SortChoice(key: .year, ascending: false)).prefix(CPListTemplate.maximumItemCount).map { albumItem($0) }
        let template = CPListTemplate(title: artist.name, sections: [])
        let actions = items.isEmpty ? [] : playActions { [model] in await model.songs(of: artist) }
        template.updateSections(section(nil, show(actions, above: template) + items))
        template.emptyViewTitleVariants = [String(localized: "No albums")]
        await pushNow(template)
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
}

open class BackwaterCarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var controller: CarPlayController?

    public func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                         didConnect interfaceController: CPInterfaceController) {
        let controller = CarPlayController()
        controller.connect(interfaceController, scene: templateApplicationScene)
        self.controller = controller
    }

    public func sceneDidBecomeActive(_ scene: UIScene) {
        controller?.sceneBecameActive()
    }

    public func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                         didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        controller?.disconnect()
        controller = nil
    }
}
#endif
