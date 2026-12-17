import AVFoundation
import Foundation
import ImageIO
import Network

/// Pure conversions between mpv IPC property values and app types.
enum MPVWire {
    static func boolValue(_ value: Any?) -> Bool? {
        switch value {
        case let b as Bool:
            return b
        case let n as NSNumber:
            return n.boolValue
        case let s as String:
            switch s.lowercased() {
            case "inf", "yes", "true":
                return true
            case "no", "false":
                return false
            default:
                if let d = Double(s) { return d != 0 }
                return nil
            }
        default:
            return nil
        }
    }

    static func doubleValue(_ value: Any?) -> Double? {
        switch value {
        case let n as NSNumber:
            return n.doubleValue
        case let s as String:
            return Double(s)
        default:
            return nil
        }
    }

    static func intValue(_ value: Any?) -> Int? {
        switch value {
        case let n as NSNumber:
            return n.intValue
        case let s as String:
            return Int(s)
        default:
            return nil
        }
    }

    static func stringValue(_ value: Any?) -> String? {
        value as? String
    }

    private static func fileURLPath(_ raw: String) -> String? {
        if let url = URL(string: raw), url.isFileURL { return url.path }
        guard let encoded = raw.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: encoded), url.isFileURL else { return nil }
        return url.path
    }

    static func fileBasename(_ path: String) -> String {
        let decoded: String
        if path.hasPrefix("file://") {
            if let parsed = fileURLPath(path) {
                decoded = parsed
            } else {
                let stripped = String(path.dropFirst(7))
                decoded = stripped.removingPercentEncoding ?? stripped
            }
        } else {
            decoded = path.removingPercentEncoding ?? path
        }
        let last = decoded.split(separator: "/").last.map(String.init) ?? decoded
        return last.isEmpty ? decoded : last
    }

    /// Index of the entry mpv is currently playing, or -1 when none.
    static func currentIndex(playlist: [[String: Any]], playingPos: Int?, playlistPos: Int?) -> Int {
        if let playingPos, playlist.indices.contains(playingPos) { return playingPos }
        if let i = playlist.firstIndex(where: { boolValue($0["playing"]) == true }) { return i }
        if let i = playlist.firstIndex(where: { boolValue($0["current"]) == true }) { return i }
        if let playlistPos, playlist.indices.contains(playlistPos) { return playlistPos }
        return -1
    }

    static func queueItems(playlist: [[String: Any]], currentIndex: Int) -> [QueueItem] {
        playlist.enumerated().map { index, entry in
            let title = stringValue(entry["title"])
                ?? stringValue(entry["filename"]).map(fileBasename)
                ?? "Unknown"
            return QueueItem(
                position: index,
                title: title.isEmpty ? "Unknown" : title,
                artist: stringValue(entry["artist"]) ?? "",
                isCurrent: index == currentIndex)
        }
    }

    /// Local filesystem path for a plain path or file:// URL, else nil
    /// (streams and network URLs have no local file to decode).
    static func localFilePath(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        if raw.hasPrefix("/") { return raw }
        if raw.hasPrefix("file://") { return fileURLPath(raw) }
        return nil
    }

    /// Extracts embedded cover art from a local media file to a temp JPEG.
    /// Returns nil when the file has no image track or cannot be decoded.
    static func embeddedCoverURL(path: String) -> URL? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: path)))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 600, height: 600)
        guard let image = try? generator.copyCGImage(at: CMTime(seconds: 1, preferredTimescale: 600), actualTime: nil) else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mpv-cover-\(abs(path.hashValue)).jpg")
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return url
    }

    static func state(properties p: [String: Any], now: Date = Date()) -> PlaybackState? {
        let metadata = p["metadata"] as? [String: Any]
        var title = stringValue(p["media-title"]) ?? stringValue(metadata?["title"])
        if (title ?? "").isEmpty {
            title = stringValue(p["path"]).map(fileBasename)
        }
        guard let title, !title.isEmpty else { return nil }
        let pause = boolValue(p["pause"])
        let loopFile = boolValue(p["loop-file"])
        let loopPlaylist = boolValue(p["loop-playlist"])
        let repeatMode: RepeatMode?
        if loopFile == true {
            repeatMode = .one
        } else if loopPlaylist == true {
            repeatMode = .all
        } else if loopFile != nil || loopPlaylist != nil {
            repeatMode = .off
        } else {
            repeatMode = nil
        }
        return PlaybackState(
            track: Track(
                title: title,
                artist: stringValue(metadata?["artist"]) ?? "",
                album: stringValue(metadata?["album"]) ?? "",
                duration: doubleValue(p["duration"]),
                artworkURL: nil,
                localPath: localFilePath(stringValue(p["path"]))),
            status: pause == false ? .playing : .paused,
            position: doubleValue(p["time-pos"]) ?? 0,
            updatedAt: now,
            sourceBundleIdentifier: nil,
            shuffle: boolValue(p["shuffle"]),
            repeatMode: repeatMode)
    }
}

