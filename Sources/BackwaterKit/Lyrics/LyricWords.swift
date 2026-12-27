import Foundation

/// A word of a line, or a part of one, with the time when it is sung.
public struct LyricWord: Codable, Hashable, Sendable {
    public var start: TimeInterval
    /// Nil when nobody knows how long it lasts.
    public var end: TimeInterval?
    /// Its place in the text of the line, in characters.
    public var range: Range<Int>

    public init(start: TimeInterval, end: TimeInterval? = nil, range: Range<Int>) {
        self.start = start
        self.end = end
        self.range = range
    }

    /// How much of it was sung, from 0 to 1.
    public func progress(at time: TimeInterval) -> Double {
        guard time > start else { return 0 }
        let length = (end ?? start + 0.4) - start
        return length > 0 ? min(1, (time - start) / length) : 1
    }
}

extension LyricLine {
    /// The text cut into its words and what stands between them, with the word each piece belongs to.
    public var pieces: [(text: String, word: LyricWord?)] {
        guard let words, !words.isEmpty else { return [(text, nil)] }
        let letters = Array(text)
        var result: [(String, LyricWord?)] = []
        var place = 0
        for word in words where word.range.lowerBound >= place && word.range.upperBound <= letters.count {
            if word.range.lowerBound > place { result.append((String(letters[place..<word.range.lowerBound]), nil)) }
            result.append((String(letters[word.range]), word))
            place = word.range.upperBound
        }
        if place < letters.count { result.append((String(letters[place...]), nil)) }
        return result
    }

    /// Finds timed words in the text one after the other. Nil when one is missing, because then the times cannot be trusted either.
    static func words(_ timed: [(text: String, start: TimeInterval, end: TimeInterval?)], in text: String) -> [LyricWord]? {
        var words: [LyricWord] = []
        var place = text.startIndex
        for (index, word) in timed.enumerated() {
            let content = word.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !content.isEmpty else { continue }
            guard let range = text.range(of: content, range: place..<text.endIndex) else { return nil }
            let next = timed.indices.contains(index + 1) ? timed[index + 1].start : nil
            let first = text.distance(from: text.startIndex, to: range.lowerBound)
            words.append(LyricWord(start: word.start, end: word.end ?? next, range: first..<(first + text.distance(from: range.lowerBound, to: range.upperBound))))
            place = range.upperBound
        }
        return words.isEmpty ? nil : words
    }

    /// Reads a line like `<00:12.00>Hello <00:12.50>world`. Without such stamps the text is returned as it is.
    static func reading(_ content: String, start: TimeInterval) -> (text: String, words: [LyricWord]?) {
        let pattern = /<(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?>/
        let stamps = content.matches(of: pattern)
        guard !stamps.isEmpty else { return (content, nil) }
        var timed: [(text: String, start: TimeInterval, end: TimeInterval?)] = []
        var text = ""
        func add(_ part: Substring, at time: TimeInterval) {
            // The spaces around a stamp would double.
            text += text.isEmpty || text.last?.isWhitespace == true ? String(part.drop(while: \.isWhitespace)) : String(part)
            timed.append((String(part), time, nil))
        }
        if let first = stamps.first, first.range.lowerBound > content.startIndex { add(content[..<first.range.lowerBound], at: start) }
        for (index, stamp) in stamps.enumerated() {
            let end = index + 1 < stamps.count ? stamps[index + 1].range.lowerBound : content.endIndex
            add(content[stamp.range.upperBound..<end], at: Lyrics.seconds(stamp.1, stamp.2, stamp.3))
        }
        text = text.trimmingCharacters(in: .whitespaces)
        return (text, words(timed, in: text))
    }

    func shifted(by shift: TimeInterval) -> [LyricWord]? {
        words?.map { LyricWord(start: max(0, $0.start + shift), end: $0.end.map { max(0, $0 + shift) }, range: $0.range) }
    }
}
