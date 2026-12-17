import AVFoundation
import CoreAudio
import Foundation
import os

/// Pure frequency-band mapping, so it can be unit tested without audio hardware.
enum SpectrumBands {
    static func map(magnitudes: [Float], sampleRate: Double, count: Int) -> [Float] {
        guard !magnitudes.isEmpty, sampleRate > 0, count > 0 else {
            return Array(repeating: 0, count: max(0, count))
        }
        let binWidth = sampleRate / Double(magnitudes.count * 2)
        let low = 50.0
        let high = min(12000.0, sampleRate / 2 - 100)
        guard high > low else { return Array(repeating: 0, count: count) }
        var bands: [Float] = []
        bands.reserveCapacity(count)
        func edge(_ fraction: Double) -> Double {
            low * pow(high / low, fraction)
        }
        var startBin = min(magnitudes.count - 1, max(1, Int(floor(edge(0) / binWidth))))
        for index in 0..<count {
            let nextEdgeBin = Int(floor(edge(Double(index + 1) / Double(count)) / binWidth))
            let endBin: Int
            if index == count - 1 {
                endBin = min(magnitudes.count, max(startBin + 1, nextEdgeBin + 1))
            } else {
                endBin = min(magnitudes.count - 1, max(startBin + 1, nextEdgeBin))
            }
            var peak: Float = 0
            for bin in startBin..<endBin {
                peak = max(peak, magnitudes[bin])
            }
            // Map roughly [-60 dB, 0 dB] to [0, 1].
            let decibels = 20 * log10(max(peak, 1e-6))
            bands.append(min(1, max(0, (decibels + 60) / 60)))
            if index < count - 1 {
                startBin = endBin
            }
        }
        return bands
    }
}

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
        var roots: [String] = []
        if let configured = configuredMusicDirectory() { roots.append(configured) }
        let home = NSHomeDirectory()
        if let volumes = try? FileManager.default.contentsOfDirectory(atPath: "/Volumes") {
            for volume in volumes.sorted() where !volume.hasPrefix(".") {
                roots.append("/Volumes/" + volume)
                roots.append("/Volumes/" + volume + "/Music")
            }
        }
        roots.append(contentsOf: [home + "/Music", home + "/Movies", home + "/Downloads", home])
        return roots
    }

    // shortcut: same mpd.conf locations as MPDSource; merge if a third user appears.
    private static func configuredMusicDirectory() -> String? {
        let home = NSHomeDirectory()
        let locations = [home + "/.mpdconf", home + "/.config/mpd/mpd.conf", "/opt/homebrew/etc/mpd.conf", "/usr/local/etc/mpd.conf", "/etc/mpd.conf"]
        for location in locations {
            guard let text = try? String(contentsOfFile: location, encoding: .utf8) else { continue }
            for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
                let trimmed = String(rawLine).trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("music_directory") else { continue }
                var value = trimmed.dropFirst("music_directory".count).trimmingCharacters(in: .whitespaces)
                if value.hasPrefix("\""), value.hasSuffix("\""), value.count >= 2 { value = String(value.dropFirst().dropLast()) }
                else if value.hasPrefix("'"), value.hasSuffix("'"), value.count >= 2 { value = String(value.dropFirst().dropLast()) }
                if value == "~" { return home }
                if value.hasPrefix("~/") { return home + String(value.dropFirst()) }
                return value.hasPrefix("/") ? value : nil
            }
        }
        return nil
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
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        process.arguments = arguments
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("menubarplayer-mdfind-\(UUID().uuidString)")
        FileManager.default.createFile(atPath: outputURL.path, contents: nil)
        guard let outputHandle = try? FileHandle(forWritingTo: outputURL) else { return [] }
        defer {
            try? outputHandle.close()
            try? FileManager.default.removeItem(at: outputURL)
        }
        process.standardOutput = outputHandle
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return [] }
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        if process.isRunning {
            process.terminate()
            let stopDeadline = Date().addingTimeInterval(0.5)
            while process.isRunning && Date() < stopDeadline {
                Thread.sleep(forTimeInterval: 0.02)
            }
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            return []
        }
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

