import AppKit

private enum ArtworkLoadError: Error {
    case tooLarge
}

/// Downloads cover art once per URL and keeps it in memory.
///
/// Bounded: at most 12 images cached (oldest evicted), and failed lookups
/// are remembered for a minute so a bad URL is not retried on every poll.
@MainActor
final class ArtworkStore {
    static let shared = ArtworkStore()

    private static let maxEntries = 12
    private static let failureCooldown: TimeInterval = 60
    nonisolated private static let maxImageBytes = 25 * 1024 * 1024

    private var cache: [URL: NSImage] = [:]
    private var order: [URL] = []
    private var pending: [URL: (token: UUID, task: Task<NSImage?, Never>)] = [:]
    private var failures: [URL: Date] = [:]
    private var thumbnails: [URL: NSImage] = [:]
    private var generation = 0
    private let loader: @Sendable (URL) async throws -> Data

    init(loader: @escaping @Sendable (URL) async throws -> Data = { try await ArtworkStore.loadData(url: $0) }) {
        self.loader = loader
    }

    func seed(_ image: NSImage, for url: URL) {
        failures[url] = nil
        store(image, for: url)
    }

    /// Seed from raw image data so the menu-bar thumbnail can be produced
    /// with a proper high-quality downsample instead of stretching the
    /// full-size image down at draw time.
    func seed(data: Data, for url: URL) {
        guard let image = Self.image(from: data, maxPixel: 600) else { return }
        failures[url] = nil
        store(image, for: url)
        if let thumb = Self.thumbnail(from: data) {
            thumbnails[url] = thumb
        }
    }

    /// Restores an inline image after clear or eviction without re-parsing
    /// when the entry is still present.
    func seedIfMissing(data: Data, for url: URL) {
        guard cache[url] == nil else {
            touch(url)
            return
        }
        seed(data: data, for: url)
    }

    func clear() {
        generation += 1
        pending.values.forEach { $0.task.cancel() }
        pending = [:]
        cache = [:]
        order = []
        thumbnails = [:]
        failures = [:]
    }

    /// 18pt menu-bar variant: downsampled once to 54px (3x), so the status
    /// item never stretches a full-size cover down and muddies it.
    func smallImage(for url: URL?) async -> NSImage? {
        guard let url else { return nil }
        if let thumb = thumbnails[url] { return thumb }
        guard let full = await image(for: url) else { return nil }
        if let thumb = thumbnails[url] { return thumb }
        let thumb = Self.thumbnail(from: full)
        thumbnails[url] = thumb
        return thumb
    }

    func image(for url: URL?) async -> NSImage? {
        guard let rawURL = url else { return nil }
        guard !Task.isCancelled else { return nil }
        let url = rawURL.scheme == "waveform-stream"
            ? (WaveformStreamRegistry.shared.resolve(rawURL.absoluteString) ?? rawURL)
            : rawURL
        if let cached = cache[url] {
            touch(url)
            return cached
        }
        if let failedAt = failures[url], Date().timeIntervalSince(failedAt) < Self.failureCooldown {
            return nil
        }
        if let inFlight = pending[url] {
            let token = inFlight.token
            let image = await inFlight.task.value
            if Task.isCancelled { return nil }
            if let cached = cache[url] {
                touch(url)
                return cached
            }
            guard self.pending[url]?.token == token else { return nil }
            return image
        }

        let token = UUID()
        let expectedGeneration = generation
        let loader = self.loader
        let task = Task<NSImage?, Never> { () -> NSImage? in
            guard !Task.isCancelled else { return nil }
            guard let data = try? await loader(url), !Task.isCancelled else { return nil }
            return Self.image(from: data, maxPixel: 600)
        }
        pending[url] = (token, task)
        let image = await task.value
        // Only the live fetch may store, but every exit path releases its
        // own slot: clear() bumps generation and removes it, and a newer
        // fetch owns its own token.
        if pending[url]?.token == token {
            pending[url] = nil
        }
        guard !Task.isCancelled, generation == expectedGeneration else { return nil }
        if let image {
            failures[url] = nil
            store(image, for: url)
        } else {
            failures[url] = Date()
            while failures.count > 128, let oldest = failures.min(by: { $0.value < $1.value })?.key {
                failures.removeValue(forKey: oldest)
            }
        }
        return image
    }

