import Foundation

/// Turns what someone typed or said into the queries worth sending to the server, best first.
public enum SearchQuery {
    private static let fillers: Set<String> = [
        "play", "search", "find", "for", "by", "from", "the", "song", "album", "artist",
        "metti", "riproduci", "suona", "cerca", "ascolta", "fammi", "sentire", "canzone", "brano", "artista",
        "di", "del", "dello", "della", "dei", "degli", "delle", "dell", "da", "dal", "dai", "dagli",
        "il", "lo", "la", "i", "gli", "le", "l",
    ]

    public static func candidates(for text: String) -> [String] {
        let words = text.split { $0.isWhitespace }.map(String.init)
        let full = words.joined(separator: " ")
        guard !full.isEmpty else { return [] }
        let core = words
            .flatMap { $0.split { $0 == "'" || $0 == "’" }.map(String.init) }
            .map { $0.trimmingCharacters(in: .punctuationCharacters) }
            .filter { !$0.isEmpty && !fillers.contains($0.lowercased()) }
            .joined(separator: " ")
        return core.isEmpty || core.caseInsensitiveCompare(full) == .orderedSame ? [full] : [full, core]
    }
}
