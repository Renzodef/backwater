import Foundation

/// Synced lyrics for a screen with room for a little text. A long line comes in parts, each at its share of the time.
public struct LyricParts: Equatable, Sendable {
    public struct Part: Equatable, Sendable {
        /// The line of the lyrics it belongs to.
        public var line: Int
        public var start: TimeInterval
        /// Nil during an instrumental break.
        public var text: String?
    }

    public let parts: [Part]

    /// `limit` counts letters. Wide ones, like in Chinese and Japanese, count twice.
    public init?(_ lyrics: Lyrics, limit: Int) {
        guard lyrics.isSynced else { return nil }
        parts = lyrics.lines.indices.flatMap { index -> [Part] in
            let line = lyrics.lines[index]
            let start = line.start ?? 0
            let texts = Self.split(line.text, limit: limit)
            guard texts.count > 1 else { return [Part(line: index, start: start, text: texts.first)] }
            let next = lyrics.lines.indices.contains(index + 1) ? lyrics.lines[index + 1].start : nil
            let duration = max(0, (next ?? start + 4) - start)
            let widths = texts.map { Double(Self.width($0)) }
            let total = widths.reduce(0, +)
            return texts.indices.map { part in
                Part(line: index, start: start + duration * widths[..<part].reduce(0, +) / total, text: texts[part])
            }
        }
    }

    /// The part of a line for a moment of the song. Nil before the first line.
    public func index(line: Int?, at time: TimeInterval) -> Int? {
        guard let line, let first = parts.firstIndex(where: { $0.line == line }) else { return nil }
        let last = parts[first...].lastIndex { $0.line == line && $0.start <= time }
        return last ?? first
    }

    /// How long it takes until the next part of the same line. Nil when a new line comes next.
    public func wait(after index: Int?, at time: TimeInterval) -> TimeInterval? {
        guard let index, parts.indices.contains(index + 1), parts[index].line == parts[index + 1].line else { return nil }
        return max(0, parts[index + 1].start - time)
    }

    static func split(_ text: String, limit: Int) -> [String] {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        let total = width(text)
        guard total > limit, limit > 0 else { return [text] }
        // Parts of about the same length read better than a full one and a leftover word.
        for count in (total + limit - 1) / limit ... total {
            let parts = fill(text, target: Double(total) / Double(count), limit: limit)
            if parts.allSatisfy({ width($0) <= limit }) { return parts }
        }
        return [text]
    }

    private static func fill(_ text: String, target: Double, limit: Int) -> [String] {
        let words = text.split(whereSeparator: \.isWhitespace).flatMap { word -> [String] in
            guard width(word) > limit || word.unicodeScalars.contains(where: isWide) else { return [String(word)] }
            return word.map(String.init)
        }
        var parts: [String] = []
        var current = ""
        for word in words {
            let joined = current.isEmpty ? word : current + (needsSpace(current, word, in: text) ? " " : "") + word
            // Ends a part at the word that comes closest to an even share.
            let isFull = Double(width(joined)) - target > target - Double(width(current))
            if !current.isEmpty, width(joined) > limit || isFull {
                parts.append(current)
                current = word
            } else {
                current = joined
            }
        }
        return parts + [current]
    }

    /// Letters that were cut from one long word go back together without a space.
    private static func needsSpace(_ left: String, _ right: String, in text: String) -> Bool {
        guard let last = left.last, right.count == 1 else { return true }
        return !text.contains("\(last)\(right)")
    }

    private static func width(_ text: some StringProtocol) -> Int {
        text.reduce(0) { $0 + ($1.unicodeScalars.contains(where: isWide) ? 2 : 1) }
    }

    private static func isWide(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x1100...0x115F, 0x2E80...0xA4CF, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFE30...0xFE4F, 0xFF00...0xFF60, 0x1F300...0x1FAFF: true
        default: false
        }
    }
}

/// The texts on a screen that takes only a few at once and shows one of them.
public struct TextDeck: Equatable, Sendable {
    public struct Card: Equatable, Sendable {
        public var id: String
        public var text: String

        public init(id: String, text: String) {
            self.id = id
            self.text = text
        }
    }

    public enum Move: Equatable, Sendable {
        case stay
        case turn(to: String)
        case deal([Card])
    }

    public static let room = 5

    private var cards: [Card] = []
    private var shown: String?

    public init() {}

    /// The first card is the one to show, the others are what comes after it.
    public mutating func show(_ wanted: [Card]) -> Move {
        guard let first = wanted.first else { return .stay }
        if cards.contains(first) {
            guard first.id != shown else { return .stay }
            shown = first.id
            return .turn(to: first.id)
        }
        cards = Array(wanted.prefix(Self.room))
        shown = first.id
        return .deal(cards)
    }

    public mutating func clear() { self = TextDeck() }
}
