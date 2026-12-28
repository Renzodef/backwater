import Foundation

/// What a device did when an assistant wanted to control its music. `mcp/backwater_mcp.py` waits for it, because only the
/// device knows whether the music has stopped.
public struct AssistantAnswer: Codable, Equatable, Sendable {
    /// How things are now, which is not always what was asked for.
    public enum State: String, Codable, Sendable {
        case playing, paused, stopped, closed
        /// The song is still on its way.
        case starting
    }

    public enum Remark: String, Codable, Sendable {
        /// The queue had nothing in it.
        case empty
        /// No song comes after this one, or before it.
        case last, first
        /// The song could not be played.
        case failed
        /// The app is still on the screen, where only a person can close it.
        case visible
        /// The app ends itself, as a Mac and an iPad allow.
        case quits
    }

    /// The request.
    public var id: String
    public var state: State
    /// The current song.
    public var song: String?
    public var remark: Remark?

    public init(id: String, state: State, song: String? = nil, remark: Remark? = nil) {
        self.id = id
        self.state = state
        self.song = song
        self.remark = remark
    }
}

/// The last answers of a device. They wait on the music server in a bookmark of its own, like its `PushAddress`.
public struct AssistantAnswers: Equatable, Sendable {
    /// More would only make the bookmark longer. Each answer is wanted within seconds.
    static let limit = 5

    public var device: String
    /// Tells two devices of the same kind apart.
    public var tag: String
    public private(set) var answers: [AssistantAnswer] = []

    /// Goes on from what the device said before.
    public init(device: String, tag: String, after former: SongBookmark? = nil) {
        self.device = device
        self.tag = tag
        answers = former.flatMap { Self.note(in: $0) }?.done ?? []
    }

    public mutating func add(_ answer: AssistantAnswer) {
        answers = (answers + [answer]).suffix(Self.limit)
    }

    private struct Note: Codable {
        enum CodingKeys: String, CodingKey {
            case version = "backwater-done"
            case device, tag, done
        }
        var version = 1
        var device: String
        var tag: String
        var done: [AssistantAnswer]
    }

    private static func note(in bookmark: SongBookmark) -> Note? {
        try? JSONDecoder().decode(Note.self, from: Data(bookmark.comment.utf8))
    }

    /// The version comes first in the alphabet too, and the other side knows the bookmark by it.
    public var comment: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(Note(device: device, tag: tag, done: answers))).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    public static func bookmark(of tag: String, in bookmarks: [SongBookmark]) -> SongBookmark? {
        bookmarks.first { note(in: $0)?.tag == tag }
    }
}
