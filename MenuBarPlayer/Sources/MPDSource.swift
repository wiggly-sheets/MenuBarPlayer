import Foundation
import Network

/// Speaks the MPD protocol over TCP and polls it every two seconds.
///
/// Every pending request carries a deadline: a server that connects but
/// never answers must not wedge polling forever. Buffers are capped so a
/// misbehaving server cannot grow memory without bound. Failures surface
/// through onError instead of failing silently.
@MainActor
final class MPDSource: PlaybackSource {
    var supportsQueue: Bool { true }
    var supportsQueueJump: Bool { true }
    let id: SourceID = .mpd
    var onUpdate: ((PlaybackState?) -> Void)?
    var onError: ((String?) -> Void)?

    private let host: String
    private let port: UInt16
    private let queue = DispatchQueue(label: "com.zm.menubarplayer.mpd")

    private var connection: NWConnection?
    private var buffer = Data()
    private var lines: [String] = []
    private var pending: [(handler: ([String], Data?) -> Void, deadline: Date, quietError: Bool, onAbort: (() -> Void)?)] = []
    private var connected = false
    private var pollTimer: Timer?
    private var reconnect: Timer?
    private var watchdog: Timer?
    private var connectTimeout: Timer?
    private var awaitingAuth = false
    private var lastErrorText: String?
    private var lastState = PlaybackState.idle
    private var lastStatus: [String: String]?
    /// Consume suspension state while repeat-one is active (consume
    /// deletes the looping song from the playlist; see setRepeat).
    /// The saved consume value is also persisted (see
    /// suspendedConsumeKey) so an app restart mid-loop can restore it.
    private var consumeState = MPDWire.ConsumeState()
    private static let suspendedConsumeKey = "mpdSuspendedConsume"
    private var lastSong: [String: String]?
    private var artCache: [String: URL] = [:]
    private var artFailed: Set<String> = []
    private var artFetchFile: String?
    private var binaryRemaining = 0
    private var binaryData = Data()
    private var binaryOverflow = false
    private var expectBinaryNewline = false

    private static let responseTimeout: TimeInterval = 5
    private static let maxBufferBytes = 1 << 20
    private static let maxLines = 10_000
    private static let maxPending = 8
    private static let maxArtBytes = 2 << 20

    init(host: String, port: UInt16) {
        self.host = host
        self.port = port
        if let saved = UserDefaults.standard.string(forKey: Self.suspendedConsumeKey), saved != "0" {
            consumeState.saved = saved
        }
    }

    private func persistSuspendedConsume(_ value: String) {
        UserDefaults.standard.set(value, forKey: Self.suspendedConsumeKey)
    }

    private func clearPersistedSuspendedConsume() {
        UserDefaults.standard.removeObject(forKey: Self.suspendedConsumeKey)
    }

