import BackwaterKit
import Foundation

extension AppModel {
    public var otherServers: [ServerProfile] { servers.filter { $0.id != profile?.id } }

    // MARK: What is kept

    /// The server that was used last. Before build 48 there was only one, in a file of its own.
    func loadServers() async -> ServerProfile? {
        servers = await serverStore.load() ?? []
        let last = await profileStore.load() ?? servers.first
        if let last, !servers.contains(where: { $0.id == last.id }) { servers.append(last) }
        return last
    }

    private func saveServers() async {
        try? await serverStore.save(servers)
    }

    func credentials(of server: ServerProfile) -> SubsonicCredentials? {
        secrets.read(account: server.id.uuidString).flatMap { try? JSONDecoder().decode(SubsonicCredentials.self, from: $0) }
    }

    private static func headersKey(_ server: ServerProfile) -> String { server.id.uuidString + ".headers" }

    /// They open the gate of a server like a password, so they are kept like one.
    public func headers(of server: ServerProfile) -> [ServerHeader] {
        secrets.read(account: Self.headersKey(server)).flatMap { try? JSONDecoder().decode([ServerHeader].self, from: $0) } ?? []
    }

    private func keep(_ headers: [ServerHeader], for server: ServerProfile) {
        guard !headers.isEmpty, let data = try? JSONEncoder().encode(headers) else { return secrets.delete(account: Self.headersKey(server)) }
        secrets.write(data, account: Self.headersKey(server))
    }

    private func keep(_ credentials: SubsonicCredentials, for server: ServerProfile) {
        if let data = try? JSONEncoder().encode(credentials) { secrets.write(data, account: server.id.uuidString) }
    }

    // MARK: Moving between servers

    /// Everything on this device that belongs to one server: music, covers, queue and what was not sent yet.
    func open(_ folder: String?) async {
        self.folder = folder
        let place = place
        queueStore = JSONFileStore(url: place.queue)
        favoritesStore = JSONFileStore(url: place.favoriteDownloads)
        await downloads.open(place)
        await library.open(place)
        await artwork.open(cache: place.artworkCache, pinned: place.pinnedArtwork)
        favoriteDownloads = await favoritesStore.load() ?? FavoriteDownloads()
    }

    func enter(_ server: ServerProfile, credentials: SubsonicCredentials, at url: URL? = nil) async {
        guard let url = url ?? server.remoteURL ?? server.localURL else { return }
        await open(server.folder)
        ServerGate.set(headers(of: server), for: server.remoteURL)
        profile = server
        self.credentials = credentials
        await activate(url: url, credentials: credentials)
        if let snapshot = await queueStore.load() { player.restore(snapshot) }
        isChangingServer = false
        isReachable = true
        isSignInRefused = false
        phase = .ready
        startMonitoring()
        startSyncLoop()
        startRequestLoop()
    }

    /// Changes to another server that is signed in to. Each keeps its own music, queue and choices on this device.
    public func use(_ server: ServerProfile) async {
        guard phase == .ready, server.id != profile?.id, let credentials = credentials(of: server) else { return }
        await putAside()
        preferences.takeBack(for: server.id)
        try? await profileStore.save(server)
        await enter(server, credentials: credentials)
        Task { await catchUp() }
    }

    private func putAside() async {
        guard let profile else { return }
        phase = .launching
        isChangingServer = true
        let snapshot = player.snapshot
        leave()
        try? await queueStore.save(snapshot)
        await library.putAside()
        preferences.putAside(for: profile.id)
        disconnect()
    }

    /// Nothing of this server goes on: no music, no question and nothing that was offered.
    private func leave() {
        player.stop()
        shareTask?.cancel()
        hasQueueToShare = false
        queueElsewhere = nil
        hasAssistant = false
        songsAhead.removeAll()
        player.glance.clear()
        #if os(iOS)
        SiriAccess.forget()
        #endif
        library.cancelLoading()
    }

    private func disconnect() {
        // A check that is still running must not bring the old server back.
        probeTask?.cancel()
        probeGeneration += 1
        ServerGate.set([], for: profile?.remoteURL)
        library.client = nil
        client = nil
        credentials = nil
        profile = nil
        activeURL = nil
        serverInfo = nil
        artworkRevision += 1
        lastSyncFailed = false
        syncFailures = 0
        isSignInRefused = false
    }

    // MARK: Signing in and out

    /// Signs in to the first server, or to one more.
    public func signIn(remote: String, local: String, username: String, password: String, headers: [ServerHeader] = []) async throws {
        let name = username.trimmingCharacters(in: .whitespaces)
        var server = try newProfile(remote: remote, local: local, username: name)
        let isFirst = profile == nil
        if !isFirst, servers.contains(where: { $0.username == name && !Set($0.candidates).isDisjoint(with: server.candidates) }) {
            throw ServerFailure.alreadyThere
        }
        let credentials = SubsonicCredentials(username: name, password: password)
        let reached = try await reach(server, credentials: credentials, headers: headers)
        if isFirst {
            // Whoever had to sign in again finds the downloads where they were.
            server.folder = folder
            servers.removeAll { $0.folder == folder }
        } else if servers.contains(where: { $0.folder == nil }) {
            server.folder = "servers/\(server.id.uuidString)"
        }
        try await profileStore.save(server)
        keep(credentials, for: server)
        keep(headers, for: server)
        if !isFirst {
            await putAside()
            preferences.takeBack(for: server.id)
        }
        servers.append(server)
        await saveServers()
        preferences.forgetConversion()
        await enter(server, credentials: credentials, at: reached.url)
        serverInfo = reached.info
        Task { await syncAgain(.launch) }
    }