/// Playback source for mpv over its IPC unix socket (JSON lines).
/// Requires mpv started with --input-ipc-server=<socketPath>.
/// Each poll/send opens a short-lived connection, sends request_id-tagged
/// commands and collects replies until all arrive or a 3s timeout hits.
@MainActor
final class MPVSource: PlaybackSource {
    let id: SourceID
    private let displayName: String
    var onUpdate: ((PlaybackState?) -> Void)?
    var onError: ((String?) -> Void)?

    var supportsQueue: Bool { true }
    var supportsQueueJump: Bool { true }

    private let socketPath: String
    private let connQueue = DispatchQueue(label: "com.zm.menubarplayer.mpv")
    private var timer: Timer?
    private var running = false
    private var generation = 0
    private var lifecycle = 0
    private var pollingInFlight = false
    private var pollRequestedWhileInFlight = false
    private var lastState = PlaybackState.idle
    private var lastErrorText: String?
    /// Touched only on connQueue.
    private nonisolated(unsafe) var inflight: [NWConnection] = []

    private static let pollProperties = [
        "pause", "time-pos", "duration", "media-title", "metadata", "path",
        "loop-playlist", "loop-file", "shuffle",
        "playlist-count", "playlist-playing-pos", "playlist-pos",
    ]

    init(socketPath: String, id: SourceID = .mpv, displayName: String = "mpv") {
        self.socketPath = socketPath
        self.id = id
        self.displayName = displayName
    }

    func start() {
        guard timer == nil else { return }
        running = true
        lifecycle += 1
        pollingInFlight = false
        pollRequestedWhileInFlight = false
        if socketPath.isEmpty {
            reportError("\(displayName) socket path is empty. Set it in Settings.")
            return
        }
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
        timer?.tolerance = 0.3
        poll()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        running = false
        generation += 1
        lifecycle += 1
        pollingInFlight = false
        pollRequestedWhileInFlight = false
        connQueue.async { [weak self] in
            guard let self else { return }
            for connection in inflight { connection.cancel() }
            inflight.removeAll()
        }
        lastErrorText = nil
        onError?(nil)
        publish(nil)
    }

