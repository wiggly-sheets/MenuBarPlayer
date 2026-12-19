import AVFoundation
import Foundation

/// Bucketed peaks behind the waveform seek bar styles. Two sources:
/// peaks recorded from live tap audio as the track plays (sections not
/// played yet stay flat — real playback history), and peaks decoded
/// ahead from a local audio file when the source provides a path.
enum WaveformBuckets {
    static let count = 160

    static func index(position: Double, duration: Double) -> Int? {
        guard duration > 0, position.isFinite, duration.isFinite else { return nil }
        let fraction = min(1, max(0, position / duration))
        return min(count - 1, Int(fraction * Double(count)))
    }

    /// Returns peaks with the bucket at position raised to peak (never lowered).
    static func recording(peaks: [Float], position: Double, duration: Double, peak: Float) -> [Float] {
        guard let idx = index(position: position, duration: duration), peaks.indices.contains(idx) else { return peaks }
        let value = min(1, max(0, peak))
        guard value > peaks[idx] else { return peaks }
        var updated = peaks
        updated[idx] = value
        return updated
    }

    /// Resolves a source-supplied path hint to a real local file.
    /// Absolute paths that exist win; relative and basename hints are
    /// tried under configured music roots, mounted volumes, and home
    /// folders, with Spotlight as a last resort. Streams and missing
    /// files return nil so callers keep session-recorded peaks.
    static func resolveFile(_ path: String, durationSeconds: Double?) -> String? {
        guard !path.isEmpty, !path.contains("://") else { return nil }
        let fm = FileManager.default
        if path.hasPrefix("/"), fm.fileExists(atPath: path) { return path }
        let roots = searchRoots()
        if !path.hasPrefix("/") {
            for root in roots {
                let candidate = root + "/" + path
                if fm.fileExists(atPath: candidate) { return candidate }
            }
        }
        let base = (path as NSString).lastPathComponent
        guard !base.isEmpty else { return nil }
        for root in roots {
            let candidate = root + "/" + base
            if fm.fileExists(atPath: candidate) { return candidate }
        }
        return spotlightMatch(base: base, durationSeconds: durationSeconds)
    }

    private static func searchRoots() -> [String] {
        let home = NSHomeDirectory()
        return MusicLibrary.baseSearchRoots() + [home + "/Movies", home + "/Downloads", home]
    }

    /// Spotlights audio files whose title or filename matches the track.
    static func metadataQuery(title: String) -> String {
        let escaped = title
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return [
            "kMDItemContentTypeTree == \"public.audio\"",
            "(kMDItemTitle == \"*\(escaped)*\"cd || kMDItemFSName == \"*\(escaped)*\"cd || kMDItemDisplayName == \"*\(escaped)*\"cd)"
        ].joined(separator: " && ")
    }

    static func durationMatches(actual: Double, expected: Double) -> Bool {
        guard expected > 0, actual.isFinite, actual > 0 else { return false }
        let tolerance = max(2.0, expected * 0.05)
        return abs(actual - expected) <= tolerance
    }

    /// Finds a local audio file for metadata-only sources such as Now
    /// Playing. Title comes from Spotlight, then duration disambiguates.
    static func findLocalFile(title: String, artist: String, album: String, durationSeconds: Double?) -> String? {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        let fm = FileManager.default
        let found = runMDFind(arguments: [metadataQuery(title: title)], timeout: 1.5)
            .filter { fm.fileExists(atPath: $0) }
        guard !found.isEmpty else { return nil }
        if let durationSeconds, durationSeconds > 0 {
            let matches = found.filter { candidate in
                guard let file = try? AVAudioFile(forReading: URL(fileURLWithPath: candidate)) else { return false }
                let seconds = Double(file.length) / file.processingFormat.sampleRate
                return durationMatches(actual: seconds, expected: durationSeconds)
            }
            guard !matches.isEmpty else { return nil }
            if matches.count == 1 { return matches.first }
            return matches.sorted {
                candidateRank($0, artist: artist, album: album) > candidateRank($1, artist: artist, album: album)
            }.first
        }
        return found.count == 1 ? found.first : nil
    }

    private static func candidateRank(_ path: String, artist: String, album: String) -> Int {
        let lower = path.lowercased()
        var score = 0
        if !artist.isEmpty, lower.contains(artist.lowercased()) { score += 2 }
        if !album.isEmpty, lower.contains(album.lowercased()) { score += 1 }
        return score
    }

    private static func runMDFind(arguments: [String], timeout: TimeInterval) -> [String] {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("menubarplayer-mdfind-\(UUID().uuidString)")
        FileManager.default.createFile(atPath: outputURL.path, contents: nil)
        guard let outputHandle = try? FileHandle(forWritingTo: outputURL) else { return [] }
        defer {
            try? outputHandle.close()
            try? FileManager.default.removeItem(at: outputURL)
        }
        let outcome = ProcessRunner.run("/usr/bin/mdfind", arguments: arguments, timeout: timeout, stdout: outputHandle)
        guard outcome.started, outcome.status != nil else { return [] }
        try? outputHandle.synchronize()
        let data = (try? Data(contentsOf: outputURL)) ?? Data()
        return (String(data: data, encoding: .utf8) ?? "")
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map(String.init)
    }

