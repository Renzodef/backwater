import AppIntents
import BackwaterKit
import BackwaterUI

/// An artist, an album, a playlist or a song that Siri and Shortcuts can name.
struct MusicEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Music")
    static let defaultQuery = MusicQuery()

    let id: String
    let name: String
    let detail: String

    init(_ music: NamedMusic) {
        id = music.reference.description
        name = music.name
        detail = music.detail
    }

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)", subtitle: "\(detail)") }

    var reference: MusicReference {
        get throws {
            guard let reference = MusicReference(id) else { throw MusicActionError.nothingThere }
            return reference
        }
    }
}

struct MusicQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [MusicEntity] {
        await AppModel.shared.music(identifiers.compactMap { MusicReference($0) }).map { MusicEntity($0) }
    }

    func entities(matching string: String) async throws -> [MusicEntity] {
        await AppModel.shared.music(matching: string).map { MusicEntity($0) }
    }

    func suggestedEntities() async throws -> [MusicEntity] {
        await AppModel.shared.suggestedMusic().map { MusicEntity($0) }
    }
}

/// Playlists only, so nothing else can be chosen to add songs to.
struct PlaylistEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Playlist")
    static let defaultQuery = PlaylistQuery()

    let id: String
    let name: String

    init(_ music: NamedMusic) {
        id = music.reference.description
        name = music.name
    }

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct PlaylistQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [PlaylistEntity] {
        await AppModel.shared.playlists().map { PlaylistEntity($0) }.filter { identifiers.contains($0.id) }
    }

    func entities(matching string: String) async throws -> [PlaylistEntity] {
        await AppModel.shared.playlists(matching: string).map { PlaylistEntity($0) }
    }

    func suggestedEntities() async throws -> [PlaylistEntity] {
        await AppModel.shared.playlists().map { PlaylistEntity($0) }
    }
}

enum PlayMoment: String, AppEnum {
    case now, next, last

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "When")
    static let caseDisplayRepresentations: [PlayMoment: DisplayRepresentation] = [
        .now: "Now",
        .next: "After this song",
        .last: "At the end of the queue",
    ]

    var place: QueuePlace? {
        switch self {
        case .now: nil
        case .next: .next
        case .last: .last
        }
    }
}

struct PlayMusic: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play music"
    static let description = IntentDescription("Plays an artist, an album, a playlist or a song from your music server, or adds it to the queue.")

    @Parameter(title: "Music", description: "An artist, an album, a playlist or a song.", requestValueDialog: "What do you want to hear?")
    var music: MusicEntity

    @Parameter(title: "When", default: .now)
    var moment: PlayMoment

    @Parameter(title: "Shuffle", default: false)
    var isShuffled: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Play \(\.$music)") {
            \.$moment
            \.$isShuffled
        }
    }

    func perform() async throws -> some IntentResult {
        try await AppModel.shared.play(try music.reference, shuffled: isShuffled, place: moment.place)
        return .result()
    }
}

struct DownloadMusic: AppIntent {
    static let title: LocalizedStringResource = "Download music"
    static let description = IntentDescription("Keeps an artist, an album, a playlist or a song on this device, to play it without a connection.")

    @Parameter(title: "Music", description: "An artist, an album, a playlist or a song.", requestValueDialog: "What do you want to download?")
    var music: MusicEntity

    static var parameterSummary: some ParameterSummary { Summary("Download \(\.$music)") }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await AppModel.shared.startDownload(try music.reference)
        return .result(dialog: "Downloading \(music.name).")
    }
}

struct CreatePlaylist: AppIntent {
    static let title: LocalizedStringResource = "Create a playlist"
    static let description = IntentDescription("Makes a new playlist on your music server.")

    @Parameter(title: "Name", requestValueDialog: "What is the playlist called?")
    var name: String

    @Parameter(title: "Music", description: "What the playlist starts with.")
    var music: [MusicEntity]?

    static var parameterSummary: some ParameterSummary { Summary("Create the playlist \(\.$name) with \(\.$music)") }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await AppModel.shared.createPlaylist(named: name, with: try (music ?? []).map { try $0.reference })
        return .result(dialog: "\(name) is ready.")
    }
}

struct AddToPlaylist: AppIntent {
    static let title: LocalizedStringResource = "Add to a playlist"
    static let description = IntentDescription("Adds music to a playlist on your music server, or to your favorites.")

    @Parameter(title: "Music", description: "Artists, albums, playlists or songs.", requestValueDialog: "What do you want to add?")
    var music: [MusicEntity]

    @Parameter(title: "Playlist", requestValueDialog: "To which playlist?")
    var playlist: PlaylistEntity

    static var parameterSummary: some ParameterSummary { Summary("Add \(\.$music) to \(\.$playlist)") }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let target = MusicReference(playlist.id) else { throw MusicActionError.nothingThere }
        try await AppModel.shared.add(try music.map { try $0.reference }, to: target)
        return .result(dialog: "Added to \(playlist.name).")
    }
}

/// An automation runs this when a notification from the server in the folder `mcp` arrives, so it works while the app is closed.
struct CarryOutRequests: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Do what an assistant asked"
    static let description = IntentDescription("Plays or downloads what an assistant asked for on your music server. Use it in an automation that starts with a notification.")

    func perform() async throws -> some IntentResult {
        try await AppModel.shared.carryOutRequests()
        return .result()
    }
}

// Siri may choose these by itself when a request fits, without a phrase that was set up before.
@available(iOS 27.3, macOS 27.3, *)
extension PlayMusic: ToolIntent {}
@available(iOS 27.3, macOS 27.3, *)
extension DownloadMusic: ToolIntent {}
@available(iOS 27.3, macOS 27.3, *)
extension CreatePlaylist: ToolIntent {}
@available(iOS 27.3, macOS 27.3, *)
extension AddToPlaylist: ToolIntent {}

/// Ready in Siri, Spotlight and Shortcuts from the first start. "Play … in Backwater" needs none, because Siri knows it for every music app.
struct BackwaterShortcuts: AppShortcutsProvider {
    static let shortcutTileColor = ShortcutTileColor.navy

    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: DownloadMusic(), phrases: [
            "Download \(\.$music) in \(.applicationName)",
            "Download music in \(.applicationName)",
        ], shortTitle: "Download music", systemImageName: "arrow.down.circle")
        AppShortcut(intent: CreatePlaylist(), phrases: [
            "Create a playlist in \(.applicationName)",
            "New playlist in \(.applicationName)",
        ], shortTitle: "Create a playlist", systemImageName: "music.note.list")
        AppShortcut(intent: AddToPlaylist(), phrases: [
            "Add to \(\.$playlist) in \(.applicationName)",
            "Add to a playlist in \(.applicationName)",
        ], shortTitle: "Add to a playlist", systemImageName: "text.badge.plus")
        AppShortcut(intent: PlayMusic(), phrases: [
            "Choose music in \(.applicationName)",
        ], shortTitle: "Play music", systemImageName: "play.circle")
    }
}
