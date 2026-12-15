import AppKit
import Foundation

/// Builds a PlaybackState from one now-playing dictionary as emitted by
/// the bundled MediaRemote helper (mediaremote-adapter.pl get|stream).
///
/// Pure and synchronous so it can be unit-tested without a live session.
enum MediaRemoteWire {
    static func queueItems(from data: Data, currentContentItemIdentifier: String?) -> [QueueItem]? {
        guard let raw = try? JSONSerialization.jsonObject(with: data),
              let dict = raw as? [String: Any],
              let items = dict["queueItems"] as? [[String: Any]] else { return nil }
        if items.isEmpty { return [] }
        guard let currentID = currentContentItemIdentifier, !currentID.isEmpty,
              let firstID = items[0]["identifier"] as? String, !firstID.isEmpty,
              firstID == currentID else { return nil }
        var result: [QueueItem] = []
        for (index, item) in items.enumerated() {
            guard let title = item["title"] as? String, !title.isEmpty else { continue }
            // Prefer the vendor's native queue index: title-less items
            // dropped upstream must not shift positions, because the
            // offset is what a queue jump sends back.
            let position = (item["index"] as? NSNumber)?.intValue ?? index
            result.append(QueueItem(
                position: position,
                title: title,
                artist: item["artist"] as? String ?? "",
                isCurrent: position == 0,
                identifier: item["identifier"] as? String
            ))
        }
        return result
    }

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
        let shuffle: Bool?
        switch double(info["shuffleMode"]) {
        case 1: shuffle = false
        case 2, 3: shuffle = true
        default: shuffle = nil
        }
        let repeatMode: RepeatMode?
        switch double(info["repeatMode"]) {
        case 1: repeatMode = .off
        case 2: repeatMode = .one
        case 3: repeatMode = .all
        default: repeatMode = nil
        }
        return PlaybackState(
            track: track,
            status: playing ? .playing : .paused,
            position: position,
            updatedAt: now,
            sourceBundleIdentifier: string(info["bundleIdentifier"])
                ?? string(info["parentApplicationBundleIdentifier"]),
            shuffle: shuffle,
            repeatMode: repeatMode
        )
    }

    /// Synthetic cache key for inline artwork. The whole joined key is
    /// percent-encoded as one path component: raw "|" separators make
    /// URL(string:) return nil, which silently dropped every cover.
    static func artworkURL(bundleIdentifier: String, contentItemIdentifier: String, title: String, artist: String) -> URL? {
        let key = [bundleIdentifier, contentItemIdentifier, title, artist].joined(separator: "|")
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove("|")
        allowed.remove("/")
        guard let encoded = key.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: "menubarplayer-artwork://artwork/\(encoded)")
    }

    /// stream wraps each update in a {type, diff, payload} envelope
    /// (empty payload means no session); get emits the payload bare.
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
/// Vendor/mediaremote-adapter. Apple gated direct MediaRemote reads in
/// macOS 15.4; the helper works because /usr/bin/perl carries the
/// entitlement the daemon still honours. Verified live on macOS 27.2.1.
///
/// Every async completion carries a generation token: toggling the source
/// off and on can never resurrect a stale test run, stream, or restart.
@MainActor
final class MediaRemoteSource: PlaybackSource {
    var supportsQueue: Bool { true }
    var supportsQueueJump: Bool { queueJumpSupported }
    let id: SourceID = .mediaRemote
    var onUpdate: ((PlaybackState?) -> Void)?
    var onError: ((String?) -> Void)?

    private let queue = DispatchQueue(label: "com.zm.menubarplayer.mediaremote")
    private var streamProcess: Process?
    private var streamPipe: Pipe?