    private static func spotlightMatch(base: String, durationSeconds: Double?) -> String? {
        let found = runMDFind(arguments: ["-name", base], timeout: 1)
            .filter { FileManager.default.fileExists(atPath: $0) }
        if found.count == 1 { return found.first }
        guard found.count > 1, let durationSeconds, durationSeconds > 0 else { return nil }
        for candidate in found {
            guard let file = try? AVAudioFile(forReading: URL(fileURLWithPath: candidate)) else { continue }
            let seconds = Double(file.length) / file.processingFormat.sampleRate
            if durationMatches(actual: seconds, expected: durationSeconds) { return candidate }
        }
        return nil
    }

    /// Downloads a remote media URL to a temp file and decodes its peaks.
    /// Used for streamed sources (Plexamp) with no local file. Returns nil
    /// on any download or decode failure. Bounded by timeouts, a size cap
    /// and task cancellation.
    static func decodePeaks(url: URL) async -> [Float]? {
        guard !Task.isCancelled else { return nil }
        let maxBytes: Int64 = 128 * 1024 * 1024
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 120
        config.urlCache = nil
        let delegate = BoundedDownloadDelegate(maxBytes: maxBytes)
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let fileURL = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                delegate.start(session, url: url, continuation: continuation)
            }
        } onCancel: {
            delegate.cancel()
            session.invalidateAndCancel()
        }
        guard let fileURL, !Task.isCancelled else {
            if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
            return nil
        }
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let decodeTask = Task.detached(priority: .utility) {
            WaveformBuckets.decodePeaks(path: fileURL.path, isCancelled: { withUnsafeCurrentTask { $0?.isCancelled ?? false } })
        }
        return await withTaskCancellationHandler {
            await decodeTask.value
        } onCancel: {
            decodeTask.cancel()
        }
    }

    static func decodePeaks(path: String) -> [Float]? {
        decodePeaks(path: path, isCancelled: { false })
    }

    /// Peak per bucket decoded from a local audio file. Reads every frame
    /// so peaks inside a bucket are not missed. Nil when the file cannot be
    /// decoded or yields no audio above silence.
    static func decodePeaks(path: String, count: Int = WaveformBuckets.count, isCancelled: () -> Bool) -> [Float]? {
        guard count > 0, !isCancelled(),
              let file = try? AVAudioFile(forReading: URL(fileURLWithPath: path)),
              file.length > 0 else { return nil }
        let total = Int(file.length)
        let bufferFrames = 8192
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(bufferFrames)) else { return nil }
        var peaks = Array(repeating: Float(0), count: count)
        var frameOffset = 0
        while frameOffset < total {
            if isCancelled() { return nil }
            let requested = AVAudioFrameCount(min(bufferFrames, total - frameOffset))
            do {
                try file.read(into: buffer, frameCount: requested)
            } catch {
                return nil
            }
            let frames = Int(buffer.frameLength)
            guard frames > 0, let channelData = buffer.floatChannelData,
                  buffer.format.channelCount > 0 else { return nil }
            let channels = Int(buffer.format.channelCount)
            for channel in 0..<channels {
                let samples = channelData[channel]
                var i = 0
                while i < frames {
                    let absoluteFrame = frameOffset + i
                    let bucket = min(count - 1, Int(Double(absoluteFrame) * Double(count) / Double(total)))
                    let bucketEnd = Int(ceil(Double(bucket + 1) * Double(total) / Double(count)))
                    let end = min(frames, max(i + 1, bucketEnd - frameOffset))
                    var peak = peaks[bucket]
                    while i < end {
                        let value = abs(samples[i])
                        if value > peak { peak = value }
                        i += 1
                    }
                    peaks[bucket] = min(peak, 1)
                }
            }
            frameOffset += frames
        }
        return peaks.contains { $0 > 0 } ? peaks : nil
    }
}

@MainActor
final class WaveformStreamRegistry {
    static let shared = WaveformStreamRegistry()
    private var urls: [String: URL] = [:]
    private var handles: [URL: String] = [:]
    private var order: [String] = []
    private let limit = 16

    func register(_ url: URL) -> String {
        if let existing = handles[url] {
            if let index = order.firstIndex(of: existing) { order.remove(at: index) }
            order.append(existing)
            return existing
        }
        let handle = "waveform-stream://" + UUID().uuidString
        urls[handle] = url
        handles[url] = handle
        order.append(handle)
        while urls.count > limit, let oldest = order.first {
            order.removeFirst()
            if let oldURL = urls[oldest] { handles[oldURL] = nil }
            urls[oldest] = nil
        }
        return handle
    }

    func resolve(_ handle: String) -> URL? { urls[handle] }

    func unregister(_ handle: String) {
        guard let url = urls.removeValue(forKey: handle) else { return }
        if handles[url] == handle { handles[url] = nil }
        order.removeAll { $0 == handle }
    }

    func clear() {
        urls.removeAll()
        handles.removeAll()
        order.removeAll()
    }
}

struct WaveformLookup: Equatable, Sendable {
    let title: String
    let artist: String
    let album: String
    let duration: Double?

    init(track: Track) {
        title = track.title
        artist = track.artist
        album = track.album
        duration = track.duration
    }

    var requestKey: String {
        [title, artist, album, duration.map { String($0) } ?? ""].joined(separator: "|")
    }
}
