#if os(iOS)
import BackwaterKit
import Intents

/// Answers "play … on Backwater". The app does it itself, so there is no separate extension with its own copy of the library.
public final class SiriPlayback: NSObject, INPlayMediaIntentHandling {
    @MainActor private let model: AppModel

    @MainActor public init(model: AppModel) {
        self.model = model
    }

    public func resolveMediaItems(for intent: INPlayMediaIntent) async -> [INPlayMediaMediaItemResolutionResult] {
        guard await model.readyForRequest() else { return [.unsupported(forReason: .loginRequired)] }
        guard let match = await model.find(SpokenRequest(intent.mediaSearch)) else { return [.unsupported()] }
        await SiriMatches.shared.remember(match)
        return [.success(with: match.mediaItem)]
    }

    public func handle(intent: INPlayMediaIntent) async -> INPlayMediaIntentResponse {
        guard await model.readyForRequest() else { return .init(code: .failureRequiringAppLaunch, userActivity: nil) }
        var match = await SiriMatches.shared.match(for: intent.mediaItems?.first?.identifier)
        if match == nil { match = await model.find(SpokenRequest(intent.mediaSearch)) }
        guard let match else { return .init(code: .failureUnknownMediaType, userActivity: nil) }
        let place: QueuePlace? = switch intent.playbackQueueLocation {
        case .next: .next
        case .later: .last
        default: nil
        }
        guard await model.play(match, shuffled: intent.playShuffled, place: place) else { return .init(code: .failure, userActivity: nil) }
        await repeatMusic(intent.playbackRepeatMode)
        return .init(code: .success, userActivity: nil)
    }

    @MainActor private func repeatMusic(_ mode: INPlaybackRepeatMode) {
        switch mode {
        case .all: model.player.setRepeat(.all)
        case .one: model.player.setRepeat(.one)
        case .none: model.player.setRepeat(.off)
        default: break
        }
    }
}

/// What was found for the question that Siri is still answering.
private actor SiriMatches {
    static let shared = SiriMatches()
    private var found: [String: SpokenMatch] = [:]

    func remember(_ match: SpokenMatch) { found = [match.identifier: match] }
    func match(for identifier: String?) -> SpokenMatch? { identifier.flatMap { found[$0] } }
}

private extension SpokenMatch {
    var identifier: String {
        switch self {
        case .hit(let hit): hit.id
        case .genre(let name): "genre." + name
        case .anything: "anything"
        }
    }

    var mediaItem: INMediaItem {
        let type: INMediaItemType = switch self {
        case .hit(.artist): .artist
        case .hit(.album): .album
        case .hit(.playlist): .playlist
        case .hit(.song): .song
        case .genre: .genre
        case .anything: .music
        }
        let artist: String? = switch self {
        case .hit(.album(let album)): album.artist
        case .hit(.song(let song)): song.artist
        default: nil
        }
        return INMediaItem(identifier: identifier, title: title, type: type, artwork: nil, artist: artist)
    }
}

private extension SpokenRequest {
    init(_ search: INMediaSearch?) {
        let kind: Kind = switch search?.mediaType {
        case .song: .song
        case .album: .album
        case .artist: .artist
        case .playlist: .playlist
        case .genre: .genre
        default: .any
        }
        self.init(kind: kind, name: search?.mediaName, artist: search?.artistName, album: search?.albumName, genre: search?.genreNames?.first)
    }
}

/// Permission to use Siri, and the names it should recognize.
@MainActor
public enum SiriAccess {
    /// Siri needs an entitlement that a build with a free developer account does not have, and asking without it ends the app.
    public static let isAvailable = Bundle.main.object(forInfoDictionaryKey: "BackwaterUsesSiri") as? String == "YES"

    public static var isAllowed: Bool { isAvailable && INPreferences.siriAuthorizationStatus() == .authorized }
    public static var canAsk: Bool { isAvailable && INPreferences.siriAuthorizationStatus() == .notDetermined }

    public static func ask(for model: AppModel) async {
        guard canAsk else { return }
        await withCheckedContinuation { continuation in
            INPreferences.requestSiriAuthorization { _ in continuation.resume() }
        }
        teach(model)
    }

    /// Band names are seldom in a dictionary.
    static func teach(_ model: AppModel) {
        guard isAllowed else { return }
        let vocabulary = INVocabulary.shared()
        vocabulary.setVocabularyStrings(NSOrderedSet(array: model.spokenArtists), of: .mediaMusicArtistName)
        vocabulary.setVocabularyStrings(NSOrderedSet(array: ([model.library.favorites] + model.library.playlists).map(\.name)), of: .mediaPlaylistTitle)
    }

    static func forget() {
        if isAvailable { INVocabulary.shared().removeAllVocabularyStrings() }
    }
}
#endif
