import AudioToolbox
import Foundation

/// Finds a place in a song that has not arrived yet. The system reads a FLAC or MP3 from its start to count the samples,
/// which on a slow line takes as long as fetching everything before that place.
/// Both formats are made of frames that can be recognized anywhere, so this asks for the part around the likely place.
struct SongJump {
    /// The bytes before are read as they are. After them the file goes on at `source`.
    var head: Int64
    var source: Int64
    /// The first sample from there on.
    var frame: Int64
    /// The samples of the whole song.
    var length: Int64

    private static let window = 65_536

    struct Layout {
        enum Kind {
            /// Nil for frames of changing length, which carry the sample itself instead of a number.
            case flac(blockSize: Int64?, start: [UInt8])
            case mpeg(MPEGFrame, delay: Int64)
        }

        var kind: Kind
        /// Where the first frame of music starts.
        var audio: Int64
        var frames: Int64
        var sampleRate: Double
    }

    /// Nil when the format or the song does not allow it.
    static func find(_ frame: Int64, in layout: Layout, size: Int64, read: (Int64, Int) throws -> [UInt8]) throws -> SongJump? {
        switch layout.kind {
        case .flac(let blockSize, let start):
            let bytesPerFrame = Double(size - layout.audio) / Double(max(1, layout.frames))
            let second = Int64(layout.sampleRate)
            var place = layout.audio + Int64(Double(max(0, frame - second)) * bytesPerFrame)
            for _ in 0..<6 {
                place = min(max(place, layout.audio), max(layout.audio, size - Int64(window)))
                let bytes = try read(place, window)
                guard let (offset, found) = firstFrame(in: bytes, blockSize: blockSize, like: start) else { return nil }
                let early = frame - found
                if early >= 0, early <= 3 * second || place == layout.audio { return SongJump(head: layout.audio, source: place + Int64(offset), frame: found, length: layout.frames) }
                place += Int64(offset) + Int64(Double(early - second) * bytesPerFrame)
            }
            return nil
        case .mpeg(let first, let delay):
            // The first frames after a jump lean on bytes before them, so a few more are decoded and thrown away.
            let index = max(0, (frame + delay) / first.samples - 12)
            var place = layout.audio + Int64(Double(index) * first.averageSize)
            place = max(layout.audio, place - 4)
            let bytes = try read(place, 8192)
            guard let offset = bytes.indices.first(where: { index in
                guard let found = MPEGFrame(bytes[index...]), found.isLike(first) else { return false }
                return MPEGFrame(bytes[min(bytes.count, index + found.size)...])?.isLike(first) == true
            }) else { return nil }
            let number = (Double(place + Int64(offset) - layout.audio) / first.averageSize).rounded()
            return SongJump(head: 0, source: place + Int64(offset), frame: Int64(number) * first.samples - delay, length: layout.frames)
        }
    }

    // MARK: FLAC

    static func flacLayout(size: Int64, read: (Int64, Int) throws -> [UInt8]) throws -> Layout? {
        let info = try read(4, 38)
        guard info.count == 38, info[0] & 0x7F == 0 else { return nil }
        let data = Array(info[4...])
        let (smallest, largest) = (Int64(data[0]) << 8 | Int64(data[1]), Int64(data[2]) << 8 | Int64(data[3]))
        let sampleRate = Int64(data[10]) << 12 | Int64(data[11]) << 4 | Int64(data[12]) >> 4
        let frames = Int64(data[13] & 0x0F) << 32 | data[14..<18].reduce(0) { $0 << 8 | Int64($1) }
        guard sampleRate > 0, frames > 0 else { return nil }
        var place: Int64 = 4
        for _ in 0..<200 {
            let block = try read(place, 4)
            guard block.count == 4 else { return nil }
            place += 4 + (Int64(block[1]) << 16 | Int64(block[2]) << 8 | Int64(block[3]))
            guard block[0] & 0x80 != 0 else { continue }
            let start = try read(place, 4)
            guard start.count == 4, start[0] == 0xFF, start[1] & 0xFE == 0xF8 else { return nil }
            return Layout(kind: .flac(blockSize: start[1] & 1 == 0 ? (smallest == largest ? smallest : nil) : nil, start: start), audio: place, frames: frames, sampleRate: Double(sampleRate))
        }
        return nil
    }

