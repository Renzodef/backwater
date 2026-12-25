import Foundation

/// The ten bands and what the user made of them.
public struct Equalizer: Codable, Equatable, Sendable {
    public enum Preset: String, Codable, CaseIterable, Sendable {
        case off, moreBass, lessBass, voice, bright, warm, quiet, custom
    }

    public static let frequencies: [Double] = [31.5, 63, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    public static let range = -12.0...12.0

    public var preset: Preset
    /// Kept while a preset is chosen, so going back to the own setting brings it back.
    public private(set) var custom: [Double]

    public init(preset: Preset = .off, custom: [Double] = []) {
        self.preset = preset
        self.custom = Self.valid(custom)
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(preset: (try? values.decode(Preset.self, forKey: .preset)) ?? .off, custom: (try? values.decode([Double].self, forKey: .custom)) ?? [])
    }

    /// Decibels for each band.
    public var gains: [Double] { preset == .custom ? custom : Self.gains(of: preset) }

    public var isFlat: Bool { gains.allSatisfy { abs($0) < 0.05 } }

    /// An own setting without any change begins with the sound that was heard until then.
    public mutating func choose(_ preset: Preset) {
        if preset == .custom, custom.allSatisfy({ abs($0) < 0.05 }) { custom = gains }
        self.preset = preset
    }

    /// Moving one band of a preset makes it the user's own.
    public mutating func setGain(_ gain: Double, at band: Int) {
        guard Self.frequencies.indices.contains(band) else { return }
        var gains = gains
        gains[band] = min(max(gain, Self.range.lowerBound), Self.range.upperBound)
        custom = gains
        preset = .custom
    }

    public static func gains(of preset: Preset) -> [Double] {
        switch preset {
        case .off, .custom: [Double](repeating: 0, count: frequencies.count)
        case .moreBass: [5, 4.5, 3.5, 2, 0.5, 0, 0, 0, 0, 0]
        case .lessBass: [-6, -5, -3.5, -2, -0.5, 0, 0, 0, 0, 0]
        case .voice: [-4, -3, -1.5, 0, 2, 3.5, 3.5, 2.5, 0.5, -1]
        case .bright: [0, 0, 0, 0, 0, 0.5, 1.5, 3, 4, 4.5]
        case .warm: [2.5, 2.5, 2, 1.5, 0.5, 0, -0.5, -1.5, -2.5, -3]
        case .quiet: [5, 4, 2.5, 0.5, -0.5, 0, 0.5, 1.5, 3, 4]
        }
    }

    private static func valid(_ gains: [Double]) -> [Double] {
        guard gains.count == frequencies.count, gains.allSatisfy(\.isFinite) else { return Self.gains(of: .off) }
        return gains.map { min(max($0, range.lowerBound), range.upperBound) }
    }
}

/// Applies the bands, and the volume of a song, to stereo samples.
public struct EqualizerFilter: Sendable {
    /// What the filter remembers of the samples before. It goes with a song into the next one, so nothing is heard between them.
    public struct Memory: Sendable, Equatable {
        fileprivate var first = [SIMD2<Double>](repeating: .zero, count: Equalizer.frequencies.count)
        fileprivate var second = [SIMD2<Double>](repeating: .zero, count: Equalizer.frequencies.count)

        public init() {}
    }

    private struct Band: Sendable {
        var index: Int
        var b0, b1, b2, a1, a2: Double

        /// The usual peak filter, about one octave wide.
        init?(index: Int, gain: Double, sampleRate: Double) {
            let frequency = Equalizer.frequencies[index]
            guard abs(gain) >= 0.05, frequency < sampleRate * 0.49 else { return nil }
            let amplitude = pow(10, gain / 40)
            let angle = 2 * Double.pi * frequency / sampleRate
            let alpha = sin(angle) / (2 * 1.414)
            let a0 = 1 + alpha / amplitude
            self.index = index
            b0 = (1 + alpha * amplitude) / a0
            b1 = -2 * cos(angle) / a0
            b2 = (1 - alpha * amplitude) / a0
            a1 = b1
            a2 = (1 - alpha / amplitude) / a0
        }

        func response(at angle: Double) -> Double {
            let (c1, s1, c2, s2) = (cos(angle), sin(angle), cos(2 * angle), sin(2 * angle))
            let top = pow(b0 + b1 * c1 + b2 * c2, 2) + pow(b1 * s1 + b2 * s2, 2)
            let bottom = pow(1 + a1 * c1 + a2 * c2, 2) + pow(a1 * s1 + a2 * s2, 2)
            return top / bottom
        }
    }

    private let bands: [Band]
    private let level: Double
    private let sampleRate: Double
    /// Lowered by as much as the bands raise the loudest frequency, so nothing is cut off.
    public let headroom: Double

    public init(_ equalizer: Equalizer, volume: Float = 1, sampleRate: Double) {
        let bands = equalizer.gains.enumerated().compactMap { Band(index: $0.offset, gain: $0.element, sampleRate: sampleRate) }
        self.bands = bands
        self.sampleRate = sampleRate
        let highest = bands.isEmpty ? 1 : stride(from: log(20.0), through: log(min(20000, sampleRate * 0.499)), by: 0.01).map { step in
            bands.reduce(1) { $0 * $1.response(at: 2 * .pi * exp(step) / sampleRate) }
        }.max() ?? 1
        headroom = -10 * log10(max(1, highest))
        level = Double(volume) * pow(10, headroom / 20)
    }

    /// True when the samples come out as they went in.
    public var changesNothing: Bool { bands.isEmpty && level == 1 }

    /// Decibels at a frequency, headroom included.
    public func response(at frequency: Double) -> Double {
        10 * log10(bands.reduce(level * level) { $0 * $1.response(at: 2 * .pi * frequency / sampleRate) })
    }

    /// Left and right alternate in the samples.
    public func process(_ samples: inout [Float], memory: inout Memory) {
        guard !changesNothing else {
            memory = Memory()
            return
        }
        var used = Memory()
        samples.withUnsafeMutableBufferPointer { samples in
            for band in bands {
                var (first, second) = (memory.first[band.index], memory.second[band.index])
                for index in stride(from: 0, to: samples.count - 1, by: 2) {
                    let input = SIMD2(Double(samples[index]), Double(samples[index + 1]))
                    let output = band.b0 * input + first
                    first = band.b1 * input - band.a1 * output + second
                    second = band.b2 * input - band.a2 * output
                    samples[index] = Float(output.x)
                    samples[index + 1] = Float(output.y)
                }
                (used.first[band.index], used.second[band.index]) = (first, second)
            }
            let level = Float(level)
            if level != 1 { for index in samples.indices { samples[index] *= level } }
        }
        memory = used
    }
}
