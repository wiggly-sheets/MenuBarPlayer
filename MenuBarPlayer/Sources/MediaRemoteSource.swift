import AppKit
import Foundation

/// Builds a `PlaybackState` from one now-playing dictionary as emitted by
/// the bundled MediaRemote helper (`mediaremote-adapter.pl get|stream`).
///
/// Pure and synchronous so it can be unit-tested without a live session.
enum MediaRemoteWire {
    static func state(from info: [String: Any], now: Date = Date(), artworkURL: URL? = nil) -> PlaybackState? {
        guard let title = string(info["title"]), !title.isEmpty else { return nil }
        let playing = bool(info["playing"]) ?? false
        let duration = double(info["duration"])
        let track = Track(
            title: title,
            artist: string(info["artist"]) ?? "",
            album: string(info["album"]) ?? "",
            duration: duration,
            artworkURL: artworkURL
        )
        var position = double(info["elapsedTime"]) ?? 0
        if playing,
           let rate = double(info["playbackRate"]), rate > 0,
           let timestamp = date(info["timestamp"]) {
            position += rate * now.timeIntervalSince(timestamp)
        }
        if let duration, duration > 0 {
            position = min(max(position, 0), duration)
        } else {
            position = max(position, 0)
        }
        return PlaybackState(
            track: track,
            status: playing ? .playing : .paused,
            position: position,
            updatedAt: now
        )
    }

    /// `stream` wraps each update in a `{type, diff, payload}` envelope
    /// (empty payload means no session); `get` emits the payload bare.
    static func unwrapped(_ object: [String: Any]) -> [String: Any] {
        if let payload = object["payload"] as? [String: Any] {
            return payload
        }
        return object
    }

    static func string(_ value: Any?) -> String? {
        if let string = value as? String { return string }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    static func double(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let string = value as? String { return Double(string) }
        return nil
    }

    static func bool(_ value: Any?) -> Bool? {
        if let flag = value as? Bool { return flag }
        if let number = value as? NSNumber { return number.boolValue }
        return nil
    }

    static func date(_ value: Any?) -> Date? {
        guard let text = string(value) else { return nil }
        if let date = ISO8601DateFormatter().date(from: text) { return date }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }
}

/// Reads every app that publishes to the system Now Playing session —
/// Plexamp, IINA, VLC, QuickTime, browsers and Apple Music — through the
/// bundled MediaRemote adapter helper, and sends transport commands back
/// through the same helper.
///
/// The helper is the BSD-licensed ungive/mediaremote-adapter, vendored in
/// `Vendor/mediaremote-adapter`. Apple gated direct MediaRemote reads in
/// macOS 15.4; the helper works because `/usr/bin/perl` carries the
/// entitlement the daemon still honours. Verified live on macOS 27.2.1.
@MainActor
final class MediaRemoteSource: PlaybackSource {
    let id: SourceID = .mediaRemote
    var onUpdate: ((PlaybackState?) -> Void)?

    private let queue = DispatchQueue(label: "com.zm.menubarplayer.mediaremote")
    private var streamProcess: Process?
    private var restartTimer: Timer?
    private var tickTimer: Timer?
    private var started = false
    private var stopping = false
    private var buffer = Data()
    private var lastRaw: [String: Any]?
    private var lastState = PlaybackState.idle
    private var lastArtworkKey: String?

    private var helperScript: URL? {
        Bundle.main.url(forResource: "mediaremote-adapter", withExtension: "pl")
    }
    private var frameworkPath: URL? {
        Bundle.main.resourceURL?.appendingPathComponent("MediaRemoteAdapter.framework")
    }
    private var testClient: URL? {
        Bundle.main.url(forResource: "MediaRemoteAdapterTestClient", withExtension: nil)
    }
    private var helperAvailable: Bool {
        helperScript != nil && frameworkPath != nil && testClient != nil
    }

    func start() {
        guard helperAvailable, !started else { return }
        started = true
        stopping = false
        let args = baseArguments(testClient: true) + ["test"]
        queue.async { [weak self] in
            let status = Self.run(args)
            Task { @MainActor in
                guard let self, self.started, !self.stopping, status == 0 else { return }
                self.startStream()
                self.startTick()
            }
        }
    }

    func stop() {
        stopping = true
        started = false
        restartTimer?.invalidate()
        restartTimer = nil
        tickTimer?.invalidate()
        tickTimer = nil
        streamProcess?.terminationHandler = nil
        streamProcess?.terminate()
        streamProcess = nil
        lastRaw = nil
        lastArtworkKey = nil
        buffer = Data()
        publish(nil)
    }