    deinit {
        streamProcess?.terminationHandler = nil
        streamProcess?.terminate()
        streamPipe?.fileHandleForReading.readabilityHandler = nil
        try? streamPipe?.fileHandleForReading.close()
    }
    private var restartTimer: Timer?
    private var tickTimer: Timer?
    private var started = false
    private var generation = 0
    private var restartAttempts = 0
    private var buffer = Data()
    private var discardingOversizedLine = false
    private var lastRaw: [String: Any]?
    private var clearGraceTimer: Timer?
    private var lastState = PlaybackState.idle
    private var lastArtworkKey: String?
    private var continuityKey: String?
    private var continuityPos: Double = 0
    private var continuityDate: Date = .distantPast
    private var expectedSeekDate: Date?
    private var seekSupported = false
    private var stopSupported = false
    private var shuffleRepeatSupported = false
    /// True only while the elected player advertises command 131
    /// (PlayItemInPlaybackQueue); only Apple Music does today.
    private var queueJumpSupported = false
    /// Position -> content item identifier from the last queue fetch,
    /// needed for the command-131 options dictionary.
    private var queueIdentifiers: [Int: String] = [:]
    /// Last on-mode the player reported (2 albums, 3 tracks), reused when
    /// shuffle turns back on so the player's flavour is preserved.
    private var lastShuffleMode = 3

    private var helperScript: URL? {
        Bundle.main.url(forResource: "mediaremote-adapter", withExtension: "pl")
    }
    private var frameworkPath: URL? {
        Bundle.main.resourceURL?.appendingPathComponent("MediaRemoteAdapter.framework")
    }
    private var testClient: URL? {
        Bundle.main.url(forResource: "MediaRemoteAdapterTestClient", withExtension: nil)
    }
    /// Resources must really be present, including the framework binary
    /// itself, not just a constructed path.
    private var helperAvailable: Bool {
        guard let helperScript, let frameworkPath, testClient != nil else { return false }
        let binary = frameworkPath.appendingPathComponent("MediaRemoteAdapter")
        return FileManager.default.fileExists(atPath: helperScript.path)
            && FileManager.default.fileExists(atPath: binary.path)
    }

    func start() {
        guard !started else { return }
        guard helperAvailable else {
            onError?("Now Playing helper is missing or damaged — bundled resources not found.")
            return
        }
        started = true
        generation += 1
        runTest(generation: generation)
    }

    func stop() {
        started = false
        generation += 1
        restartTimer?.invalidate()
        restartTimer = nil
        tickTimer?.invalidate()
        tickTimer = nil
        clearGraceTimer?.invalidate()
        clearGraceTimer = nil
        terminateStream()
        lastRaw = nil
        queueJumpSupported = false
        queueIdentifiers = [:]
        lastArtworkKey = nil
        clearContinuity()
        buffer = Data()
        discardingOversizedLine = false
        restartAttempts = 0
        onError?(nil)
        publish(nil)
    }

    func send(_ command: PlaybackCommand) {
        guard started else { return }
        let arguments: [String]
        switch command {
        case .playPause: arguments = ["send", "2"]
        case .play: arguments = ["send", "0"]
        case .pause: arguments = ["send", "1"]
        case .stop: arguments = ["send", stopSupported ? "3" : "1"]
        case .next: arguments = ["send", "4"]
        case .previous: arguments = ["send", "5"]
        case .seek(let seconds):
            guard seekSupported else { return }
            let clamped = min(max(0, seconds), 86_400_000)
            expectedSeekDate = Date()
            let micros = Int((clamped * 1_000_000).rounded())
            arguments = ["seek", String(micros)]
        case .seekRelative:
            return
        case .playAtPosition(let position):
            // Command 131 needs both the queue offset and the content
            // item identifier; the offset alone jumps to the wrong item
            // on Apple Music. Players without 131 (Plexamp, Spotify)
            // never reach here: the capability flag stays false.
            guard queueJumpSupported, let identifier = queueIdentifiers[position] else { return }
            arguments = ["send", "131", "--offset=\(position)", "--content-id=\(identifier)"]
        case .setShuffle(let on):
            guard shuffleRepeatSupported else { return }
            arguments = ["shuffle", on ? String(lastShuffleMode) : "1"]
        case .setRepeat(let mode):
            guard shuffleRepeatSupported else { return }
            arguments = ["repeat", mode == .one ? "2" : mode == .all ? "3" : "1"]
        }
        let args = baseArguments(testClient: false) + arguments
        let gen = generation
        queue.async { [weak self] in
            Task { @MainActor in
                guard let self, self.started, self.generation == gen else { return }
                self.queue.async {
                    _ = Self.run(args, timeout: 10)
                }
            }
        }
    }

    // MARK: - Test gate

