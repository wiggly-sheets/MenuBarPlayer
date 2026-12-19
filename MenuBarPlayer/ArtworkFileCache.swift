import Foundation

/// Bounded on-disk cache for artwork fetched by a source: keeps the
/// newest files, remembers recent failures so a dead server is not
/// hammered every poll, and can delete everything on stop.
final class ArtworkFileCache {
    /// FNV-1a: stable across launches, unlike String.hashValue.
    nonisolated static func stableHash(_ value: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in value.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x0000_0100_0000_01b3
        }
        return hash
    }

    private var files: [String: URL] = [:]
    private var order: [String] = []
    private var failed: [String: Date] = [:]
    private let retryInterval: TimeInterval = 60
    private let limit = 16

    func cached(_ key: String) -> URL? {
        files[key]
    }

    /// False while the key is inside its failure backoff window.
    func shouldRetry(_ key: String) -> Bool {
        guard let date = failed[key] else { return true }
        if Date().timeIntervalSince(date) < retryInterval { return false }
        failed.removeValue(forKey: key)
        return true
    }

    func markFailed(_ key: String) {
        failed[key] = Date()
    }

    /// Writes data to a temp file and makes it the newest entry.
    func store(_ key: String, data: Data, fileExtension: String = "img") -> URL? {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("artwork-\(UUID().uuidString).\(fileExtension)")
        guard (try? data.write(to: url, options: .atomic)) != nil else {
            failed[key] = Date()
            return nil
        }
        files[key] = url
        order.removeAll { $0 == key }
        order.append(key)
        while order.count > limit {
            let oldKey = order.removeFirst()
            if let oldURL = files.removeValue(forKey: oldKey) {
                try? FileManager.default.removeItem(at: oldURL)
            }
        }
        return url
    }

    func reset(deleteFiles: Bool) {
        if deleteFiles {
            for url in files.values { try? FileManager.default.removeItem(at: url) }
        }
        files.removeAll()
        order.removeAll()
        failed.removeAll()
    }
}
