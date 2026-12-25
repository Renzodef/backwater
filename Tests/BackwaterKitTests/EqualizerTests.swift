import Foundation
import Testing
@testable import BackwaterKit

@Suite struct EqualizerTests {
    private func tone(_ frequency: Double, seconds: Double = 1, rate: Double = 44100, level: Double = 0.5) -> [Float] {
        (0..<Int(seconds * rate)).flatMap { index in
            let value = Float(sin(2 * .pi * frequency * Double(index) / rate) * level)
            return [value, value]
        }
    }

    private func loudness(_ samples: ArraySlice<Float>) -> Double {
        10 * log10(samples.reduce(0.0) { $0 + Double($1 * $1) } / Double(samples.count))
    }

    @Test func theOwnSoundBeginsWithTheOneBefore() {
        var equalizer = Equalizer(preset: .warm)
        equalizer.choose(.custom)
        #expect(equalizer.preset == .custom)
        #expect(equalizer.gains == Equalizer.gains(of: .warm))
        equalizer.setGain(-7, at: 3)
        equalizer.choose(.bright)
        equalizer.choose(.custom)
        #expect(equalizer.gains[3] == -7)
    }

    @Test func raisesTheChosenBandAndLeavesTheOthers() {
        var equalizer = Equalizer()
        equalizer.setGain(6, at: 5)
        #expect(equalizer.preset == .custom)
        let filter = EqualizerFilter(equalizer, sampleRate: 44100)
        #expect(abs(filter.headroom + 6) < 0.05)
        #expect(abs(filter.response(at: 1000)) < 0.05)
        #expect(abs(filter.response(at: 100) + 6) < 0.2)

        // What the numbers say is what the samples do.
        for frequency in [100.0, 700, 1000, 5000] {
            let input = tone(frequency)
            var output = input, memory = EqualizerFilter.Memory()
            filter.process(&output, memory: &memory)
            #expect(abs(loudness(output.suffix(44100)) - loudness(input.suffix(44100)) - filter.response(at: frequency)) < 0.05)
        }
    }

    @Test(arguments: Equalizer.Preset.allCases, [22050.0, 44100, 48000, 96000, 192_000])
    func neverGoesAboveTheOriginal(preset: Equalizer.Preset, rate: Double) {
        let filter = EqualizerFilter(Equalizer(preset: preset), sampleRate: rate)
        for frequency in stride(from: 20.0, to: min(20000, rate / 2), by: 13) {
            #expect(filter.response(at: frequency) < 0.02)
        }
    }

    @Test func splitSamplesSoundLikeOnePiece() {
        let filter = EqualizerFilter(Equalizer(preset: .quiet), volume: 0.6, sampleRate: 44100)
        let input = tone(90, seconds: 0.3).enumerated().map { $0.element + Float.random(in: -0.1...0.1) }
        var whole = input, memory = EqualizerFilter.Memory()
        filter.process(&whole, memory: &memory)
        var (first, second) = (Array(input[..<9000]), Array(input[9000...]))
        memory = EqualizerFilter.Memory()
        filter.process(&first, memory: &memory)
        filter.process(&second, memory: &memory)
        #expect(first + second == whole)
    }

    @Test func offChangesNothing() {
        let input = tone(440, seconds: 0.1)
        var output = input, memory = EqualizerFilter.Memory()
        let filter = EqualizerFilter(Equalizer(), sampleRate: 44100)
        #expect(filter.changesNothing)
        filter.process(&output, memory: &memory)
        #expect(output == input)
    }

    @Test func keepsTheOwnSettingNextToThePresets() throws {
        var equalizer = Equalizer(preset: .warm)
        equalizer.setGain(40, at: 0)
        #expect(equalizer.gains == [12] + Equalizer.gains(of: .warm).dropFirst())
        equalizer.preset = .off
        #expect(equalizer.isFlat)
        equalizer.preset = .custom
        #expect(equalizer.gains.first == 12)
        #expect(try JSONDecoder().decode(Equalizer.self, from: JSONEncoder().encode(equalizer)) == equalizer)
        #expect(try JSONDecoder().decode(Equalizer.self, from: Data(#"{"preset":"later","custom":[1,2]}"#.utf8)) == Equalizer())
    }
}