    private func runTest(generation gen: Int) {
        let args = baseArguments(testClient: true) + ["test"]
        queue.async { [weak self] in
            let status = Self.run(args, timeout: 10)
            Task { @MainActor in
                guard let self, self.started, self.generation == gen else { return }
                if status == 0 {
                    self.onError?(nil)
                    self.startStream()
                    self.startTick()
                } else {
                    self.onError?("System Now Playing helper is unavailable (test failed). Toggle the source off and on to retry.")
                    self.scheduleRetry(generation: gen)
                }
            }
        }
    }

    /// Backoff restart shared by test failure and stream death:
    /// 5s, 10s, 20s ... capped at 60s, reset once data flows again.
    private func scheduleRetry(generation gen: Int) {
        restartTimer?.invalidate()
        let delay = min(60.0, 5.0 * pow(2.0, Double(min(restartAttempts, 4))))
        restartAttempts += 1
        restartTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.started, self.generation == gen else { return }
                self.runTest(generation: gen)
            }
        }
    }

    // MARK: - Stream

    private func baseArguments(testClient includeTestClient: Bool) -> [String] {
        guard let helperScript, let frameworkPath else { return [] }
        var args = [helperScript.path, frameworkPath.path]
        if includeTestClient, let client = testClient { args.append(client.path) }
        return args
    }

    private func terminateStream() {
        streamProcess?.terminationHandler = nil
        streamProcess?.terminate()
        streamProcess = nil
        // Clearing the handler stops the fd monitor; leaving it attached to a
        // pipe whose child exited spins a thread at EOF forever.
        streamPipe?.fileHandleForReading.readabilityHandler = nil
        try? streamPipe?.fileHandleForReading.close()
        streamPipe = nil
    }

    private func startStream() {
        // Never leak a previous stream by overwriting its reference.
        terminateStream()

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = baseArguments(testClient: false) + ["stream", "--no-diff"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        let gen = generation
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            Task { @MainActor in
                guard let self, self.started, self.generation == gen else { return }
                self.append(data)
            }
        }
        process.terminationHandler = { [weak self] _ in
            Task { @MainActor in
                guard let self, self.started, self.generation == gen else { return }
                // Only the live process may clear state and schedule a
                // restart; a superseded process is ignored entirely.
                guard self.streamProcess === process else { return }
                self.terminateStream()
                self.scheduleGracefulClear(generation: gen)
                self.scheduleRetry(generation: gen)
            }
        }
        streamProcess = process
        streamPipe = pipe
        do {
            try process.run()
        } catch {
            terminateStream()
            scheduleRetry(generation: gen)
        }
    }

    private func startTick() {
        tickTimer?.invalidate()
        tickTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        tickTimer?.tolerance = 0.3
    }

    private func tick() {
        // Never extrapolate from a dead stream: no ghost tracks.
        guard streamProcess != nil else { return }
        guard let lastRaw else { return }
        guard let state = MediaRemoteWire.state(from: lastRaw, artworkURL: artworkURL(from: lastRaw, decode: false)) else {
            scheduleGracefulClear(generation: generation)
            return
        }
        publish(stabilize(state))
    }

    /// A null payload or dead stream is usually a momentary gap while the
    /// player switches tracks or the helper reconnects. Keep the last state
    /// visible for a few seconds so the UI does not flicker.
    private func scheduleGracefulClear(generation gen: Int) {
        guard clearGraceTimer == nil else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 6, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.started, self.generation == gen else { return }
                self.clearGraceTimer = nil
                self.lastRaw = nil
                self.queueJumpSupported = false
                self.queueIdentifiers = [:]
                self.clearContinuity()
                self.publish(nil)
            }
        }
        timer.tolerance = 0.5
        clearGraceTimer = timer
    }

    private func cancelGracefulClear() {
        clearGraceTimer?.invalidate()
        clearGraceTimer = nil
    }

    // MARK: - Consuming

    private func append(_ data: Data) {
        if discardingOversizedLine {
            if let newline = data.firstIndex(of: 0x0A) {
                discardingOversizedLine = false
                append(Data(data[data.index(after: newline)...]))
            }
            return
        }
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = Data(buffer[buffer.startIndex..<newline])
            buffer.removeSubrange(buffer.startIndex...newline)
            consumeLine(line)
        }
        // An oversized line (huge artwork) is dropped up to its newline
        // instead of corrupting the rest of the stream.
        if buffer.count > 32 * 1024 * 1024 {
            buffer.removeAll()
            discardingOversizedLine = true
        }
    }

    private func consumeLine(_ line: Data) {
        let text = String(data: line, encoding: .utf8)?.trimmingCharacters(in: .whitespaces) ?? ""
        guard !text.isEmpty else { return }
        if text == "null" {
            scheduleGracefulClear(generation: generation)
            return
        }
        guard let object = try? JSONSerialization.jsonObject(with: line),
              let raw = object as? [String: Any] else { return }
        var info = MediaRemoteWire.unwrapped(raw)
        let artURL = artworkURL(from: info, decode: true)
        // The base64 cover can be megabytes and is never needed after seeding.
        info.removeValue(forKey: "artworkData")
        lastRaw = info
        restartAttempts = 0
        seekSupported = Self.scrubbingSupported(info)
        stopSupported = Self.commandSupported(info, id: 3)
        shuffleRepeatSupported = Self.shuffleRepeatSupported(info)
        queueJumpSupported = Self.queueJumpSupported(info)
        if let mode = (info["shuffleMode"] as? NSNumber)?.intValue, mode == 2 || mode == 3 {
            lastShuffleMode = mode
        }
        guard let state = MediaRemoteWire.state(from: info, artworkURL: artURL) else {
            scheduleGracefulClear(generation: generation)
            return
        }
        cancelGracefulClear()
        publish(stabilize(state))
    }


    /// Shuffle/repeat exists only when the player publishes mode keys or
    /// advertises the toggle commands (ids 6/7). Sends are gated on this:
    /// MRMediaRemoteSetShuffleMode silently no-ops on players without it.
    private static func shuffleRepeatSupported(_ info: [String: Any]) -> Bool {
        if info["shuffleMode"] != nil || info["repeatMode"] != nil { return true }
        guard let commands = info["supportedCommands"] as? [[String: Any]] else { return false }
        return commands.contains { command in
            let cid = (command["id"] as? NSNumber)?.intValue ?? -1
            return cid == 6 || cid == 7
        }
    }

    /// True only when the session advertises command 131
    /// (PlayItemInPlaybackQueue) and it is enabled.
    private static func commandSupported(_ info: [String: Any], id: Int) -> Bool {
        guard let commands = info["supportedCommands"] as? [[String: Any]] else { return false }
        return commands.contains { command in
            let cid = (command["id"] as? NSNumber)?.intValue ?? -1
            guard cid == id else { return false }
            if let enabled = command["enabled"] as? NSNumber { return enabled.boolValue }
            return true
        }
    }

    private static func queueJumpSupported(_ info: [String: Any]) -> Bool {
        guard let commands = info["supportedCommands"] as? [[String: Any]] else { return false }
        return commands.contains { command in
            let cid = (command["id"] as? NSNumber)?.intValue ?? -1
            guard cid == 131 else { return false }
            if let enabled = command["enabled"] as? NSNumber { return enabled.boolValue }
            return true
        }
    }

    /// True only when the session advertises scrubbing (SeekToPlaybackPosition
    /// with CanBeControlledByScrubbing). Plexamp advertises false: sending seek
    /// anyway moves our display but not its audio.
    private static func scrubbingSupported(_ info: [String: Any]) -> Bool {
        guard let commands = info["supportedCommands"] as? [[String: Any]] else { return false }
        for command in commands {
            let cid = (command["id"] as? NSNumber)?.intValue ?? -1
            guard cid == 24, let options = command["options"] as? [String: Any] else { continue }
            let key = "kMRMediaRemoteCommandInfoCanBeControlledByScrubbingKey"
            if let flag = options[key] as? NSNumber { return flag.boolValue }
            if let flag = options[key] as? Bool { return flag }
            return false
        }
        return false
    }

    /// Decodes inline artwork once per item and seeds the shared cache, so
    /// the views can use the synthetic URL like any other source. Each key
    /// component is percent-encoded separately (with "|" itself encoded),
    /// so crafted fields cannot collide with the separator.
    private func artworkURL(from info: [String: Any], decode: Bool) -> URL? {
        let key = [
            MediaRemoteWire.string(info["bundleIdentifier"]) ?? "",
            MediaRemoteWire.string(info["contentItemIdentifier"]) ?? "",
            MediaRemoteWire.string(info["title"]) ?? "",
            MediaRemoteWire.string(info["artist"]) ?? "",
        ].joined(separator: "|")
        guard let url = MediaRemoteWire.artworkURL(
            bundleIdentifier: MediaRemoteWire.string(info["bundleIdentifier"]) ?? "",
            contentItemIdentifier: MediaRemoteWire.string(info["contentItemIdentifier"]) ?? "",
            title: MediaRemoteWire.string(info["title"]) ?? "",
            artist: MediaRemoteWire.string(info["artist"]) ?? ""
        ) else { return nil }
        guard decode else {
            return lastArtworkKey == key ? url : nil
        }
        guard key != lastArtworkKey,
              let base64 = MediaRemoteWire.string(info["artworkData"]),
              let data = Data(base64Encoded: base64),
              NSImage(data: data) != nil else {
            return lastArtworkKey == key ? url : nil
        }
        lastArtworkKey = key
        ArtworkStore.shared.seed(data: data, for: url)
        return url
    }

    /// Monotonic position continuity for timestamp-only payloads (Plexamp
    /// sends no elapsedTime, so each fresh payload computes position ~0).
    /// While the same track keeps playing, never publish a position that
    /// runs backward more than 2s behind the prediction. An explicit seek
    /// suspends the clamp for a few seconds.
    private func stabilize(_ state: PlaybackState) -> PlaybackState {
        guard let track = state.track else {
            continuityKey = nil
            return state
        }
        let key = [track.title, track.artist, track.album, state.sourceBundleIdentifier ?? ""].joined(separator: "|")
        var next = state
        let now = state.updatedAt
        if continuityKey == key {
            let seekWindow = expectedSeekDate.map { now.timeIntervalSince($0) < 4 } ?? false
            if next.isPlaying {
                let predicted = continuityPos + now.timeIntervalSince(continuityDate)
                if next.position < predicted - 2, !seekWindow {
                    next.position = predicted
                }
            } else if next.position < continuityPos - 2, !seekWindow {
                next.position = continuityPos
            }
            if let duration = track.duration {
                next.position = min(max(0, next.position), duration)
            }
        }
        continuityKey = key
        continuityPos = next.position
        continuityDate = now
        return next
    }

    private func clearContinuity() {
        continuityKey = nil
        continuityPos = 0
        continuityDate = .distantPast
        expectedSeekDate = nil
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
        // Explicit on every publish: the tick path rebuilds state without
        // supportsSeek, and nil would read as "seekable" downstream.
        next.supportsSeek = seekSupported
        if next.track == lastState.track, next.status == lastState.status, !next.isPlaying {
            next.updatedAt = lastState.updatedAt
        }
        let changed = next != lastState
        lastState = next
        if changed { onUpdate?(next) }
    }

    /// Runs a one-shot helper invocation with a hard timeout so a hung
    /// helper cannot wedge the queue forever.
    private nonisolated static func runCapture(_ arguments: [String], timeout: TimeInterval) -> Data? {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            process.terminate()
        }
        process.waitUntilExit()
        return pipe.fileHandleForReading.readDataToEndOfFile()
    }

    func fetchQueue(completion: @escaping ([QueueItem]) -> Void) {
        guard started, helperAvailable else { completion([]); return }
        let currentID = lastRaw?["contentItemIdentifier"] as? String
        let gen = generation
        let args = baseArguments(testClient: false) + ["queue"]
        queue.async { [weak self] in
            let data = Self.runCapture(args, timeout: 5)
            Task { @MainActor in
                guard let self, self.started, self.generation == gen else { return }
                let items = data.flatMap { MediaRemoteWire.queueItems(from: $0, currentContentItemIdentifier: currentID) } ?? []
                self.queueIdentifiers = Dictionary(uniqueKeysWithValues: items.compactMap { item in
                    item.identifier.map { (item.position, $0) }
                })
                completion(items)
            }
        }
    }

    private nonisolated static func run(_ arguments: [String], timeout: TimeInterval) -> Int32 {
        guard !arguments.isEmpty else { return 1 }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return 1
        }
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning {
            if Date() >= deadline {
                process.terminate()
                process.waitUntilExit()
                return -1
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return process.terminationStatus
    }
}