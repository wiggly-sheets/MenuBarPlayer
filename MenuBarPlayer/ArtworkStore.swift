import AppKit

/// Downloads cover art once per URL and keeps it in memory.
@MainActor
final class ArtworkStore {
    static let shared = ArtworkStore()

    private var cache: [URL: NSImage] = [:]
    private var pending: [URL: Task<NSImage?, Never>] = [:]

    func seed(_ image: NSImage, for url: URL) {
        cache[url] = image
    }

    func image(for url: URL?) async -> NSImage? {
        guard let url else { return nil }
        if let cached = cache[url] { return cached }
        if let task = pending[url] { return await task.value }

        let task = Task<NSImage?, Never> { () -> NSImage? in
            guard let (data, response) = try? await URLSession.shared.data(from: url) else { return nil }
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { return nil }
            return NSImage(data: data)
        }
        pending[url] = task
        let image = await task.value
        pending[url] = nil
        cache[url] = image
        return image
    }
}
