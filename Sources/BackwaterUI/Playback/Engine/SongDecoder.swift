import AudioToolbox
import Foundation

enum PlaybackError: Error {
    case unreadable, interrupted
}

/// Turns the file of a song into stereo samples, exactly as many as the recording has. Used from one thread at a time.
final class SongDecoder {
    let sampleRate: Double
    /// Nil when finding out would mean waiting for the whole file.
    let duration: TimeInterval?

    private let reader: Reader
    private let file: AudioFileID
    private let audio: ExtAudioFileRef
    private let frames: Int
    private let type: AudioFileTypeID
    /// The first sample of a song that is read from the middle.
    private let start: Int64
    private let isFromTheMiddle: Bool
    /// The samples of the whole song, when known.
    private let length: Int64?
    /// Samples to throw away, up to the place that was asked for.
    private var surplus = 0
    private var position: Int64 = 0
    private var skipped = 0

    /// The turn belongs to the reads that follow, until another one is set.
    var turn: Int {
        get { reader.turn }
        set { reader.turn = newValue }
    }

    convenience init(_ bytes: SongBytes, turn: Int) throws {
        try self.init(bytes, turn: turn, jump: nil, whole: nil)
    }

    private init(_ bytes: SongBytes, turn: Int, jump: SongJump?, whole: SongDecoder?) throws {
        let reader = Reader(bytes, turn: turn)
        let type = try whole?.type ?? reader.findType()
        if let whole { (reader.start, reader.music) = (whole.reader.start, whole.reader.music) }
        reader.jump = jump
        reader.isMPEG = type == kAudioFileMP3Type
        self.type = type
        start = jump?.frame ?? 0
        isFromTheMiddle = jump != nil
        self.reader = reader
        var opened: AudioFileID?
        reader.isOpening = true
        let status = AudioFileOpenWithCallbacks(
            Unmanaged.passUnretained(reader).toOpaque(),
            { info, position, count, buffer, read in Unmanaged<Reader>.fromOpaque(info).takeUnretainedValue().read(position, count, buffer, read) },
            nil,
            { info in Unmanaged<Reader>.fromOpaque(info).takeUnretainedValue().size },
            nil, type, &opened)
        guard status == noErr, let file = opened else { throw reader.error ?? PlaybackError.unreadable }
        var wrapped: ExtAudioFileRef?
        guard ExtAudioFileWrapAudioFileID(file, false, &wrapped) == noErr, let audio = wrapped else {
            AudioFileClose(file)
            throw reader.error ?? PlaybackError.unreadable
        }
        self.file = file
        self.audio = audio

        var source = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout.size(ofValue: source))
        ExtAudioFileGetProperty(audio, kExtAudioFileProperty_FileDataFormat, &size, &source)
        sampleRate = source.mSampleRate
        frames = max(1024, Int(source.mSampleRate / 10))
        var target = Self.format(sampleRate: source.mSampleRate)
        guard source.mSampleRate > 0,
              ExtAudioFileSetProperty(audio, kExtAudioFileProperty_ClientDataFormat, UInt32(MemoryLayout.size(ofValue: target)), &target) == noErr else {
            ExtAudioFileDispose(audio)
            AudioFileClose(file)
            throw reader.error ?? PlaybackError.unreadable
        }
        if source.mChannelsPerFrame > 2 {
            // Without this the voice in the middle of a surround recording would be missing.
            var converter: AudioConverterRef?
            size = UInt32(MemoryLayout<AudioConverterRef?>.size)
            var mixes: UInt32 = 1
            if ExtAudioFileGetProperty(audio, kExtAudioFileProperty_AudioConverter, &size, &converter) == noErr, let converter {
                AudioConverterSetProperty(converter, kAudioConverterPropertyPerformDownmix, 4, &mixes)
            }
        }
        var length: Int64 = 0
        size = 8
        // The length of an MP3 is only known at its end.
        let isKnown = (type != kAudioFileMP3Type && type != kAudioFileAAC_ADTSType) || reader.bytes.isComplete
        if let whole, let jump {
            self.length = jump.length
            duration = whole.duration ?? Double(jump.length) / source.mSampleRate
        } else if isKnown, ExtAudioFileGetProperty(audio, kExtAudioFileProperty_FileLengthFrames, &size, &length) == noErr, length > 0 {
            self.length = length
            duration = Double(length) / source.mSampleRate
        } else {
            self.length = nil
            duration = nil
        }
        reader.isOpening = false
    }

    /// A decoder that starts at this place. Where the song is there already it is this one, otherwise one that begins in the middle.
    func moved(to time: TimeInterval) throws -> SongDecoder {
        let frame = Int64(max(0, time) * sampleRate)
        if let jump = try jump(to: frame) {
            let decoder = try SongDecoder(reader.bytes, turn: turn, jump: jump, whole: self)
            decoder.position = frame
            decoder.surplus = Int(frame - jump.frame)
            return decoder
        }
        let decoder = isFromTheMiddle ? try SongDecoder(reader.bytes, turn: turn) : self
        try decoder.seek(to: time)
        return decoder
    }

    private func jump(to frame: Int64) throws -> SongJump? {
        let bytes = reader.bytes
        guard type == kAudioFileFLACType || type == kAudioFileMP3Type, !bytes.isComplete, bytes.hasParts else { return nil }
        let reader = Reader(bytes, turn: turn)
        reader.start = self.reader.start
        let read = { (position: Int64, count: Int) in try reader.bytes(at: position, count: count) }
        let layout: SongJump.Layout?
        if type == kAudioFileFLACType {
            layout = try SongJump.flacLayout(size: reader.size, read: read)
        } else {
            layout = try SongJump.mpegLayout(size: reader.size, table: {
                var table = AudioFilePacketTableInfo()
                var size = UInt32(MemoryLayout.size(ofValue: table))
                return AudioFileGetProperty(file, kAudioFilePropertyPacketTableInfo, &size, &table) == noErr ? table : nil
            }, read: read)
        }
        guard let layout, frame < layout.frames else { return nil }
        // Not worth it when the place is about to arrive anyway.
        let likely = layout.audio + Int64(Double(reader.size - layout.audio) * Double(frame) / Double(layout.frames))
        guard likely > bytes.front + 300_000 else { return nil }
        return try SongJump.find(frame, in: layout, size: reader.size, read: read)
    }

    deinit {
        ExtAudioFileDispose(audio)
        AudioFileClose(file)
    }

    static func format(sampleRate: Double) -> AudioStreamBasicDescription {
        AudioStreamBasicDescription(mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                                    mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
    }

    private func seek(to time: TimeInterval) throws {
        reader.error = nil
        position = Int64(max(0, time) * sampleRate)
        let status = ExtAudioFileSeek(audio, position)
        if let error = reader.error { throw error }
        guard status == noErr else { throw PlaybackError.unreadable }
    }

    /// About a tenth of a second, left and right in turn. Nil at the end.
    func next() throws -> [Float]? {
        while true {
            reader.error = nil
            var count = UInt32(frames)
            var status = noErr
            let samples = [Float](unsafeUninitializedCapacity: frames * 2) { buffer, filled in
                var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(frames * 8), mData: buffer.baseAddress))
                status = ExtAudioFileRead(audio, &count, &list)
                filled = status == noErr ? Int(count) * 2 : 0
            }
            if let error = reader.error { throw error }
            if status == noErr, count == 0 { return nil }
            if status == noErr {
                if surplus >= Int(count) {
                    surplus -= Int(count)
                    continue
                }
                var part = samples[(surplus * 2)...]
                surplus = 0
                // A song read from the middle does not know where the music ends and the padding starts.
                if isFromTheMiddle, let length { part = part.prefix(Int(max(0, length - position)) * 2) }
                position += Int64(part.count / 2)
                return part.isEmpty ? nil : part.count == samples.count ? samples : Array(part)
            }
            guard !isFromTheMiddle else { return nil }
            // A damaged spot is passed over, as long as there are not too many.
            skipped += 1
            guard skipped < 50 else { throw PlaybackError.unreadable }
            position += Int64(frames)
            guard ExtAudioFileSeek(audio, position) == noErr else { return nil }
        }
    }

    /// Answers the questions of the system about the file.
    private final class Reader {
        let bytes: SongBytes
        var turn: Int
        var error: Error?
        var isOpening = false
        var start: Int64 = 0
        /// Where the first tag ends. A picture in it can be larger than the song.
        var music: Int64 = 0
        var isMPEG = false
        var jump: SongJump?

        init(_ bytes: SongBytes, turn: Int) {
            self.bytes = bytes
            self.turn = turn
        }

        var size: Int64 { max(0, bytes.size - start - (jump.map { $0.source - $0.head } ?? 0)) }

        func bytes(at position: Int64, count: Int) throws -> [UInt8] {
            var got: Int?
            let read = [UInt8](unsafeUninitializedCapacity: count) { buffer, filled in
                got = bytes.read(at: start + position, count: count, into: buffer.baseAddress!, turn: turn)
                filled = got ?? 0
            }
            guard got != nil else { throw bytes.turn == turn ? PlaybackError.unreadable : PlaybackError.interrupted }
            return read
        }

        func read(_ position: Int64, _ count: UInt32, _ buffer: UnsafeMutableRawPointer, _ read: UnsafeMutablePointer<UInt32>) -> OSStatus {
            // An MP3 is opened with a look at old tags in its last bytes. That is not worth waiting for the whole song.
            if isOpening, isMPEG, !bytes.isComplete, start + position > max(bytes.front, music) + 500_000 {
                memset(buffer, 0, Int(count))
                read.pointee = count
                return noErr
            }
            var (place, wanted) = (start + position, Int(count))
            if let jump {
                // What is asked across the seam is answered up to it, and the rest is asked for again.
                if position < jump.head { wanted = min(wanted, Int(jump.head - position)) } else { place += jump.source - jump.head }
            }
            guard let got = readAll(at: place, count: wanted, into: buffer, position: position, of: Int(count)) else {
                error = bytes.turn == turn ? PlaybackError.unreadable : PlaybackError.interrupted
                read.pointee = 0
                return kAudioFileUnspecifiedError
            }
            read.pointee = UInt32(got)
            return got < Int(count) ? kAudioFileEndOfFileError : noErr
        }

        private func readAll(at place: Int64, count: Int, into buffer: UnsafeMutableRawPointer, position: Int64, of total: Int) -> Int? {
            guard let got = bytes.read(at: place, count: count, into: buffer, turn: turn) else { return nil }
            guard got == count, count < total, let jump else { return got }
            return bytes.read(at: start + jump.source, count: total - count, into: buffer + count, turn: turn).map { got + $0 }
        }

        /// By its first bytes, because a server may send another format than the name says.
        func findType() throws -> AudioFileTypeID {
            var head = try head(at: 0)
            if head.starts(with: Array("ID3".utf8)), head.count >= 10 {
                let tag = Int64(10) + head[6..<10].reduce(0) { $0 << 7 | Int64($1 & 0x7F) }
                let after = try self.head(at: tag)
                music = tag
                // Only an MP3 may have such a tag, but some programs put it before other files too.
                if after.starts(with: Array("fLaC".utf8)) || Self.isADTS(after) { (start, head) = (tag, after) }
            }
            func has(_ text: String, at index: Int = 0) -> Bool { head.dropFirst(index).starts(with: Array(text.utf8)) }
            if has("fLaC") { return kAudioFileFLACType }
            if has("RIFF") || has("RF64") { return kAudioFileWAVEType }
            if has("ftyp", at: 4) { return kAudioFileM4AType }
            if has("FORM") { return has("AIFC", at: 8) ? kAudioFileAIFCType : kAudioFileAIFFType }
            if has("caff") { return kAudioFileCAFType }
            if Self.isADTS(head) { return kAudioFileAAC_ADTSType }
            return kAudioFileMP3Type
        }

        private static func isADTS(_ head: [UInt8]) -> Bool {
            head.count > 1 && head[0] == 0xFF && head[1] & 0xF6 == 0xF0
        }

        private func head(at position: Int64) throws -> [UInt8] {
            let head = try bytes(at: position, count: 12)
            guard position > 0 || !head.isEmpty else { throw PlaybackError.unreadable }
            return head
        }
    }
}