    private func newProfile(id: UUID = UUID(), remote: String, local: String, username: String) throws -> ServerProfile {
        func url(_ text: String, scheme: String) throws -> URL? {
            let text = text.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { return nil }
            guard let url = SubsonicClient.normalizedBaseURL(from: text.contains("://") ? text : scheme + text) else {
                throw SubsonicError.invalidServerURL
            }
            return url
        }
        let profile = try ServerProfile(id: id, remoteURL: url(remote, scheme: "https://"), localURL: url(local, scheme: "http://"), username: username)
        guard !profile.candidates.isEmpty else { throw SubsonicError.invalidServerURL }
        return profile
    }

    /// The first address that answers and accepts the credentials. When there is none, the headers in use stay as they were.
    private func reach(_ server: ServerProfile, credentials: SubsonicCredentials, headers: [ServerHeader]) async throws -> (url: URL, info: ServerInfo) {
        let before = ServerGate.headers(for: server.remoteURL)
        ServerGate.set(headers, for: server.remoteURL)
        var failure: Error = SubsonicError.invalidServerURL
        for candidate in server.candidates {
            do {
                let info = try await SubsonicClient(baseURL: candidate, credentials: credentials)
                    .ping(timeout: candidate == server.localURL && server.remoteURL != nil ? 4 : 15)
                return (candidate, info)
            } catch {
                failure = error
                if error as? SubsonicError == .wrongCredentials { break }
            }
        }
        ServerGate.set(before, for: server.remoteURL)
        throw failure
    }

    /// Forgets the server in use and what is kept of it here. With another one signed in to, that one is used next.
    public func signOut() async {
        await withdrawPushAddress()
        let next = otherServers.first { credentials(of: $0) != nil }
        if next != nil { phase = .launching }
        leave()
        preferences.dismissedQueue = nil
        preferences.downloadFavorites = false
        favoriteDownloads = FavoriteDownloads()
        await favoritesStore.delete()
        await removeAllDownloads()
        if let profile {
            secrets.delete(account: profile.id.uuidString)
            secrets.delete(account: Self.headersKey(profile))
            preferences.signedOutAccount = profile.id
            servers.removeAll { $0.id == profile.id }
        }
        await saveServers()
        await profileStore.delete()
        await queueStore.delete()
        await DiskCache(directory: place.apiCache).removeAll()
        await artwork.clearCache()
        await artwork.setURLProvider(nil)
        await library.reset(cache: DiskCache(directory: place.apiCache))
        await library.forgetPending()
        disconnect()
        preferences.offlineMode = false
        preferences.lastSync = nil
        preferences.forgetChoices()
        if folder != nil {
            let place = place
            await open(nil)
            for folder in [place.support, place.caches] { try? FileManager.default.removeItem(at: folder) }
        }
        guard let next, let credentials = credentials(of: next) else {
            phase = .signedOut
            return
        }
        preferences.takeBack(for: next.id)
        try? await profileStore.save(next)
        await enter(next, credentials: credentials)
        Task { await catchUp() }
    }

    /// Moves to a new address or password without signing out, so downloads stay. An empty password keeps the current one.
    public func updateAccount(remote: String, local: String, password: String, headers: [ServerHeader]? = nil) async throws {
        guard let profile, let credentials else { throw SubsonicError.wrongCredentials }
        var updated = try newProfile(id: profile.id, remote: remote, local: local, username: profile.username)
        updated.folder = profile.folder
        let headers = headers ?? self.headers(of: profile)
        let newCredentials = password.isEmpty ? credentials : SubsonicCredentials(username: profile.username, password: password)
        let reached = try await reach(updated, credentials: newCredentials, headers: headers)
        guard self.profile?.id == profile.id else { return }
        try await profileStore.save(updated)
        if !password.isEmpty { keep(newCredentials, for: updated) }
        keep(headers, for: updated)
        servers = servers.map { $0.id == updated.id ? updated : $0 }
        await saveServers()
        ServerGate.set([], for: profile.remoteURL)
        ServerGate.set(headers, for: updated.remoteURL)
        if updated.remoteURL != profile.remoteURL || updated.localURL != profile.localURL {
            favoriteDownloads.releaseAll()
            try? await favoritesStore.save(favoriteDownloads)
        }
        probeGeneration += 1
        self.profile = updated
        self.credentials = newCredentials
        serverInfo = reached.info
        preferences.forgetConversion()
        await activate(url: reached.url, credentials: newCredentials)
        isReachable = true
        isSignInRefused = false
        downloads.restart()
        Task { await syncAgain() }
    }
}

enum ServerFailure: LocalizedError {
    case alreadyThere

    var errorDescription: String? { String(localized: "You are already signed in to this server.") }
}
