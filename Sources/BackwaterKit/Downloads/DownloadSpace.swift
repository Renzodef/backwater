import Foundation

/// Music that does not fit on the device.
public struct SpaceShortage: Equatable, Sendable {
    public var needed: Int64
    /// What is free for music, without the part that other downloads are about to take.
    public var available: Int64
    /// True when the downloads before this one need all the space.
    public var isTaken: Bool

    /// Nil when it fits, or when nobody knows how much room there is. The line is what other downloads still need.
    public init?(needed: Int64, room: Int64?, line: Int64 = 0) {
        guard let room, needed > room - line else { return nil }
        self.needed = needed
        available = max(room - line, 0)
        isTaken = room > 0 && available == 0
    }

    public var missing: Int64 { needed - available }

    public var text: String {
        isTaken ? String(localized: "About \(needed.inBytes) is needed, but the downloads in progress already take all the space.")
            : String(localized: "About \(needed.inBytes) is needed, but only \(available.inBytes) is available.")
    }
}

extension Int64 {
    /// The number as the system writes sizes, for example "1.2 GB".
    public var inBytes: String { formatted(.byteCount(style: .file, spellsOutZero: false)) }
}

public enum DeviceSpace {
    /// Stays free, because the system and the app itself need some room too.
    static let reserve: Int64 = 300_000_000

    /// How many bytes of music the device has room for. Nil when the system does not say.
    public static func room(for bytes: Int64) -> Int64? {
        // A new address each time, because it remembers what it was asked before.
        let home = URL(filePath: NSHomeDirectory())
        guard let free = try? home.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity else { return nil }
        let room = Int64(free) - reserve
        #if !os(watchOS)
        // The system can delete copies that nobody needs. To find out how much that is takes it a while.
        if room < bytes, let more = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage {
            return max(room, more - reserve)
        }
        #endif
        return room
    }

    /// True for an error that says the device is full.
    public static func isFull(_ error: any Error) -> Bool {
        let error = error as NSError
        switch (error.domain, error.code) {
        case (NSPOSIXErrorDomain, Int(ENOSPC)), (NSCocoaErrorDomain, NSFileWriteOutOfSpaceError), (NSURLErrorDomain, NSURLErrorCannotWriteToFile): return true
        default: return (error.userInfo[NSUnderlyingErrorKey] as? NSError).map(isFull) ?? false
        }
    }
}
