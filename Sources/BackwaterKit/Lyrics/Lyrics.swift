import Foundation

public struct LyricLine: Codable, Hashable, Sendable, Identifiable {
    public var id: Int
    public var start: TimeInterval?
    public var text: String

    public init(id: Int, start: TimeInterval? = nil, text: String) {
        self.id = id
        self.start = start
        self.text = text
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
        lines = structured.line.enumerated().map { index, line in
            LyricLine(id: index, start: synced ? max(0, (line.start ?? 0) / 1000 + offset) : nil,
                      text: line.value.trimmingCharacters(in: .whitespaces))
        }
        isSynced = synced
        language = structured.lang
    }

    public init?(lrc text: String) {
        let pattern = /\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]/
        var timed: [(TimeInterval, String)] = []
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
                if !line.isEmpty { plain.append(line) }
                continue
            }
            for stamp in stamps {
                let minutes = Double(stamp.1) ?? 0
                let seconds = Double(stamp.2) ?? 0
                var fraction = 0.0
                if let digits = stamp.3 {
                    fraction = (Double(digits) ?? 0) / pow(10, Double(digits.count))
                }
                timed.append((minutes * 60 + seconds + fraction, content))
            }
        }
        if !timed.isEmpty {
            let sorted = timed.sorted { $0.0 < $1.0 }
            lines = sorted.enumerated().map { LyricLine(id: $0.offset, start: max(0, $0.element.0 - offset), text: $0.element.1) }
            isSynced = true
        } else if !plain.isEmpty {
            lines = plain.enumerated().map { LyricLine(id: $0.offset, text: $0.element) }
            isSynced = false
        } else {
            return nil
        }
        language = nil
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

    public func window(at time: TimeInterval, count: Int) -> [LyricLine] {
        guard count > 0, !lines.isEmpty else { return [] }
        let visible = lines.filter { !$0.text.isEmpty }
        guard isSynced else { return Array(visible.prefix(count)) }
        let current = lineIndex(at: time).map { lines[$0].id } ?? -1
        let start = visible.lastIndex { $0.id <= current } ?? 0
        return Array(visible[start...].prefix(count))
    }
}