    func start() {
        guard pollTimer == nil else { return }
        guard !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            reportError("MPD host is empty. Set a host in Settings.")
            return
        }
        connect()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
        pollTimer?.tolerance = 0.3
    }

    func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
        reconnect?.invalidate()
        reconnect = nil
        watchdog?.invalidate()
        watchdog = nil
        connectTimeout?.invalidate()
        connectTimeout = nil
        connected = false
        awaitingAuth = false
        cancelPending()
        artFailed.removeAll()
        artFetchFile = nil
        connection?.cancel()
        connection = nil
        reportError(nil)
    }

    func send(_ command: PlaybackCommand) {
        switch command {
        case .playPause:
            request(lastState.isPlaying ? "pause 1" : "play")
        case .play:
            request("play")
        case .pause:
            request("pause 1")
        case .stop:
            request("stop")
        case .next:
            request("next")
        case .previous:
            request("previous")
        case .seek(let seconds):
            let clamped = min(max(0, seconds), 86_400_000)
            request(String(format: "seekcur %.3f", clamped))
        case .seekRelative:
            return
        case .setShuffle(let on):
            request(on ? "random 1" : "random 0")
        case .setRepeat(let mode):
            switch mode {
            case .off:
                request("repeat 0")
                request("single 0")
                restoreConsume()
            case .all:
                request("repeat 1")
                request("single 0")
                restoreConsume()
            case .one:
                request("repeat 1")
                request("single 1")
                // Consume mode deletes the finished song right after
                // MPD restarts it for repeat-single, so looping breaks
                // after at most one repeat. Suspend it while loop-one
                // is active; restored when cycling back to off/all.
                if consumeState.saved == nil, !consumeState.adopted, let consume = lastStatus?["consume"], consume != "0" {
                    consumeState.saved = consume
                    consumeState.suspendedConfirmed = false
                    persistSuspendedConsume(consume)
                    request("consume 0")
                }
            }
        case .playAtPosition(let pos):
            request("play \(pos)") { _, _ in }
        }
        scheduleQuickPoll()
    }

    private func restoreConsume() {
        guard let saved = consumeState.saved else { return }
        consumeState = MPDWire.ConsumeState()
        request("consume \(saved)")
        clearPersistedSuspendedConsume()
    }

    /// Suspend/restore consume from observed server state, not just
    /// from this app's own repeat taps: repeat-single may already be
    /// on (set before an update, or by another client) with consume
    /// still on, which deletes the looping song at song end.
    private func reconcileConsume(status: [String: String]) {
        let (state, action) = MPDWire.consumeReconcile(single: status["single"], consume: status["consume"], state: consumeState)
        consumeState = state
        switch action {
        case .suspend(let value):
            // Persist before sending: a crash after consume 0 lands
            // must still leave the saved value behind to restore.
            persistSuspendedConsume(value)
            request("consume 0")
        case .restore(let value):
            request("consume \(value)")
        case .adopt(let value):
            persistSuspendedConsume(value)
        case .none:
            break
        }
        // Keep the persisted value in sync with the pure state (the
        // restore above clears it; an adopted manual 0 clears it too).
        if let saved = consumeState.saved {
            persistSuspendedConsume(saved)
        } else {
            clearPersistedSuspendedConsume()
        }
    }

    // MARK: - Connection

    private func connect() {
        reconnect?.invalidate()
        reconnect = nil
        connection?.cancel()

        let endpointPort = NWEndpoint.Port(rawValue: port) ?? 6600
        let connection = NWConnection(host: NWEndpoint.Host(host), port: endpointPort, using: .tcp)
        self.connection = connection
        buffer.removeAll()
        lines.removeAll()
        cancelPending()

        connection.stateUpdateHandler = { [weak self] newState in
            Task { @MainActor in
                guard let self, self.connection === connection else { return }
                switch newState {
                case .ready:
                    self.connectTimeout?.invalidate()
                    self.connectTimeout = nil
                    self.connected = true
                    if let password = MPDKeychain.password(), !password.isEmpty {
                        self.awaitingAuth = true
                        let escaped = password
                            .replacingOccurrences(of: "\\", with: "\\\\")
                            .replacingOccurrences(of: "\"", with: "\\\"")
                            self.request("password \"\(escaped)\"") { [weak self] _, _ in
                            self?.poll()
                        }
                    } else {
                        self.awaitingAuth = false
                        self.poll()
                    }
                case .waiting(let error):
                    self.reportError("Waiting for MPD at \(self.host):\(self.port): \(error.localizedDescription)")
                case .failed, .cancelled:
                    self.disconnected()
                default:
                    break
                }
            }
        }
        connection.start(queue: queue)
        connectTimeout?.invalidate()
        connectTimeout = Timer.scheduledTimer(withTimeInterval: 10, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.connection === connection, !self.connected else { return }
                self.disconnected(message: "Timed out reaching MPD at \(self.host):\(self.port). Retrying every 15 seconds.")
            }
        }
        receive()
    }

    private func disconnected(message: String? = nil) {
        connected = false
        awaitingAuth = false
        connectTimeout?.invalidate()
        connectTimeout = nil
        cancelPending()
        artFailed.removeAll()
        artFetchFile = nil
        watchdog?.invalidate()
        watchdog = nil
        connection?.cancel()
        connection = nil
        lastState = .idle
        onUpdate?(nil)
        reportError(message ?? "Cannot reach MPD at \(host):\(port). Retrying every 15 seconds.")
        guard reconnect == nil else { return }
        reconnect = Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.reconnect = nil
                self?.connect()
            }
        }
    }

    private func receive() {
        guard let connection else { return }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, isComplete, error in
            Task { @MainActor in
                guard let self, self.connection === connection else { return }
                if let data, !data.isEmpty {
                    self.buffer.append(data)
                    self.decode()
                    if self.buffer.count > Self.maxBufferBytes {
                        self.disconnected()
                        return
                    }
                }
                if error != nil || isComplete {
                    self.disconnected()
                    return
                }
                self.receive()
            }
        }
    }

    private var ackError: String?

    private static func isAuthFailure(_ ack: String) -> Bool {
        ack.hasPrefix("ACK [3@") || ack.hasPrefix("ACK [4@")
            || ack.localizedCaseInsensitiveContains("password")
            || ack.localizedCaseInsensitiveContains("permission")
    }

    private func decode() {
        while true {
            if binaryRemaining > 0 {
                let take = min(binaryRemaining, buffer.count)
                if take == 0 { break }
                if !binaryOverflow {
                    binaryData.append(contentsOf: buffer.prefix(take))
                    if binaryData.count > Self.maxArtBytes {
                        binaryOverflow = true
                        binaryData.removeAll()
                    }
                }
                buffer.removeSubrange(buffer.startIndex..<buffer.index(buffer.startIndex, offsetBy: take))
                binaryRemaining -= take
                if binaryRemaining == 0 { expectBinaryNewline = true }
                continue
            }
            if expectBinaryNewline {
                guard let first = buffer.first else { break }
                if first == 0x0A { buffer.removeFirst() }
                expectBinaryNewline = false
                continue
            }
            guard let newline = buffer.firstIndex(of: 0x0A) else { break }
            let lineData = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            guard let line = String(data: lineData, encoding: .utf8) else { continue }
            if line == "OK" {
                ackError = nil
                finishResponse()
            } else if line.hasPrefix("ACK") {
                ackError = line
                finishResponse()
            } else if line.hasPrefix("binary:") {
                binaryRemaining = Int(line.dropFirst("binary:".count).trimmingCharacters(in: .whitespaces)) ?? 0
                binaryData.removeAll()
                binaryOverflow = false
                if binaryRemaining == 0 { expectBinaryNewline = true }
            } else {
                lines.append(line)
                if lines.count > Self.maxLines {
                    disconnected()
                    return
                }
            }
        }
    }

    private func finishResponse() {
        guard !pending.isEmpty else {
            lines.removeAll()
            binaryData.removeAll()
            binaryRemaining = 0
            binaryOverflow = false
            expectBinaryNewline = false
            return
        }
        watchdog?.invalidate()
        watchdog = nil
        let entry = pending.removeFirst()
        let answer = lines
        lines.removeAll()
        let binary = binaryOverflow || binaryData.isEmpty ? nil : binaryData
        binaryData.removeAll()
        binaryRemaining = 0
        binaryOverflow = false
        expectBinaryNewline = false
        if let ackError {
            if awaitingAuth {
                awaitingAuth = false
                self.ackError = nil
                entry.onAbort?()
                disconnected(message: "MPD rejected the password. Check the password in Settings; retrying every 15 seconds.")
                return
            }
            if !entry.quietError {
                reportError(ackError)
            }
            self.ackError = nil
        } else if awaitingAuth {
            awaitingAuth = false
        }
        entry.handler(answer, binary)
        armWatchdog()
    }

    /// Fires when the oldest pending request passes its deadline with no
    /// matching response; the connection is treated as dead.
    private func armWatchdog() {
        watchdog?.invalidate()
        watchdog = nil
        guard let oldest = pending.first else { return }
        let delay = max(0.1, oldest.deadline.timeIntervalSinceNow)
        watchdog = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.connected, !self.pending.isEmpty else { return }
                if Date() >= self.pending[0].deadline {
                    self.disconnected()
                }
            }
        }
    }

    // MARK: - Commands

    private func request(_ command: String, quietError: Bool = false, then handler: (([String], Data?) -> Void)? = nil, onAbort: (() -> Void)? = nil) {
        guard connected, let connection, pending.count < Self.maxPending else { return }
        pending.append((handler ?? { _, _ in }, Date().addingTimeInterval(Self.responseTimeout), quietError, onAbort))
        armWatchdog()
        connection.send(content: Data((command + "\n").utf8), completion: .contentProcessed { _ in })
    }

    /// Drops every in-flight request and lets abort-aware callers finish.
    private func cancelPending() {
        let entries = pending
        pending.removeAll()
        for entry in entries {
            entry.onAbort?()
        }
    }

    private func poll() {
        guard connected, !awaitingAuth, pending.isEmpty else { return }
        request("status") { [weak self] statusLines, _ in
            guard let self else { return }
            self.request("currentsong") { [weak self] songLines, _ in
                guard let self else { return }
                self.apply(status: MPDWire.parse(statusLines), song: MPDWire.parse(songLines))
            }
        }
    }

    /// Finds a relative MPD file under a discovered music root: the
    /// music_directory parsed from standard mpd.conf locations first,
    /// then every mounted volume (root and /Music), then ~/Music.
    /// Returns the first existing path, or nil (session peaks fallback).
    private static func resolveMusicFile(_ file: String) -> String? {
        var roots: [String] = []
        if let configured = configuredMusicDirectory() {
            roots.append(configured)
        }
        let fm = FileManager.default
        if let volumes = try? fm.contentsOfDirectory(atPath: "/Volumes") {
            for volume in volumes.sorted() {
                let base = "/Volumes/" + volume
                roots.append(base)
                roots.append(base + "/Music")
            }
        }
        roots.append(fm.homeDirectoryForCurrentUser.path + "/Music")
        for root in roots {
            let candidate = root + "/" + file
            if fm.fileExists(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    private static func configuredMusicDirectory() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            home + "/.mpdconf",
            home + "/.config/mpd/mpd.conf",
            "/opt/homebrew/etc/mpd.conf",
            "/usr/local/etc/mpd.conf",
            "/etc/mpd.conf"
        ]
        for path in candidates {
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
            for line in text.components(separatedBy: "\n") {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("music_directory") else { continue }
                var value = trimmed.dropFirst("music_directory".count).trimmingCharacters(in: .whitespaces)
                if value.hasPrefix("\"") { value = String(value.dropFirst()) }
                if value.hasSuffix("\"") { value = String(value.dropLast()) }
                guard !value.isEmpty else { continue }
                if value == "~" { return home }
                if value.hasPrefix("~/") { return home + String(value.dropFirst()) }
                return value.hasPrefix("/") ? value : nil
            }
        }
        return nil
    }

    private func apply(status: [String: String], song: [String: String]) {
        if !status.isEmpty { reportError(nil) }
        lastStatus = status
        reconcileConsume(status: status)
        lastSong = song
        let file = song["file"]
        if let file {
            fetchArtworkIfNeeded(file: file)
        }
        var state = MPDWire.state(status: status, song: song, artworkURL: file.flatMap { artCache[$0] })
        // A file path on a remote MPD host does not exist on this Mac.
        if host == "127.0.0.1" || host == "localhost",
           state.track?.localPath == nil,
           let file, !file.isEmpty, !file.hasPrefix("/") {
            state.track?.localPath = Self.resolveMusicFile(file)
        }
        if host != "127.0.0.1", host != "localhost" {
            state.track?.localPath = nil
        }
        // Compare ignoring updatedAt: a fresh timestamp alone is not a
        // change, and must not steal arbitration from other sources.
        guard let published = MPDWire.publishedState(previous: lastState, candidate: state) else { return }
        state = published
        lastState = state
        onUpdate?(state.track == nil && state.status == .stopped ? nil : state)
    }

    // MARK: - Album art (readpicture, then albumart)

    private func fetchArtworkIfNeeded(file: String) {
        guard connected, pending.isEmpty, artFetchFile == nil,
              MPDWire.shouldFetchArtwork(file: file, cached: artCache[file] != nil, failedFiles: artFailed) else { return }
        artFetchFile = file
        fetchChunk(file: file, command: .readPicture, offset: 0, collected: Data())
    }

    private func fetchChunk(
        file: String,
        command: MPDWire.ArtworkCommand,
        offset: Int,
        collected: Data
    ) {
        // Missing embedded art and missing cover files both answer ACK;
        // neither is a playback error.
        request(MPDWire.artworkCommand(command, file: file, offset: offset), quietError: true) { [weak self] lines, binary in
            guard let self else { return }
            switch MPDWire.artworkAction(
                command: command,
                responseLines: lines,
                binary: binary,
                collected: collected,
                maxBytes: Self.maxArtBytes
            ) {
            case .request(let next, let nextOffset, let data):
                self.fetchChunk(file: file, command: next, offset: nextOffset, collected: data)
            case .failed:
                self.artFetchFile = nil
                self.artFailed.insert(file)
            case .complete(let data):
                self.artFetchFile = nil
                guard let url = Self.writeArtwork(data, forFile: file) else {
                    self.artFailed.insert(file)
                    return
                }
                if self.artCache.count >= 32, let evict = self.artCache.keys.first {
                    self.artCache.removeValue(forKey: evict)
                }
                self.artCache[file] = url
                self.artFailed.remove(file)
                if let status = self.lastStatus, let song = self.lastSong, song["file"] == file {
                    self.apply(status: status, song: song)
                }
            }
        }
    }

    private static func writeArtwork(_ data: Data, forFile file: String) -> URL? {
        guard let ext = MPDWire.artworkExtension(for: data) else { return nil }
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in file.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x0000_0100_0000_01b3
        }
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MenuBarPlayerArtwork", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent(String(format: "%016llx.%@", hash, ext))
            if !FileManager.default.fileExists(atPath: url.path) {
                try data.write(to: url, options: .atomic)
            }
            return url
        } catch {
            return nil
        }
    }

    func fetchQueue(completion: @escaping ([QueueItem]) -> Void) {
        fetchQueue(completion: completion, attempts: 0)
    }

    private func fetchQueue(completion: @escaping ([QueueItem]) -> Void, attempts: Int) {
        guard connected else { completion([]); return }
        // playlistinfo shares the serial request queue with the poll;
        // request() drops silently when it is full, so retry briefly
        // instead of leaving the panel empty forever.
        guard pending.count < Self.maxPending else {
            if attempts < 20 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                    self?.fetchQueue(completion: completion, attempts: attempts + 1)
                }
            } else {
                completion([])
            }
            return
        }
        let current = lastStatus?["song"].flatMap { Int($0) } ?? lastStatus?["songpos"].flatMap { Int($0) }
        request("playlistinfo", then: { lines, _ in
            completion(MPDWire.queueItems(from: lines, currentPosition: current))
        }, onAbort: {
            completion([])
        })
    }

    private func scheduleQuickPoll() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            self.poll()
        }
    }

    private func reportError(_ message: String?) {
        guard message != lastErrorText else { return }
        lastErrorText = message
        onError?(message)
    }
}