import Foundation

public enum CacheTrimmer {
    public struct File: Equatable, Sendable {
        public var url: URL
        public var bytes: Int64
        public var lastUsed: Date

        public init(url: URL, bytes: Int64, lastUsed: Date) {
            self.url = url
            self.bytes = bytes
            self.lastUsed = lastUsed
        }
    }

    /// The files to delete, least recently used first, to bring a folder a little under its limit.
    public static func surplus(_ files: [File], limit: Int64) -> [File] {
        var total = files.reduce(0) { $0 + $1.bytes }
        guard total > limit else { return [] }
        let target = limit / 10 * 9
        var result: [File] = []
        for file in files.sorted(by: { $0.lastUsed < $1.lastUsed }) {
            guard total > target else { break }
            result.append(file)
            total -= file.bytes
        }
        return result
    }

    public static func trim(_ directory: URL, limit: Int64) {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))) ?? []
        let files = urls.map { url in
            let values = try? url.resourceValues(forKeys: keys)
            return File(url: url, bytes: Int64(values?.fileSize ?? 0), lastUsed: values?.contentModificationDate ?? .distantPast)
        }
        for file in surplus(files, limit: limit) { try? FileManager.default.removeItem(at: file.url) }
    }
}