    nonisolated private static func loadData(url: URL) async throws -> Data {
        if url.isFileURL {
            return try await Task.detached(priority: .utility) {
                try Task.checkCancellation()
                let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                guard values.isRegularFile != false else { throw URLError(.fileDoesNotExist) }
                if let size = values.fileSize, size > maxImageBytes { throw ArtworkLoadError.tooLarge }
                let data = try Data(contentsOf: url, options: .mappedIfSafe)
                guard data.count <= maxImageBytes else { throw ArtworkLoadError.tooLarge }
                return data
            }.value
        }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        config.urlCache = nil
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(from: url)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        guard data.count <= maxImageBytes else { throw ArtworkLoadError.tooLarge }
        return data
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
            thumbnails[oldest] = nil
        }
    }

    private func touch(_ url: URL) {
        guard let index = order.firstIndex(of: url) else { return }
        order.remove(at: index)
        order.append(url)
    }

    static func image(from data: Data, maxPixel: Int) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: maxPixel,
                  kCGImageSourceShouldCacheImmediately: true,
              ] as CFDictionary) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }

    /// 54x54px thumbnail (18pt at 3x) via ImageIO, which area-averages
    /// when shrinking — much crisper than draw-time scaling.
    static func thumbnail(from data: Data) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 54,
                  kCGImageSourceShouldCacheImmediately: true,
              ] as CFDictionary) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: 18, height: 18))
    }

    /// Dominant saturated color of the artwork, for popover tinting.
    /// Samples a 32x32 downscale and averages pixels weighted by
    /// saturation, so colorful regions win over black/white backgrounds.
    nonisolated static func dominantColor(of image: NSImage) -> NSColor? {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let size = 32
        let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                            bytesPerRow: size * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let ctx, let data = ctx.data else { return nil }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: size, height: size))
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        var rSum = 0.0, gSum = 0.0, bSum = 0.0, wSum = 0.0
        var rAvg = 0.0, gAvg = 0.0, bAvg = 0.0, count = 0.0
        for i in 0..<(size * size) {
            let o = i * 4
            let r = Double(pixels[o]), g = Double(pixels[o + 1]), b = Double(pixels[o + 2])
            let maxC = max(r, g, b), minC = min(r, g, b)
            let sat = maxC == 0 ? 0 : (maxC - minC) / maxC
            let weight = sat * (0.25 + 0.75 * maxC / 255.0)
            rSum += r * weight; gSum += g * weight; bSum += b * weight; wSum += weight
            rAvg += r; gAvg += g; bAvg += b; count += 1
        }
        if wSum > 0.5 {
            return NSColor(srgbRed: CGFloat(rSum / wSum / 255.0), green: CGFloat(gSum / wSum / 255.0), blue: CGFloat(bSum / wSum / 255.0), alpha: 1)
        }
        guard count > 0 else { return nil }
        return NSColor(srgbRed: CGFloat(rAvg / count / 255.0), green: CGFloat(gAvg / count / 255.0), blue: CGFloat(bAvg / count / 255.0), alpha: 1)
    }

    static func thumbnail(from image: NSImage) -> NSImage {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return image
        }
        let size = 54
        let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        ctx?.interpolationQuality = .high
        ctx?.draw(cgImage, in: CGRect(x: 0, y: 0, width: size, height: size))
        guard let scaled = ctx?.makeImage() else { return image }
        return NSImage(cgImage: scaled, size: NSSize(width: 18, height: 18))
    }
}