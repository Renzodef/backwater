import Foundation

public struct ReplayGain: Codable, Hashable, Sendable {
    public var trackGain: Double?
    public var albumGain: Double?
    public var trackPeak: Double?
    public var albumPeak: Double?
    public var baseGain: Double?
    public var fallbackGain: Double?

    public init(trackGain: Double? = nil, albumGain: Double? = nil, trackPeak: Double? = nil, albumPeak: Double? = nil,
                baseGain: Double? = nil, fallbackGain: Double? = nil) {
        self.trackGain = trackGain
        self.albumGain = albumGain
        self.trackPeak = trackPeak
        self.albumPeak = albumPeak
        self.baseGain = baseGain
        self.fallbackGain = fallbackGain
    }

    /// Some servers send zeros instead of leaving the values out.
    private static func measured(_ gain: Double?, _ peak: Double?) -> Double? {
        guard let gain, gain.isFinite else { return nil }
        return gain == 0 && (peak ?? 1) == 1 ? nil : gain
    }

    var track: Double? { Self.measured(trackGain, trackPeak) }
    var album: Double? { Self.measured(albumGain, albumPeak) }
}

public enum VolumeLeveling: String, CaseIterable, Sendable {
    case off
    case song
    case album

    /// What a typical modern recording needs. Songs without tags get it too, otherwise they
    /// would play much louder than the ones that were turned down.
    public static let typicalGain = -8.0

    /// Player volume between 0 and 1. Playback cannot go above the level of the file, so quiet songs are left alone.
    public func volume(for song: Song) -> Float {
        guard self != .off else { return 1 }
        let info = song.replayGain
        let measured = self == .album ? info?.album ?? info?.track : info?.track ?? info?.album
        let gain = (measured ?? info?.fallbackGain ?? Self.typicalGain) + (info?.baseGain ?? 0)
        return Float(min(1, max(0.05, pow(10, gain / 20))))
    }
}
