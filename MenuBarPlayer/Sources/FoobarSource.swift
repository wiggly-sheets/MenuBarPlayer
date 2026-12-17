import Foundation

/// Pure parsers for the Beefweb plugin API used by foobar2000.
/// Beefweb conflates shuffle and repeat into one playback-order enum,
/// so at most one of the two dimensions is ever reported.
enum FoobarWire {
    static func dict(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func player(in root: [String: Any]) -> [String: Any]? {
        root["player"] as? [String: Any]
    }

    static func activeItem(in player: [String: Any]) -> [String: Any]? {
        player["activeItem"] as? [String: Any]
    }

    static func columns(in item: [String: Any]) -> [String] {
        (item["columns"] as? [Any])?.compactMap { $0 as? String } ?? []
    }

    static func double(_ value: Any?) -> Double? {
        (value as? NSNumber)?.doubleValue
    }

    static func int(_ value: Any?) -> Int? {
        (value as? NSNumber)?.intValue
    }

    static func string(_ value: Any?) -> String? {
        if let string = value as? String, !string.isEmpty { return string }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    /// The playbackOrder option: enum names plus the selected index.
    static func playbackMode(in player: [String: Any]) -> (names: [String], index: Int)? {
        let options = player["options"] as? [[String: Any]] ?? []
        guard let option = options.first(where: { ($0["id"] as? String) == "playbackOrder" }),
              let names = option["enumNames"] as? [String],
              let index = int(option["value"]) ?? int(player["playbackMode"]) else { return nil }
        return (names, index)
    }

    /// Maps the conflated Beefweb mode onto shuffle/repeat. Only one
    /// dimension is ever known: a shuffle mode leaves repeat unknown
    /// and vice versa.
    static func modeState(names: [String], index: Int) -> (shuffle: Bool?, repeatMode: RepeatMode?) {
        guard names.indices.contains(index) else { return (nil, nil) }
        let name = names[index]
        if name == "Default" { return (false, .off) }
        if name == "Repeat (track)" { return (nil, .one) }
        if name == "Repeat (playlist)" { return (nil, .all) }
        if name.hasPrefix("Shuffle") { return (true, nil) }
        if name == "Random" { return (true, nil) }
        return (nil, nil)
    }

    /// Beefweb serves current cover art at /api/artwork/current. The
    /// cache-busting query changes per track so ArtworkStore refetches;
    /// Beefweb ignores unknown query parameters.
    static func artworkURL(host: String, port: Int, player: [String: Any]) -> URL? {
        guard let item = activeItem(in: player) else { return nil }
        let cols = columns(in: item)
        let identity = cols.count > 3 && !cols[3].isEmpty ? cols[3] : cols.joined(separator: "|")
        guard !identity.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = "http"
        components.host = host
        components.port = port
        components.path = "/api/artwork/current"
        components.queryItems = [URLQueryItem(name: "f", value: identity)]
        return components.url
    }

    static func state(player: [String: Any], now: Date, artworkURL: URL? = nil) -> PlaybackState? {
        guard let item = activeItem(in: player),
              let playbackState = player["playbackState"] as? String,
              playbackState == "playing" || playbackState == "paused" else { return nil }
        let cols = columns(in: item)
        guard let title = cols.first, !title.isEmpty else { return nil }
        let duration = double(item["duration"]) ?? 0
        let mode = playbackMode(in: player).map { modeState(names: $0.names, index: $0.index) }
        return PlaybackState(
            track: Track(
                title: title,
                artist: cols.count > 1 ? cols[1] : "",
                album: cols.count > 2 ? cols[2] : "",
                duration: duration > 0 ? duration : nil,
                artworkURL: artworkURL,
                localPath: cols.count > 3 && cols[3].hasPrefix("/") ? cols[3] : nil
            ),
            status: playbackState == "playing" ? .playing : .paused,
            position: double(item["position"]) ?? 0,
            updatedAt: now,
            shuffle: mode?.shuffle,
            repeatMode: mode?.repeatMode
        )
    }

    static func playlistID(in player: [String: Any]) -> String? {
        activeItem(in: player).flatMap { string($0["playlistId"]) }
    }

    static func activeIndex(in player: [String: Any]) -> Int {
        activeItem(in: player).flatMap { int($0["index"]) } ?? -1
    }

    static func playlistIndex(in player: [String: Any]) -> Int {
        activeItem(in: player).flatMap { int($0["playlistIndex"]) } ?? -1
    }

    /// First playlist flagged current, else the one at the given index.
    static func currentPlaylist(in root: [String: Any], playlistIndex: Int) -> String? {
        let playlists = root["playlists"] as? [[String: Any]] ?? []
        if let current = playlists.first(where: { ($0["isCurrent"] as? Bool) == true }),
           let id = string(current["id"]) {
            return id
        }
        if let match = playlists.first(where: { int($0["index"]) == playlistIndex }),
           let id = string(match["id"]) {
            return id
        }
        return nil
    }

    static func queueItems(items: [[String: Any]], currentIndex: Int) -> [QueueItem] {
        items.enumerated().map { index, item in
            let cols = columns(in: item)
            return QueueItem(
                position: index,
                title: cols.first.flatMap { $0.isEmpty ? nil : $0 } ?? "Unknown",
                artist: cols.count > 1 ? cols[1] : "",
                isCurrent: index == currentIndex
            )
        }
    }

    static func playlistItems(in root: [String: Any]) -> (items: [[String: Any]], totalCount: Int)? {
        guard let container = root["playlistItems"] as? [String: Any] else { return nil }
        let items = container["items"] as? [[String: Any]] ?? []
        return (items, int(container["totalCount"]) ?? items.count)
    }
}

/// foobar2000 over the Beefweb component's HTTP API (Settings >
/// Sources). No auth. Note the macOS Beefweb build is still pending
/// upstream (v0.11); the API is implemented from its documentation
/// and parser-tested.
@MainActor
final class FoobarSource: PlaybackSource {
    /// Copies the bundled Beefweb component (built from upstream master,
    /// MIT licensed) into foobar2000's user-components folder.
    /// Returns nil on success, an error message otherwise.
    static func installBundledComponent() -> String? {
        guard let resourceURL = Bundle.main.resourceURL else {
            return "Cannot locate app resources."
        }
        let source = resourceURL.appendingPathComponent("foo_beefweb.component")
        guard FileManager.default.fileExists(atPath: source.path) else {
            return "Bundled Beefweb component not found in this build."
        }
        let dest = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/foobar2000-v2/user-components/foo_beefweb.component")
        do {
            try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: source, to: dest)
            return nil
        } catch {
            return "Install failed: \(error.localizedDescription)"
        }
    }

    let id: SourceID = .foobar
    var onUpdate: ((PlaybackState?) -> Void)?
    var onError: ((String?) -> Void)?

    var supportsQueue: Bool { true }
    var supportsQueueJump: Bool { true }

    private let host: String
    private let port: Int
    private var timer: Timer?
    private var generation = 0
    private var lifecycle = 0
    private var running = false
    private var polling = false
    private var pollRequestedWhileInFlight = false
    private var queuePlaylistID: String?
    private var lastState: PlaybackState?
    private var lastErrorText: String?
    private var lastPlaylistID: String?
    private var lastPlaylistIndex = -1
    private var lastActiveIndex = -1
    private var lastEnumNames: [String] = []
    private var lastModeIndex = -1

    init(host: String, port: Int) {
        self.host = host
        self.port = port
    }

    private var columnsQuery: String { "columns=%25title%25,%25artist%25,%25album%25,%25path%25" }

    private var unreachableMessage: String {
        "Beefweb unreachable at \(host):\(port). Install the Beefweb plugin in foobar2000 or DeaDBeeF and set host and port in Settings."
    }

    func start() {
        running = true
        lifecycle += 1
        polling = false
        pollRequestedWhileInFlight = false
        timer?.invalidate()
        poll()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
        timer?.tolerance = 0.3
    }

    func stop() {
        running = false
        polling = false
        pollRequestedWhileInFlight = false
        lifecycle += 1
        timer?.invalidate()
        timer = nil
        generation += 1
        reportError(nil)
        publish(nil)
    }

    func send(_ command: PlaybackCommand) {
        let request: (path: String, body: Data?)?
        switch command {
        case .playPause: request = ("player/play-pause", Data("{}".utf8))
        case .play: request = ("player/play", Data("{}".utf8))
        case .pause: request = ("player/pause", Data("{}".utf8))
        case .stop: request = ("player/stop", Data("{}".utf8))
        case .next: request = ("player/next", Data("{}".utf8))
        case .previous: request = ("player/previous", Data("{}".utf8))
        case .seek(let seconds):
            request = ("player", jsonBody(["position": max(0, seconds)]))
        case .seekRelative: return
        case .setShuffle(let on):
            request = modeRequest { names, current in
                if on {
                    return names.firstIndex { $0.hasPrefix("Shuffle") }
                }
                // Turning shuffle off while a repeat mode is selected
                // leaves repeat alone: the two cannot coexist anyway.
                if names.indices.contains(current), names[current].hasPrefix("Shuffle") {
                    return names.firstIndex(of: "Default")
                }
                return nil
            }
        case .setRepeat(let mode):
            request = modeRequest { names, current in
                switch mode {
                case .all: return names.firstIndex(of: "Repeat (playlist)")
                case .one: return names.firstIndex(of: "Repeat (track)")
                case .off:
                    if names.indices.contains(current), names[current].hasPrefix("Repeat") {
                        return names.firstIndex(of: "Default")
                    }
                    return nil
                }
            }
        case .playAtPosition(let position):
            guard let playlistID = queuePlaylistID ?? lastPlaylistID else { return }
            request = ("player/play/\(playlistID)/\(position)", Data("{}".utf8))
        }
        guard let request else { return }
        let gen = generation
        Task { @MainActor [weak self] in
            guard let self else { return }
            _ = await self.fetch(request.path, method: "POST", body: request.body)
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard gen == self.generation else { return }
            self.poll()
        }
    }

    /// Beefweb holds shuffle and repeat in one enum, so each write
    /// picks a single mode name; setting one dimension clears the
    /// other, which the next poll reports as unknown.
    private func modeRequest(target: ([String], Int) -> Int?) -> (path: String, body: Data?)? {
        guard !lastEnumNames.isEmpty, let index = target(lastEnumNames, lastModeIndex) else { return nil }
        return ("player", jsonBody(["options": [["id": "playbackOrder", "value": index]]]))
    }

    private func jsonBody(_ object: [String: Any]) -> Data? {
        try? JSONSerialization.data(withJSONObject: object)
    }

    func fetchQueue(completion: @escaping ([QueueItem]) -> Void) {
        guard running else {
            completion([])
            return
        }
        let token = lifecycle
        Task { @MainActor [weak self] in
            guard let self else { completion([]); return }
            let playlistsData = await self.fetch("playlists", method: "GET", body: nil)
            guard self.running, self.lifecycle == token else {
                completion([])
                return
            }
            guard let playlistsData,
                  let playlistsRoot = FoobarWire.dict(playlistsData),
                  let playlistID = FoobarWire.currentPlaylist(in: playlistsRoot, playlistIndex: self.lastPlaylistIndex) else {
                completion([])
                return
            }
            var items: [[String: Any]] = []
            var offset = 0
            var total = Int.max
            while offset < total {
                let count = 500
                let data = await self.fetch("playlists/\(playlistID)/items/\(offset):\(count)?columns=%25title%25,%25artist%25", method: "GET", body: nil)
                guard self.running, self.lifecycle == token else {
                    completion([])
                    return
                }
                guard let data,
                      let root = FoobarWire.dict(data),
                      let page = FoobarWire.playlistItems(in: root) else { break }
                items.append(contentsOf: page.items)
                total = page.totalCount
                offset += page.items.count
                if page.items.isEmpty { break }
            }
            guard self.running, self.lifecycle == token else {
                completion([])
                return
            }
            self.queuePlaylistID = playlistID
            let current = playlistID == self.lastPlaylistID ? self.lastActiveIndex : -1
            completion(FoobarWire.queueItems(items: items, currentIndex: current))
        }
    }

    private func fetch(_ path: String, method: String, body: Data?) async -> Data? {
        guard let url = URL(string: "http://\(host):\(port)/api/\(path)") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        request.httpMethod = method
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let status = (response as? HTTPURLResponse)?.statusCode,
                  (200...299).contains(status) else { return nil }
            return data
        } catch {
            return nil
        }
    }

