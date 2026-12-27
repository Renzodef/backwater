import Foundation

public struct LyricLine: Codable, Hashable, Sendable, Identifiable {
    public var id: Int
    public var start: TimeInterval?
    public var text: String
    /// Only when the server knows the time of every word.
    public var words: [LyricWord]?

    public init(id: Int, start: TimeInterval? = nil, text: String, words: [LyricWord]? = nil) {
        self.id = id
        self.start = start
        self.text = text
        self.words = words
    }
}

public struct Lyrics: Codable, Hashable, Sendable {
    public var lines: [LyricLine]
    public var isSynced: Bool
    public var language: String?

    public init(lines: [LyricLine], isSynced: Bool, language: String? = nil) {
        self.lines = lines
        self.isSynced = isSynced
        self.language = language
    }

    init(structured: LyricsBody.Structured) {
        let offset = (structured.offset ?? 0) / 1000
        let synced = structured.synced == true && structured.line.contains { $0.start != nil }
        if !synced, let embedded = Lyrics(lrc: structured.line.map(\.value).joined(separator: "\n")), embedded.isSynced {
            self = embedded
            language = structured.lang
            return
        }
        let cues = Dictionary(grouping: structured.cueLine) { $0.index }
        lines = structured.line.enumerated().map { index, line in
            let start = (line.start ?? 0) / 1000
            var (text, words) = LyricLine.reading(line.value, start: start)
            text = text.trimmingCharacters(in: .whitespaces)
            guard synced else { return LyricLine(id: index, text: text) }
            // Two voices can share a line, and then each has its own words.
            let timed = (cues[index] ?? []).flatMap { voice in voice.cue.map { ($0.value ?? "", $0.start / 1000, ($0.end ?? (voice.cue.last == $0 ? voice.end : nil)).map { $0 / 1000 }) } }
            if !timed.isEmpty { words = LyricLine.words(timed, in: text) }
            var result = LyricLine(id: index, start: max(0, start + offset), text: text, words: words)
            result.words = result.shifted(by: offset)
            return result
        }
        isSynced = synced
        language = structured.lang
    }

    public init?(lrc text: String) {
        let pattern = /\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]/
        var timed: [(start: TimeInterval, line: LyricLine)] = []
        var plain: [String] = []
        var offset: TimeInterval = 0
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if let match = line.firstMatch(of: /^\[offset:\s*([+-]?\d+)\]$/) {
                offset = (Double(match.1) ?? 0) / 1000
                continue
            }
            if line.firstMatch(of: /^\[[a-zA-Z]+:.*\]$/) != nil { continue }
            let stamps = line.matches(of: pattern)
            let content = line.replacing(pattern, with: "").trimmingCharacters(in: .whitespaces)
            if stamps.isEmpty {
                if !line.isEmpty { plain.append(LyricLine.reading(line, start: 0).text) }
                continue
            }
            let starts = stamps.map { Self.seconds($0.1, $0.2, $0.3) }
            let (text, words) = LyricLine.reading(content, start: starts[0])
            let first = LyricLine(id: 0, text: text, words: words)
            // The words of a line that comes again are timed for the first time it is sung.
            for start in starts { timed.append((start, LyricLine(id: 0, text: text, words: first.shifted(by: start - starts[0])))) }
        }
        if !timed.isEmpty {
            let sorted = timed.sorted { $0.start < $1.start }
            lines = sorted.enumerated().map { index, entry in
                LyricLine(id: index, start: max(0, entry.start - offset), text: entry.line.text, words: entry.line.shifted(by: -offset))
            }
            isSynced = true
        } else if !plain.isEmpty {
            lines = plain.enumerated().map { LyricLine(id: $0.offset, text: $0.element) }
            isSynced = false
        } else {
            return nil
        }
        language = nil
    }

    static func seconds(_ minutes: Substring, _ seconds: Substring, _ fraction: Substring?) -> TimeInterval {
        let part = fraction.map { (Double($0) ?? 0) / pow(10, Double($0.count)) } ?? 0
        return (Double(minutes) ?? 0) * 60 + (Double(seconds) ?? 0) + part
    }

    /// How long it takes until the next line. Nil after the last one.
    public func wait(at time: TimeInterval) -> TimeInterval? {
        let next = lineIndex(at: time).map { $0 + 1 } ?? 0
        guard isSynced, lines.indices.contains(next), let start = lines[next].start else { return nil }
        return start - time
    }

    public func lineIndex(at time: TimeInterval) -> Int? {
        guard isSynced, !lines.isEmpty else { return nil }
        var low = 0
        var high = lines.count - 1
        var found: Int?
        while low <= high {
            let middle = (low + high) / 2
            if (lines[middle].start ?? 0) <= time {
                found = middle
                low = middle + 1
            } else {
                high = middle - 1
            }
        }
        return found
    }

    public struct KaraokeFrame: Equatable, Sendable {
        public var previous: String?
        public var current: String?
        public var upcoming: [String]

        public init(previous: String? = nil, current: String? = nil, upcoming: [String] = []) {
            self.previous = previous
            self.current = current
            self.upcoming = upcoming
        }
    }

    /// The lines around `index`. `current` is nil before the first line and during an instrumental break.
    public func karaokeFrame(at index: Int?, upcoming count: Int = 3) -> KaraokeFrame? {
        guard isSynced else { return nil }
        func text(_ line: LyricLine) -> String? {
            let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }
        guard let index, lines.indices.contains(index) else {
            return KaraokeFrame(upcoming: Array(lines.compactMap(text).prefix(count)))
        }
        return KaraokeFrame(previous: lines[..<index].reversed().lazy.compactMap(text).first,
                            current: text(lines[index]),
                            upcoming: Array(lines[(index + 1)...].lazy.compactMap(text).prefix(count)))
    }
}
