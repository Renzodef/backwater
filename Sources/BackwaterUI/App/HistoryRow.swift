import SwiftUI

/// The rows above the library. They come from the play history, so they appear by themselves once the server has one.
public enum HistoryRow: String, CaseIterable, Hashable, Sendable {
    case recentlyPlayed
    case mostPlayed
    case rediscover

    var title: LocalizedStringKey {
        switch self {
        case .recentlyPlayed: "Recently played"
        case .mostPlayed: "Most played"
        case .rediscover: "Rediscover"
        }
    }
}
