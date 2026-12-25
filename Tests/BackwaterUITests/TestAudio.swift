import AVFoundation

/// Pieces of one long recording that never repeats itself, so a missing or doubled sample is noticed.
enum TestAudio {
    static func wave(_ frame: Int, rate: Double = 44100) -> Float {
        Float(0.3 * sin(Double(frame) * 2 * .pi * 441 / rate) + 0.1 * sin(Double(frame) * 0.31))
    }

    static func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "backwater-audio-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func write(_ name: String, from start: Int, frames: Int, rate: Double = 44100, channels: AVAudioChannelCount = 2, settings: [String: Any] = [:]) throws -> URL {
        let url = try makeFolder().appending(path: name)
        let layout = channels == 6 ? AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_MPEG_5_1_A)! : AVAudioChannelLayout(layoutTag: channels == 1 ? kAudioChannelLayoutTag_Mono : kAudioChannelLayoutTag_Stereo)!
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, interleaved: false, channelLayout: layout)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
        buffer.frameLength = AVAudioFrameCount(frames)
        for channel in 0..<Int(channels) {
            for frame in 0..<frames { buffer.floatChannelData![channel][frame] = channels == 6 && channel != 2 ? 0 : wave(start + frame, rate: rate) }
        }
        let base: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels,
                                   AVChannelLayoutKey: Data(bytes: layout.layout, count: MemoryLayout<AudioChannelLayout>.size)]
        let file = try AVAudioFile(forWriting: url, settings: base.merging(settings) { $1 }, commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: buffer)
        return url
    }
}
