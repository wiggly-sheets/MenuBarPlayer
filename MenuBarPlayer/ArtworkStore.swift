import AppKit

/// Downloads cover art once per URL and keeps it in memory.
///
/// Bounded: at most 64 images cached (oldest evicted), and failed lookups
/// are remembered for a minute so a bad URL is not retried on every poll.
@MainActor
final class ArtworkStore {
    static let shared = ArtworkStore()

    private static let maxEntries = 64
    private static let failureCooldown: TimeInterval = 60

    private var cache: [URL: NSImage] = [:]
    private var order: [URL] = []
    private var pending: [URL: (token: UUID, task: Task<NSImage?, Never>)] = [:]
    private var failures: [URL: Date] = [:]

    func seed(_ image: NSImage, for url: URL) {
        failures[url] = nil
        store(image, for: url)
    }

    func image(for url: URL?) async -> NSImage? {
        guard let url else { return nil }
        if let cached = cache[url] {
            touch(url)
            return cached
        }
        if let failedAt = failures[url], Date().timeIntervalSince(failedAt) < Self.failureCooldown {
            return nil
        }
        if let pending = pending[url] { return await pending.task.value }

        let task = Task<NSImage?, Never> { () -> NSImage? in
            guard let (data, response) = try? await URLSession.shared.data(from: url) else { return nil }
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { return nil }
            return NSImage(data: data)
        }
        let token = UUID()
        pending[url] = (token, task)
        let image = await task.value
        // Only clear the slot this call owns; a newer fetch for the same
        // URL must not be clobbered by a late-finishing older one.
        if pending[url]?.token == token {
            pending[url] = nil
        }
        if let image {
            failures[url] = nil
            store(image, for: url)
        } else {
            failures[url] = Date()
        }
        return image
    }

    private func store(_ image: NSImage, for url: URL) {
        if cache[url] == nil {
            order.append(url)
        } else {
            touch(url)
        }
        cache[url] = image
        while cache.count > Self.maxEntries, let oldest = order.first {
            order.removeFirst()
            cache[oldest] = nil
        }
    }

    private func touch(_ url: URL) {
        guard let index = order.firstIndex(of: url) else { return }
        order.remove(at: index)
        order.append(url)
    }
}