private final class BoundedDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let maxBytes: Int64
    private let lock = NSLock()
    private var continuation: CheckedContinuation<URL?, Never>?
    private var pendingResult: URL?
    private var cancelled = false

    init(maxBytes: Int64) {
        self.maxBytes = maxBytes
    }

    func start(_ session: URLSession, url: URL, continuation: CheckedContinuation<URL?, Never>) {
        lock.lock()
        if cancelled {
            lock.unlock()
            continuation.resume(returning: nil)
            return
        }
        self.continuation = continuation
        lock.unlock()
        session.downloadTask(with: url).resume()
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let orphan = pendingResult
        pendingResult = nil
        lock.unlock()
        if let orphan { try? FileManager.default.removeItem(at: orphan) }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        if totalBytesWritten > maxBytes || totalBytesExpectedToWrite > maxBytes {
            downloadTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let http = downloadTask.response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else { return }
        let size = ((try? FileManager.default.attributesOfItem(atPath: location.path)[.size]) as? NSNumber)?.int64Value ?? Int64.max
        guard size <= maxBytes else { return }
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("waveform-download-\(UUID().uuidString)")
        guard (try? FileManager.default.moveItem(at: location, to: destination)) != nil else { return }
        lock.lock()
        if cancelled {
            lock.unlock()
            try? FileManager.default.removeItem(at: destination)
            return
        }
        pendingResult = destination
        lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        let result = pendingResult
        pendingResult = nil
        let wasCancelled = cancelled
        lock.unlock()
        continuation?.resume(returning: wasCancelled || error != nil ? nil : result)
        if wasCancelled, let result { try? FileManager.default.removeItem(at: result) }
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

/// Lock-protected ring buffer shared with the realtime IO proc.
///
/// Fixed storage, no allocation and no shifting on the audio thread:
/// collect() writes frames straight into the ring under a short lock.
/// take() (main queue, every 50 ms) copies out the valid range in order.
private final class SampleBox {
    private let lock = NSLock()
    private var storage = [Float](repeating: 0, count: 16384)
    private var head = 0
    private var count = 0

    func collect(_ bufferList: UnsafePointer<AudioBufferList>) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer<AudioBufferList>(mutating: bufferList))
        guard let first = buffers.first else { return }
        // The mixdown tap delivers float32 buffers.
        let frameCount = Int(first.mDataByteSize) / MemoryLayout<Float>.size
        guard frameCount > 0, frameCount <= 8192 else { return }

        lock.lock()
        for frame in 0..<frameCount {
            var value: Float = 0
            for buffer in buffers {
                guard let data = buffer.mData else { continue }
                let channel = data.assumingMemoryBound(to: Float.self)
                if frame < Int(buffer.mDataByteSize) / MemoryLayout<Float>.size {
                    value += channel[frame] / Float(buffers.count)
                }
            }
            storage[head] = value
            head = (head + 1) % storage.count
            if count < storage.count {
                count += 1
            }
        }
        lock.unlock()
    }

    func take() -> [Float] {
        lock.lock()
        defer { lock.unlock() }
        guard count > 0 else { return [] }
        let n = min(count, 4096)
        var result = [Float]()
        result.reserveCapacity(n)
        var index = (head - n + storage.count) % storage.count
        for _ in 0..<n {
            result.append(storage[index])
            index = (index + 1) % storage.count
        }
        head = 0
        count = 0
        return result
    }

    func clear() {
        _ = take()
    }
}

/// Captures the system output mix through a CoreAudio process tap and turns it
/// into spectrum bands. The tap never alters what the user hears
/// (CATapUnmuted). If the tap cannot be created the analyzer reports itself
/// unavailable and the UI falls back to an animated waveform.
@MainActor
final class SpectrumDisplay: ObservableObject {
    @Published fileprivate(set) var bands: [Float] = Array(repeating: 0, count: 16)
    @Published fileprivate(set) var isRunning = false
}