    private static func firstFrame(in bytes: [UInt8], blockSize: Int64?, like start: [UInt8]) -> (offset: Int, frame: Int64)? {
        let isNumbered = start[1] & 1 == 0
        guard !isNumbered || blockSize != nil, bytes.count > 20 else { return nil }
        for index in 0..<bytes.count - 20 where bytes[index] == 0xFF && bytes[index + 1] == start[1] && bytes[index + 2] & 0x0F == start[2] & 0x0F && bytes[index + 3] & 0x0F == start[3] & 0x0F {
            // The number is written like a letter in UTF-8, in up to seven bytes.
            let lead = bytes[index + 4], length = lead < 0x80 ? 1 : (~lead).leadingZeroBitCount
            guard length != 0, length <= 7, length != 1 || lead < 0x80 else { continue }
            var number = length == 1 ? Int64(lead) : Int64(lead) & (0x7F >> Int64(length))
            var isValid = true
            for next in bytes[(index + 5)..<(index + 4 + length)] {
                if next & 0xC0 != 0x80 { isValid = false }
                number = number << 6 | Int64(next & 0x3F)
            }
            var end = index + 4 + length
            switch bytes[index + 2] >> 4 { case 6: end += 1; case 7: end += 2; default: break }
            switch bytes[index + 2] & 0x0F { case 12: end += 1; case 13, 14: end += 2; default: break }
            guard isValid, bytes[index..<end].reduce(0, checksum) == bytes[end] else { continue }
            return (index, isNumbered ? number * (blockSize ?? 0) : number)
        }
        return nil
    }

    private static func checksum(_ value: UInt8, _ byte: UInt8) -> UInt8 {
        (0..<8).reduce(value ^ byte) { value, _ in value & 0x80 != 0 ? value << 1 ^ 0x07 : value << 1 }
    }

    // MARK: MP3

    struct MPEGFrame {
        var version: UInt8, bitRate: Int, sampleRate: Int, isPadded: Bool, isMono: Bool

        var samples: Int64 { version == 3 ? 1152 : 576 }
        var averageSize: Double { Double(samples) / 8 * Double(bitRate) / Double(sampleRate) }
        var size: Int { Int(averageSize) + (isPadded ? 1 : 0) }

        init?(_ bytes: ArraySlice<UInt8>) {
            let bytes = Array(bytes.prefix(4))
            // Layer three only.
            guard bytes.count == 4, bytes[0] == 0xFF, bytes[1] & 0xE6 == 0xE2 else { return nil }
            version = bytes[1] >> 3 & 3
            let (rate, frequency) = (Int(bytes[2] >> 4), Int(bytes[2] >> 2 & 3))
            guard version != 1, rate > 0, rate < 15, frequency < 3 else { return nil }
            bitRate = (version == 3 ? [32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320] : [8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160])[rate - 1] * 1000
            sampleRate = [44100, 48000, 32000][frequency] / (version == 3 ? 1 : version == 2 ? 2 : 4)
            isPadded = bytes[2] & 2 != 0
            isMono = bytes[3] >> 6 == 3
        }

        func isLike(_ other: MPEGFrame) -> Bool {
            version == other.version && bitRate == other.bitRate && sampleRate == other.sampleRate && isMono == other.isMono
        }
    }

    /// Only for a constant bit rate. In any other MP3 the time cannot be told from the place.
    /// The table is only asked for when the song has one. Otherwise the system would count to the end.
    static func mpegLayout(size: Int64, table: () -> AudioFilePacketTableInfo?, read: (Int64, Int) throws -> [UInt8]) throws -> Layout? {
        let tag = try read(0, 10)
        var place: Int64 = 0
        if tag.starts(with: Array("ID3".utf8)), tag.count == 10 { place = 10 + tag[6...].reduce(0) { $0 << 7 | Int64($1 & 0x7F) } }
        let bytes = try read(place, 8192)
        guard let index = bytes.indices.first(where: { index in MPEGFrame(bytes[index...]).map { MPEGFrame(bytes[min(bytes.count, index + $0.size)...]) != nil } ?? false }),
              var first = MPEGFrame(bytes[index...]) else { return nil }
        place += Int64(index)
        // Some programs put a frame with notes about the song before the music. "Xing" stands for a changing bit rate.
        let note = bytes[index..<min(bytes.count, index + first.size)]
        func contains(_ text: String) -> Bool { note.prefix(48).indices.contains { note[$0...].starts(with: Array(text.utf8)) } }
        if contains("Xing") || contains("VBRI") { return nil }
        var delay: Int64 = 0
        var frames = Int64(Double(size - place) / first.averageSize) * first.samples
        if contains("Info") {
            guard let next = MPEGFrame(bytes[min(bytes.count, index + first.size)...]) else { return nil }
            place += Int64(first.size)
            first = next
            frames -= first.samples
            if let table = table(), table.mNumberValidFrames > 0 { (delay, frames) = (Int64(table.mPrimingFrames), table.mNumberValidFrames) }
        } else {
            // Without the note a changing bit rate shows in the next frames, if at all.
            var next = index
            for _ in 0..<8 {
                guard let frame = MPEGFrame(bytes[min(bytes.count, next)...]) else { break }
                guard frame.isLike(first) else { return nil }
                next += frame.size
            }
        }
        return Layout(kind: .mpeg(first, delay: delay), audio: place, frames: frames, sampleRate: Double(first.sampleRate))
    }
}