    func send(_ command: PlaybackCommand) {
        guard running else { return }
        var objects: [[String: Any]] = []
        func obj(_ command: [Any], id: Int) {
            objects.append(["command": command, "request_id": id])
        }
        switch command {
        case .playPause:
            obj(["cycle", "pause"], id: 1)
        case .play:
            obj(["set_property", "pause", false], id: 1)
        case .pause:
            obj(["set_property", "pause", true], id: 1)
        case .stop:
            obj(["stop"], id: 1)
        case .next:
            obj(["playlist-next"], id: 1)
        case .previous:
            obj(["playlist-prev"], id: 1)
        case .seek(let seconds):
            obj(["seek", max(0, seconds), "absolute"], id: 1)
        case .seekRelative:
            return
        case .setShuffle(let on):
            obj(["set_property", "shuffle", on], id: 1)
        case .setRepeat(let mode):
            switch mode {
            case .one:
                obj(["set_property", "loop-file", true], id: 1)
                obj(["set_property", "loop-playlist", false], id: 2)
            case .all:
                obj(["set_property", "loop-file", false], id: 1)
                obj(["set_property", "loop-playlist", true], id: 2)
            case .off:
                obj(["set_property", "loop-file", false], id: 1)
                obj(["set_property", "loop-playlist", false], id: 2)
            }
        case .playAtPosition(let position):
            obj(["playlist-play-index", position], id: 1)
        }
        request(objects) { _ in }
        let gen = generation
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard let self, self.running, self.generation == gen else { return }
            self.poll()
        }
    }

    func fetchQueue(completion: @escaping ([QueueItem]) -> Void) {
        guard running else {
            completion([])
            return
        }
        let token = lifecycle
        let objects: [[String: Any]] = [
            ["command": ["get_property", "playlist"], "request_id": 1],
            ["command": ["get_property", "playlist-playing-pos"], "request_id": 2],
            ["command": ["get_property", "playlist-pos"], "request_id": 3],
        ]
        request(objects, maxResponseBytes: 64 << 20) { [weak self] results in
            Task { @MainActor in
                guard let self, self.running, self.lifecycle == token else {
                    completion([])
                    return
                }
                let playlist = results[1] as? [[String: Any]] ?? []
                let current = MPVWire.currentIndex(
                    playlist: playlist,
                    playingPos: MPVWire.intValue(results[2]),
                    playlistPos: MPVWire.intValue(results[3]))
                completion(MPVWire.queueItems(playlist: playlist, currentIndex: current))
            }
        }
    }

    // MARK: - Polling

    private var coverCache: [String: URL?] = [:]

    private func embeddedArtworkURL(path: String) async -> URL? {
        if let cached = coverCache[path] { return cached }
        let url = await Task.detached(priority: .utility) { MPVWire.embeddedCoverURL(path: path) }.value
        coverCache[path] = url
        return url
    }

    private func poll() {
        guard running else { return }
        if pollingInFlight {
            pollRequestedWhileInFlight = true
            return
        }
        pollingInFlight = true
        pollRequestedWhileInFlight = false
        let token = lifecycle
        let objects: [[String: Any]] = Self.pollProperties.enumerated().map { index, name -> [String: Any] in
            ["command": ["get_property", name], "request_id": index + 1]
        }
        request(objects) { [weak self] results in
            Task { @MainActor in
                defer {
                    if let self, self.lifecycle == token {
                        self.pollingInFlight = false
                        if self.pollRequestedWhileInFlight {
                            self.pollRequestedWhileInFlight = false
                            self.poll()
                        }
                    }
                }
                guard let self, self.running, self.lifecycle == token else { return }
                if results.isEmpty {
                    self.reportUnreachable()
                    self.publish(nil)
                    return
                }
                self.reportError(nil)
                var props: [String: Any] = [:]
                for (index, name) in Self.pollProperties.enumerated() {
                    if let value = results[index + 1] {
                        props[name] = value
                    }
                }
                var state = MPVWire.state(properties: props)
                if let localPath = state?.track?.localPath {
                    state?.track?.artworkURL = await self.embeddedArtworkURL(path: localPath)
                    guard self.running, self.lifecycle == token else { return }
                }
                self.publish(state)
            }
        }
    }

    private func reportUnreachable() {
        if FileManager.default.fileExists(atPath: socketPath) {
            reportError("Cannot reach \(displayName) at \(socketPath). Is \(displayName) still running?")
        } else {
            reportError("\(displayName) socket not found at \(socketPath). Start \(displayName) with --input-ipc-server=\(socketPath).")
        }
    }

    private func reportError(_ message: String?) {
        guard message != lastErrorText else { return }
        lastErrorText = message
        onError?(message)
    }

    private func publish(_ state: PlaybackState?) {
        guard let state else {
            if lastState != .idle {
                lastState = .idle
                onUpdate?(nil)
            }
            return
        }
        let changed = state != lastState
        lastState = state
        if changed { onUpdate?(state) }
    }

    // MARK: - One-shot IPC requests (connQueue)

    /// Completion fires exactly once on connQueue with successful replies
    /// keyed by request_id; errors and timeouts leave keys absent.
    private func request(
        _ objects: [[String: Any]],
        maxResponseBytes: Int = 1_048_576,
        completion: @escaping ([Int: Any]) -> Void
    ) {
        guard !objects.isEmpty else {
            connQueue.async { completion([:]) }
            return
        }
        let expectedIDs = Set(objects.compactMap { MPVWire.intValue($0["request_id"]) })
        let path = socketPath
        connQueue.async { [weak self] in
            guard let self else {
                completion([:])
                return
            }
            let box = ReplyBox()
            let connection = NWConnection(to: NWEndpoint.unix(path: path), using: NWParameters.tcp)
            inflight.append(connection)

            func finish() {
                guard !box.done else { return }
                box.done = true
                box.timeout?.cancel()
                inflight.removeAll { $0 === connection }
                connection.cancel()
                completion(box.results)
            }

            func drain() {
                while let newline = box.buffer.firstIndex(of: 0x0A) {
                    let line = Data(box.buffer[..<newline])
                    box.buffer.removeSubrange(box.buffer.startIndex...newline)
                    guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                          let requestID = MPVWire.intValue(object["request_id"]),
                          expectedIDs.contains(requestID) else { continue }
                    box.replied.insert(requestID)
                    if object["error"] as? String == "success", let data = object["data"] {
                        box.results[requestID] = data
                    }
                }
                if expectedIDs.isSubset(of: box.replied) { finish() }
            }

            func receiveNext() {
                connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, isComplete, error in
                    if let data, !data.isEmpty {
                        box.buffer.append(data)
                        if box.buffer.count > maxResponseBytes {
                            finish()
                            return
                        }
                        drain()
                    }
                    if box.done {
                        return
                    }
                    if error != nil || isComplete {
                        finish()
                    } else {
                        receiveNext()
                    }
                }
            }

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    var payload = Data()
                    for object in objects {
                        if let line = try? JSONSerialization.data(withJSONObject: object) {
                            payload.append(line)
                            payload.append(0x0A)
                        }
                    }
                    connection.send(content: payload, completion: .contentProcessed { _ in })
                    receiveNext()
                case .failed, .cancelled:
                    finish()
                default:
                    break
                }
            }

            let timeout = DispatchWorkItem { finish() }
            box.timeout = timeout
            connQueue.asyncAfter(deadline: .now() + 3, execute: timeout)
            connection.start(queue: connQueue)
        }
    }
}

/// Mutable reply accumulator for one in-flight IPC request. Touched only
/// on the source's connection queue.
private final class ReplyBox {
    var buffer = Data()
    var results: [Int: Any] = [:]
    var replied: Set<Int> = []
    var done = false
    var timeout: DispatchWorkItem?
}