@MainActor
final class SpectrumAnalyzer: ObservableObject {
    let display = SpectrumDisplay()
    var bands: [Float] { display.bands }
    var isRunning: Bool { display.isRunning }
    @Published private(set) var waveform: [Float] = Array(repeating: 0, count: WaveformBuckets.count)

    private var waveformTrackKey = ""
    private var waveformPosition: Double = 0
    private var waveformDuration: Double?

    @Published private(set) var precomputedWaveform: [Float] = []
    @Published private(set) var precomputedTrackKey = ""
    private var precomputeRequestedPath: String?
    private var precomputeGeneration = 0
    private var precomputeTask: Task<Void, Never>?
    private var precomputeDecodeTask: Task<[Float]?, Never>?

    private let logger = Logger(subsystem: "com.zm.menubarplayer", category: "spectrum")
    private let box = SampleBox()
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private var nextTapRetryDate: Date?
    private let deviceListenerQueue = DispatchQueue(label: "com.zm.menubarplayer.spectrumdev")
    private var deviceListenerBlock: AudioObjectPropertyListenerBlock?
    private var drainTimer: Timer?
    private var sampleRate: Double = 48000
    private static let fftSize = 2048
    private static let hannWindow = makeHannWindow(count: fftSize)

    private static func makeHannWindow(count: Int) -> [Float] {
        guard count > 1 else { return count == 1 ? [1] : [] }
        return (0..<count).map {
            Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(count - 1)))
        }
    }


    /// Feeds the waveform seek bar; called from the popover's 1 s loop with
    /// the coordinator's current track and position. A new track key resets
    /// the recorded peaks.
    func notePlayback(trackKey: String, position: Double, duration: Double?) {
        if trackKey != waveformTrackKey {
            waveformTrackKey = trackKey
            waveformDuration = nil
            waveform = Array(repeating: 0, count: WaveformBuckets.count)
            precomputedWaveform = []
            precomputedTrackKey = trackKey
            precomputeRequestedPath = nil
            precomputeGeneration += 1
            precomputeTask?.cancel()
            precomputeTask = nil
            precomputeDecodeTask?.cancel()
            precomputeDecodeTask = nil
        }
        waveformPosition = position
        if let duration, duration > 0 { waveformDuration = duration }
    }

    /// Starts a one-off background decode of bucket peaks for a local
    /// file or a metadata lookup from a source without a path. Called from
    /// the popover loop; repeats for the same request are ignored, and a
    /// stale decode never publishes.
    func preparePrecompute(trackKey: String, path: String?, lookup: WaveformLookup? = nil) {
        let hasPath = !(path ?? "").isEmpty
        let hasLookup = lookup.map {
            !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } ?? false
        guard hasPath || hasLookup else {
            if !trackKey.isEmpty, trackKey != precomputedTrackKey {
                precomputedWaveform = []
                precomputedTrackKey = trackKey
                precomputeRequestedPath = nil
                precomputeGeneration += 1
                precomputeTask?.cancel()
                precomputeTask = nil
                precomputeDecodeTask?.cancel()
                precomputeDecodeTask = nil
            }
            return
        }
        let requestKey = hasPath ? path! : "lookup:" + lookup!.requestKey
        if precomputedTrackKey == trackKey, precomputeRequestedPath == requestKey { return }
        precomputedTrackKey = trackKey
        precomputeRequestedPath = requestKey
        precomputedWaveform = []
        precomputeGeneration += 1
        precomputeTask?.cancel()
        precomputeDecodeTask?.cancel()
        let generation = precomputeGeneration
        let requestedPath = hasPath ? path : nil
        let requestedLookup = hasPath ? nil : lookup
        let duration = requestedLookup?.duration ?? waveformDuration
        let resolvedRemoteURL = requestedPath?.hasPrefix("waveform-stream://") == true
            ? WaveformStreamRegistry.shared.resolve(requestedPath!)
            : nil
        let decodeTask = Task<[Float]?, Never>.detached(priority: .utility) {
            if let requestedPath {
                if let resolvedRemoteURL {
                    return await WaveformBuckets.decodePeaks(url: resolvedRemoteURL)
                }
                if requestedPath.hasPrefix("http://") || requestedPath.hasPrefix("https://") {
                    guard let remote = URL(string: requestedPath) else { return nil }
                    return await WaveformBuckets.decodePeaks(url: remote)
                }
                guard let resolved = WaveformBuckets.resolveFile(requestedPath, durationSeconds: duration) else { return nil }
                return WaveformBuckets.decodePeaks(path: resolved, isCancelled: { withUnsafeCurrentTask { $0?.isCancelled ?? false } })
            }
            guard let requestedLookup,
                  let resolved = WaveformBuckets.findLocalFile(
                    title: requestedLookup.title,
                    artist: requestedLookup.artist,
                    album: requestedLookup.album,
                    durationSeconds: requestedLookup.duration
                  ) else { return nil }
            return WaveformBuckets.decodePeaks(path: resolved, isCancelled: { withUnsafeCurrentTask { $0?.isCancelled ?? false } })
        }
        precomputeDecodeTask = decodeTask
        precomputeTask = Task { @MainActor [weak self] in
            let peaks = await decodeTask.value
            guard let self, !Task.isCancelled,
                  self.precomputeGeneration == generation, self.precomputedTrackKey == trackKey else { return }
            self.precomputeDecodeTask = nil
            if let peaks { self.precomputedWaveform = peaks }
        }
    }

    /// Drops any in-flight waveform decode, for example when the seek bar
    /// switches to Flat and decoding streams is no longer wanted.
    func cancelPrecompute() {
        guard precomputeTask != nil || precomputeDecodeTask != nil || precomputeRequestedPath != nil else { return }
        precomputeTask?.cancel()
        precomputeTask = nil
        precomputeDecodeTask?.cancel()
        precomputeDecodeTask = nil
        precomputeRequestedPath = nil
        precomputedWaveform = []
        precomputeGeneration += 1
    }

    /// Peaks to draw for a track: precomputed decode when available,
    /// else peaks recorded this session.
    func displayPeaks(trackKey: String) -> [Float] {
        if precomputedTrackKey == trackKey, !precomputedWaveform.isEmpty {
            return precomputedWaveform
        }
        return waveform
    }

    func start() {
        guard ioProcID == nil else { return }
        if let nextTapRetryDate, nextTapRetryDate > Date() { return }
        guard makeTap() else {
            logger.error("could not create the audio tap")
            nextTapRetryDate = Date().addingTimeInterval(30)
            return
        }
        nextTapRetryDate = nil
        installDeviceListenerIfNeeded()
        drainTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.drain() }
        }
        drainTimer?.tolerance = 0.01
        display.isRunning = true
    }

    func stop() {
        removeDeviceListener()
        nextTapRetryDate = nil
        drainTimer?.invalidate()
        drainTimer = nil
        Self.teardown(tapID: &tapID, aggregateID: &aggregateID, ioProcID: &ioProcID)
        box.clear()
        display.isRunning = false
        display.bands = Array(repeating: 0, count: display.bands.count)
    }

    /// Destroys every HAL object still held and resets the ids, so a
    /// partial makeTap() failure leaks nothing and a retry starts clean.
    nonisolated static func teardown(
        tapID: inout AudioObjectID,
        aggregateID: inout AudioObjectID,
        ioProcID: inout AudioDeviceIOProcID?
    ) {
        if let ioProcID, aggregateID != kAudioObjectUnknown {
            AudioDeviceStop(aggregateID, ioProcID)
            AudioDeviceDestroyIOProcID(aggregateID, ioProcID)
        }
        ioProcID = nil
        if aggregateID != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregateID)
            aggregateID = kAudioObjectUnknown
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = kAudioObjectUnknown
        }
    }

    // MARK: - Tap setup

    private func makeTap() -> Bool {
        guard let outputUID = defaultOutputDeviceUID() else { return false }

        let description = CATapDescription()
        description.name = "MenuBarPlayer Spectrum"
        let tapUUID = UUID()
        description.uuid = tapUUID
        description.isMono = true
        description.isMixdown = true
        description.isExclusive = true
        description.processes = []
        description.muteBehavior = .unmuted
        description.isPrivate = true

        var newTapID = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateProcessTap(description, &newTapID) == noErr else { return false }
        tapID = newTapID
        // Every failure past this point must destroy the tap again.
        var succeeded = false
        defer {
            if !succeeded {
                Self.teardown(tapID: &tapID, aggregateID: &aggregateID, ioProcID: &ioProcID)
            }
        }

        let composition: [String: Any] = [
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceNameKey: "MenuBarPlayer Spectrum",
            kAudioAggregateDeviceSubDeviceListKey: [
                [kAudioSubDeviceUIDKey: outputUID]
            ],
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapUIDKey: tapUUID.uuidString,
                    kAudioSubTapDriftCompensationKey: true,
                ]
            ],
            kAudioAggregateDeviceIsPrivateKey: true,
        ]

        var newAggregateID = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateAggregateDevice(composition as CFDictionary, &newAggregateID) == noErr else {
            return false
        }
        aggregateID = newAggregateID

        if let rate = nominalSampleRate(of: aggregateID) {
            sampleRate = rate
        }

        var procID: AudioDeviceIOProcID?
        let sampleBox = box
        let status = AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, nil) { _, inputData, _, _, _ in
            sampleBox.collect(inputData)
        }
        guard status == noErr, let procID else { return false }
        ioProcID = procID

        guard AudioDeviceStart(aggregateID, procID) == noErr else { return false }
        succeeded = true
        return true
    }

    // MARK: - Analysis

    private func drain() {
        let snapshot = box.take()
        if !snapshot.isEmpty, let duration = waveformDuration {
            let peak = snapshot.reduce(Float(0)) { max($0, abs($1)) }
            let updated = WaveformBuckets.recording(peaks: waveform, position: waveformPosition, duration: duration, peak: peak)
            if updated != waveform { waveform = updated }
        }
        guard let target = Self.analyze(samples: snapshot, sampleRate: sampleRate, bandCount: display.bands.count) else {
            decay()
            return
        }
        smooth(toward: target)
    }

    /// Windowed FFT bands from the latest samples, normalized so a
    /// full-scale sine maps to a full bar.
    static func analyze(samples: [Float], sampleRate: Double, bandCount: Int) -> [Float]? {
        guard samples.count >= 256 else { return nil }
        let validCount = min(samples.count, Self.fftSize)
        let window = validCount == Self.fftSize ? Self.hannWindow : Self.makeHannWindow(count: validCount)
        var input = [Float](repeating: 0, count: Self.fftSize)
        let sampleStart = samples.count - validCount
        let inputStart = Self.fftSize - validCount
        for index in 0..<validCount {
            input[inputStart + index] = samples[sampleStart + index] * window[index]
        }
        let gain = window.reduce(0, +) / Float(Self.fftSize)
        let magnitudes = Self.fftMagnitudes(input).map { gain > 0 ? $0 / gain : $0 }
        return SpectrumBands.map(magnitudes: magnitudes, sampleRate: sampleRate, count: bandCount)
    }

    /// Iterative radix-2 single-sided amplitude FFT, so an unwindowed
    /// full-scale sine has magnitude 1 at its bin. 2048 points every 50 ms
    /// costs nothing next to the audio stack and keeps this file free of
    /// Accelerate signature roulette.
    nonisolated static func fftMagnitudes(_ input: [Float]) -> [Float] {
        let n = input.count
        guard n > 1, (n & (n - 1)) == 0 else { return [] }
        var re = input
        var im = [Float](repeating: 0, count: n)

        // Bit-reversal permutation.
        var j = 0
        for i in 1..<n {
            var bit = n >> 1
            while j & bit != 0 {
                j ^= bit
                bit >>= 1
            }
            j ^= bit
            if i < j {
                re.swapAt(i, j)
                im.swapAt(i, j)
            }
        }

        var length = 2
        while length <= n {
            let angle = -2 * Double.pi / Double(length)
            let wlenRe = Float(cos(angle))
            let wlenIm = Float(sin(angle))
            for i in stride(from: 0, to: n, by: length) {
                var wRe: Float = 1
                var wIm: Float = 0
                for k in 0..<(length / 2) {
                    let uRe = re[i + k]
                    let uIm = im[i + k]
                    let vRe = re[i + k + length / 2] * wRe - im[i + k + length / 2] * wIm
                    let vIm = re[i + k + length / 2] * wIm + im[i + k + length / 2] * wRe
                    re[i + k] = uRe + vRe
                    im[i + k] = uIm + vIm
                    re[i + k + length / 2] = uRe - vRe
                    im[i + k + length / 2] = uIm - vIm
                    let nextWRe = wRe * wlenRe - wIm * wlenIm
                    let nextWIm = wRe * wlenIm + wIm * wlenRe
                    wRe = nextWRe
                    wIm = nextWIm
                }
            }
            length <<= 1
        }

        var magnitudes = [Float](repeating: 0, count: n / 2)
        for index in magnitudes.indices {
            magnitudes[index] = 2 * hypot(re[index], im[index]) / Float(n)
        }
        return magnitudes
    }

    private func smooth(toward target: [Float]) {
        let currentBands = display.bands
        var next = currentBands
        for index in target.indices {
            let current = currentBands[index]
            let goal = target[index]
            next[index] = goal > current ? current + (goal - current) * 0.85 : current + (goal - current) * 0.45
        }
        if next != currentBands { display.bands = next }
    }

    private func decay() {
        let currentBands = display.bands
        let next = currentBands.map { $0 * 0.65 }
        if next.allSatisfy({ $0 < 0.001 }) {
            let zeros = Array(repeating: Float(0), count: currentBands.count)
            if currentBands != zeros { display.bands = zeros }
        } else if next != currentBands {
            display.bands = next
        }
    }

    // MARK: - Device helpers

    private func defaultOutputDeviceUID() -> String? {
        var deviceID = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID
        ) == noErr else { return nil }
        return deviceUID(of: deviceID)
    }

    private func deviceUID(of deviceID: AudioObjectID) -> String? {
        var uid: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &uid) == noErr else { return nil }
        guard let uid else { return nil }
        return uid.takeRetainedValue() as String
    }

    private func nominalSampleRate(of deviceID: AudioObjectID) -> Double? {
        var rate: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &rate) == noErr else { return nil }
        return rate > 0 ? rate : nil
    }

    private func installDeviceListenerIfNeeded() {
        guard deviceListenerBlock == nil else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in self?.restartTapForDeviceChange() }
        }
        let status = AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject), &address, deviceListenerQueue, block
        )
        if status == noErr { deviceListenerBlock = block }
    }

    private func removeDeviceListener() {
        guard let deviceListenerBlock else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectRemovePropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject), &address, deviceListenerQueue, deviceListenerBlock
        )
        self.deviceListenerBlock = nil
    }

    private func restartTapForDeviceChange() {
        guard isRunning, ioProcID != nil else { return }
        Self.teardown(tapID: &tapID, aggregateID: &aggregateID, ioProcID: &ioProcID)
        box.clear()
        if makeTap() {
            nextTapRetryDate = nil
        } else {
            nextTapRetryDate = Date().addingTimeInterval(30)
            logger.error("audio tap failed after output switch")
            display.isRunning = false
            drainTimer?.invalidate()
            drainTimer = nil
        }
    }

    deinit {
        drainTimer?.invalidate()
        Self.teardown(tapID: &tapID, aggregateID: &aggregateID, ioProcID: &ioProcID)
    }
}
