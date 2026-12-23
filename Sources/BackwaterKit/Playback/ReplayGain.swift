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

public enum EvenVolume {
    /// What a typical modern recording needs. Songs without tags get it too, otherwise they
    /// would play much louder than the ones that were turned down.
    public static let typicalGain = -8.0

    /// Player volume between 0 and 1. Playback cannot go above the level of the file, so quiet songs are left alone.
    /// An album that plays as a whole is lowered as a whole, so its quiet songs stay quieter than its loud ones.
    public static func volume(for song: Song, inAlbum: Bool) -> Float {
        let info = song.replayGain
        let measured = inAlbum ? info?.album ?? info?.track : info?.track ?? info?.album
        let gain = (measured ?? info?.fallbackGain ?? typicalGain) + (info?.baseGain ?? 0)
        return Float(min(1, max(0.05, pow(10, gain / 20))))
    }
}