    private func poll() {
        guard running else { return }
        if polling {
            pollRequestedWhileInFlight = true
            return
        }
        polling = true
        pollRequestedWhileInFlight = false
        generation += 1
        let gen = generation
        let token = lifecycle
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.generation == gen {
                    self.polling = false
                    if self.pollRequestedWhileInFlight {
                        self.pollRequestedWhileInFlight = false
                        self.poll()
                    }
                }
            }
            guard let data = await self.fetch("player?\(self.columnsQuery)", method: "GET", body: nil),
                  let root = FoobarWire.dict(data),
                  let player = FoobarWire.player(in: root) else {
                guard self.running, self.lifecycle == token, gen == self.generation else { return }
                self.reportError(self.unreachableMessage)
                self.publish(nil)
                return
            }
            guard self.running, self.lifecycle == token, gen == self.generation else { return }
            self.lastPlaylistID = FoobarWire.playlistID(in: player)
            self.lastPlaylistIndex = FoobarWire.playlistIndex(in: player)
            self.lastActiveIndex = FoobarWire.activeIndex(in: player)
            if let mode = FoobarWire.playbackMode(in: player) {
                self.lastEnumNames = mode.names
                self.lastModeIndex = mode.index
            }
            self.reportError(nil)
            let artworkURL = FoobarWire.artworkURL(host: self.host, port: self.port, player: player)
            self.publish(FoobarWire.state(player: player, now: Date(), artworkURL: artworkURL))
        }
    }

    private func publish(_ state: PlaybackState?) {
        if state != lastState {
            lastState = state
            onUpdate?(state)
        }
    }

    private func reportError(_ text: String?) {
        if text != lastErrorText {
            lastErrorText = text
            onError?(text)
        }
    }
}