import Foundation

/// What the Apple Watch asks the iPhone.
public enum WristMessage: Codable, Equatable, Sendable {
    /// The watch app was opened. The answer brings the account too.
    case hello
    case perform(PlaybackAction)
}

public struct WristReply: Codable, Equatable, Sendable {
    public var state: WristState
    public var account: WristAccount?

    public init(state: WristState, account: WristAccount? = nil) {
        self.state = state
        self.account = account
    }
}

/// What the iPhone tells the watch whenever it changes. It holds no password, because the system keeps a copy of it.
public struct WristState: Codable, Equatable, Sendable {
    public var isSignedIn: Bool
    /// The account that someone signed out of. Only this empties the watch: an iPhone that cannot read
    /// its own keychain yet, right after a restart, also looks as if nobody were signed in.
    public var signedOut: UUID?
    public var glance: Glance?
    public var cover: Data?

    public init(isSignedIn: Bool, signedOut: UUID? = nil, glance: Glance? = nil, cover: Data? = nil) {
        self.isSignedIn = isSignedIn
        self.signedOut = signedOut
        self.glance = glance
        self.cover = cover
    }
}

/// Lets the watch reach the server by itself. It is only sent as an answer, and the watch keeps it in its keychain.
public struct WristAccount: Codable, Equatable, Sendable {
    public var id: UUID
    public var addresses: [URL]
    /// The credentials as the iPhone keeps them.
    public var credentials: Data
    /// Whether the server hears about what was played. Older versions on the iPhone do not say.
    public var countsPlays: Bool?
    /// The headers for the gate in front of the server, as the iPhone keeps them, and the address they are for.
    public var headers: Data?
    public var guarded: URL?
    /// Where the music of this server is kept, and the places of all servers that are signed in to.
    public var folder: String?
    public var folders: [String]?

    public init(id: UUID, addresses: [URL], credentials: Data, countsPlays: Bool? = nil) {
        self.id = id
        self.addresses = addresses
        self.credentials = credentials
        self.countsPlays = countsPlays
    }
}