    func send(_ command: PlaybackCommand) {
        let arguments: [String]
        switch command {
        case .playPause: arguments = ["send", "2"]
        case .play: arguments = ["send", "0"]
        case .pause: arguments = ["send", "1"]
        case .next: arguments = ["send", "4"]
        case .previous: arguments = ["send", "5"]
        case .seek(let seconds):
            let micros = Int((max(0, seconds) * 1_000_000).rounded())
            arguments = ["seek", String(micros)]
        }
        let args = baseArguments(testClient: false) + arguments
        queue.async { _ = Self.run(args) }
    }

    // MARK: - Stream

    private func baseArguments(testClient includeTestClient: Bool) -> [String] {
        guard let helperScript, let frameworkPath else { return [] }
        var args = [helperScript.path, frameworkPath.path]
        if includeTestClient, let client = testClient { args.append(client.path) }
        return args
    }

    private func startStream() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = baseArguments(testClient: false) + ["stream", "--no-diff"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            Task { @MainActor in self?.append(data) }
        }
        process.terminationHandler = { [weak self] _ in
            Task { @MainActor in
                guard let self, self.started, !self.stopping else { return }
                self.streamProcess = nil
                self.scheduleRestart()
            }
        }
        streamProcess = process
        do {
            try process.run()
        } catch {
            scheduleRestart()
        }
    }

    private func scheduleRestart() {
        restartTimer?.invalidate()
        restartTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.started, !self.stopping else { return }
                self.startStream()
            }
        }
    }

    private func startTick() {
        tickTimer?.invalidate()
        tickTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        guard let lastRaw else { return }
        guard let state = MediaRemoteWire.state(from: lastRaw, artworkURL: artworkURL(from: lastRaw, decode: false)) else {
            publish(nil)
            return
        }
        publish(state)
    }

    // MARK: - Consuming

    private func append(_ data: Data) {
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = Data(buffer[buffer.startIndex..<newline])
            buffer.removeSubrange(buffer.startIndex...newline)
            consumeLine(line)
        }
        if buffer.count > 8 * 1024 * 1024 { buffer.removeAll() }
    }

    private func consumeLine(_ line: Data) {
        let text = String(data: line, encoding: .utf8)?.trimmingCharacters(in: .whitespaces) ?? ""
        guard !text.isEmpty else { return }
        if text == "null" {
            lastRaw = nil
            publish(nil)
            return
        }
        guard let object = try? JSONSerialization.jsonObject(with: line),
              let raw = object as? [String: Any] else { return }
        let info = MediaRemoteWire.unwrapped(raw)
        lastRaw = info
        guard let state = MediaRemoteWire.state(from: info, artworkURL: artworkURL(from: info, decode: true)) else {
            publish(nil)
            return
        }
        publish(state)
    }

    /// Decodes inline artwork once per item and seeds the shared cache, so
    /// the views can use the synthetic URL like any other source.
    private func artworkURL(from info: [String: Any], decode: Bool) -> URL? {
        let key = [
            MediaRemoteWire.string(info["bundleIdentifier"]) ?? "",
            MediaRemoteWire.string(info["contentItemIdentifier"]) ?? "",
            MediaRemoteWire.string(info["title"]) ?? "",
            MediaRemoteWire.string(info["artist"]) ?? "",
        ].joined(separator: "|")
        let encoded = key.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "item"
        guard let url = URL(string: "menubarplayer-artwork://\(encoded)") else { return nil }
        guard decode else {
            return lastArtworkKey == key ? url : nil
        }
        guard key != lastArtworkKey,
              let base64 = MediaRemoteWire.string(info["artworkData"]),
              let data = Data(base64Encoded: base64),
              let image = NSImage(data: data) else {
            return lastArtworkKey == key ? url : nil
        }
        lastArtworkKey = key
        ArtworkStore.shared.seed(image, for: url)
        return url
    }

    private func publish(_ state: PlaybackState?) {
        guard let state else {
            if lastState != .idle {
                lastState = .idle
                onUpdate?(nil)
            }
            return
        }
        var next = state
        if next.track == lastState.track, next.status == lastState.status, !next.isPlaying {
            next.updatedAt = lastState.updatedAt
        }
        let changed = next != lastState
        lastState = next
        if changed { onUpdate?(next) }
    }

    private nonisolated static func run(_ arguments: [String]) -> Int32 {
        guard !arguments.isEmpty else { return 1 }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        } catch {
            return 1
        }
    }
}