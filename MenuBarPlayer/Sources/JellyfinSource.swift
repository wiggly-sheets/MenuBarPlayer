import Foundation

/// Pure conversions between Jellyfin session JSON (as dictionaries
/// from JSONSerialization) and app types. One tick is 100 ns.
enum JellyfinWire {
    typealias JSONDict = [String: Any]

    static func ticksToSeconds(_ value: Any?) -> Double? {
        if let number = value as? NSNumber {
            return number.doubleValue / 10_000_000
        }
        if let text = value as? String, let ticks = Double(text) {
            return ticks / 10_000_000
        }
        return nil
    }

    static func string(_ dict: JSONDict, _ key: String) -> String? {
        guard let value = dict[key] as? String, !value.isEmpty else { return nil }
        return value
    }

    static func supportedCommands(_ session: JSONDict) -> Set<String> {
        guard let names = session["SupportedCommands"] as? [String] else { return [] }
        return Set(names)
    }

    struct RemoteCommand: Equatable {
        let name: String
        let arguments: [String: String]
    }

    static func shuffleCommand(on: Bool, supported: Set<String>) -> RemoteCommand? {
        if supported.contains("SetShuffleQueue") {
            return RemoteCommand(
                name: "SetShuffleQueue",
                arguments: ["ShuffleMode": on ? "Shuffle" : "Sorted"])
        }
        if supported.contains("SetPlaybackOrder") {
            return RemoteCommand(
                name: "SetPlaybackOrder",
                arguments: ["PlaybackOrder": on ? "Shuffle" : "Default"])
        }
        return nil
    }

    static func repeatCommand(mode: RepeatMode, supported: Set<String>) -> RemoteCommand? {
        guard supported.contains("SetRepeatMode") else { return nil }
        let name: String
        switch mode {
        case .off: name = "RepeatNone"
        case .all: name = "RepeatAll"
        case .one: name = "RepeatOne"
        }
        return RemoteCommand(name: "SetRepeatMode", arguments: ["RepeatMode": name])
    }

    /// First audio session with a now-playing item that accepts remote
    /// commands, preferring the token owner's own session.
    static func pickSession(sessions: [JSONDict], userId: String?) -> JSONDict? {
        let candidates = sessions.filter { session in
            guard let item = session["NowPlayingItem"] as? JSONDict else { return false }
            let mediaType = (item["MediaType"] as? String) ?? (item["Type"] as? String)
            guard mediaType == "Audio" else { return false }
            if let remote = session["SupportsRemoteControl"] as? NSNumber, !remote.boolValue {
                return false
            }
            return true
        }
        if let userId, let mine = candidates.first(where: { ($0["UserId"] as? String) == userId }) {
            return mine
        }
        return candidates.first
    }

    static func artworkURL(session: JSONDict, baseURL: String, token: String?) -> URL? {
        guard let token, !token.isEmpty,
              let item = session["NowPlayingItem"] as? JSONDict,
              let id = item["Id"] as? String, !id.isEmpty else { return nil }
        let trimmed = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        var url = "\(trimmed)/Items/\(id)/Images/Primary"
        if let tags = item["ImageTags"] as? JSONDict, let tag = tags["Primary"] as? String, !tag.isEmpty {
            url += "?tag=\(tag)"
        }
        url += (url.contains("?") ? "&" : "?") + "ApiKey=\(token.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? token)"
        return URL(string: url)
    }

    static func state(session: JSONDict, now: Date = Date(), artworkURL: URL? = nil) -> PlaybackState? {
        guard let item = session["NowPlayingItem"] as? JSONDict,
              let title = string(item, "Name") else { return nil }
        let playState = session["PlayState"] as? JSONDict ?? [:]
        let paused = (playState["IsPaused"] as? NSNumber)?.boolValue ?? false
        let supported = supportedCommands(session)
        let canShuffle = supported.contains("SetShuffleQueue") || supported.contains("SetPlaybackOrder")
        let shuffle: Bool?
        if canShuffle {
            switch playState["PlaybackOrder"] as? String {
            case "Shuffle": shuffle = true
            case "Default": shuffle = false
            default: shuffle = nil
            }
        } else {
            shuffle = nil
        }
        let repeatMode: RepeatMode?
        if supported.contains("SetRepeatMode") {
            switch playState["RepeatMode"] as? String {
            case "RepeatOne": repeatMode = .one
            case "RepeatAll": repeatMode = .all
            case "RepeatNone": repeatMode = .off
            default: repeatMode = nil
            }
        } else {
            repeatMode = nil
        }
        let duration = ticksToSeconds(item["RunTimeTicks"])
        return PlaybackState(
            track: Track(
                title: title,
                artist: artistName(item),
                album: string(item, "Album") ?? "",
                duration: (duration ?? 0) > 0 ? duration : nil,
                artworkURL: artworkURL),
            status: paused ? .paused : .playing,
            position: ticksToSeconds(playState["PositionTicks"]) ?? 0,
            updatedAt: now,
            sourceBundleIdentifier: nil,
            shuffle: shuffle,
            repeatMode: repeatMode)
    }

    static func artistName(_ item: JSONDict) -> String {
        if let artists = item["Artists"] as? [String], !artists.isEmpty {
            return artists.joined(separator: ", ")
        }
        if let artistItems = item["ArtistItems"] as? [JSONDict],
           let name = artistItems.first.flatMap({ string($0, "Name") }) {
            return name
        }
        return string(item, "AlbumArtist") ?? ""
    }

    struct QueueEntry {
        var id: String
        var playlistItemId: String?
    }

    static func queueEntries(session: JSONDict) -> [QueueEntry] {
        guard let queue = session["NowPlayingQueue"] as? [JSONDict] else { return [] }
        return queue.compactMap { entry in
            guard let id = string(entry, "Id") else { return nil }
            return QueueEntry(id: id, playlistItemId: string(entry, "PlaylistItemId"))
        }
    }

    static func queueItems(
        entries: [QueueEntry],
        itemsById: [String: JSONDict],
        currentPlaylistItemId: String?,
        currentItemId: String?
    ) -> [QueueItem] {
        var currentIndex = entries.firstIndex {
            $0.playlistItemId != nil && $0.playlistItemId == currentPlaylistItemId
        }
        if currentIndex == nil {
            currentIndex = entries.firstIndex { $0.id == currentItemId }
        }
        return entries.enumerated().map { index, entry in
            let item = itemsById[entry.id]
            return QueueItem(
                position: index,
                title: item.flatMap { string($0, "Name") } ?? "Unknown",
                artist: item.map(artistName) ?? "",
                isCurrent: index == currentIndex,
                identifier: entry.playlistItemId ?? entry.id)
        }
    }

    static func itemsById(_ items: [JSONDict]) -> [String: JSONDict] {
        var result: [String: JSONDict] = [:]
        for item in items {
            if let id = string(item, "Id") {
                result[id] = item
            }
        }
        return result
    }
}

/// Playback source for Jellyfin: polls the server session list and
/// remote-controls the active audio session. The access token lives
/// in the Keychain; queue rows are display-only because Jellyfin has
/// no native jump-to-item command (a PlayNow slice would drop the
/// earlier queue entries).
@MainActor
final class JellyfinSource: PlaybackSource {
    let id: SourceID = .jellyfin
    var onUpdate: ((PlaybackState?) -> Void)?
    var onError: ((String?) -> Void)?

    var supportsQueue: Bool { true }
    var supportsQueueJump: Bool { false }

    private let baseURL: String
    private let deviceID: String
    private var timer: Timer?
    private var running = false
    private var generation = 0
    private var lifecycle = 0
    private var pollingInFlight = false
    private var lastState = PlaybackState.idle
    private var lastErrorText: String?
    private var sessionId: String?
    private var userId: String?
    private var supported: Set<String> = []

    private var unreachableMessage: String {
        "Jellyfin unreachable at \(baseURL). Check the server address in Settings."
    }

    private var authMessage: String {
        "Jellyfin rejected the access token. Paste a current token in Settings."
    }

    init(baseURL: String) {
        self.baseURL = Self.trimmed(baseURL)
        if let stored = UserDefaults.standard.string(forKey: "jellyfinDeviceID"), !stored.isEmpty {
            deviceID = stored
        } else {
            let fresh = UUID().uuidString
            UserDefaults.standard.set(fresh, forKey: "jellyfinDeviceID")
            deviceID = fresh
        }
    }

    private static func trimmed(_ value: String) -> String {
        var result = value.trimmingCharacters(in: .whitespacesAndNewlines)
        while result.hasSuffix("/") {
            result.removeLast()
        }
        return result.isEmpty ? "http://127.0.0.1:8096" : result
    }

    func start() {
        guard timer == nil else { return }
        lifecycle += 1
        running = true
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
        sessionId = nil
        supported = []
        lastErrorText = nil
        onError?(nil)
        publish(nil)
    }

    func send(_ command: PlaybackCommand) {
        guard running, let sessionId else { return }
        var requests: [(path: String, method: String, body: Data?)] = []
        func playing(_ name: String, query: String = "") {
            requests.append(("/Sessions/\(sessionId)/Playing/\(name)\(query)", "POST", nil))
        }
        func remoteCommand(_ name: String, _ arguments: [String: String]) {
            let body = try? JSONSerialization.data(withJSONObject: [
                "Name": name,
                "Arguments": arguments,
            ])
            requests.append(("/Sessions/\(sessionId)/Command", "POST", body))
        }
        switch command {
        case .playPause:
            playing("PlayPause")
        case .play:
            playing("Unpause")
        case .stop:
            playing("Stop")
        case .pause:
            playing("Pause")
        case .next:
            playing("NextTrack")
        case .previous:
            playing("PreviousTrack")
        case .seek(let seconds):
            let ticks = Int64(max(0, seconds) * 10_000_000)
            playing("Seek", query: "?seekPositionTicks=\(ticks)")
        case .seekRelative:
            return
        case .setShuffle(let on):
            guard let command = JellyfinWire.shuffleCommand(on: on, supported: supported) else { return }
            remoteCommand(command.name, command.arguments)
        case .setRepeat(let mode):
            guard let command = JellyfinWire.repeatCommand(mode: mode, supported: supported) else { return }
            remoteCommand(command.name, command.arguments)
        case .playAtPosition:
            return
        }
        guard !requests.isEmpty else { return }
        let gen = generation
        Task { @MainActor [weak self] in
            guard let self else { return }
            for request in requests {
                _ = await self.fetchData(request.path, method: request.method, body: request.body)
                guard self.running, self.generation == gen else { return }
            }
            try? await Task.sleep(for: .milliseconds(300))
            guard self.running, self.generation == gen else { return }
            self.poll()
        }
    }

    func fetchQueue(completion: @escaping ([QueueItem]) -> Void) {
        guard running else {
            completion([])
            return
        }
        let token = lifecycle
        Task { @MainActor [weak self] in
            guard let self else {
                completion([])
                return
            }
            let (sessions, _) = await self.fetchSessions()
            guard self.running, self.lifecycle == token else {
                completion([])
                return
            }
            guard let sessions,
                  let session = JellyfinWire.pickSession(sessions: sessions, userId: self.userId) else {
                completion([])
                return
            }
            let entries = JellyfinWire.queueEntries(session: session)
            guard !entries.isEmpty else {
                completion([])
                return
            }
            var byId: [String: JellyfinWire.JSONDict] = [:]
            var userId = self.userId
            if userId == nil {
                userId = await self.fetchUserID()
                guard self.running, self.lifecycle == token else {
                    completion([])
                    return
                }
            }
            if let userId = userId {
                self.userId = userId
                let ids = entries.map(\.id).joined(separator: ",")
                let path = "/Items?userId=\(userId)&ids=\(ids)&fields=Artists,Album&enableImages=false&enableUserData=false"
                let (data, status) = await self.fetchData(path)
                guard self.running, self.lifecycle == token else {
                    completion([])
                    return
                }
                if let data, status == 200,
                   let object = try? JSONSerialization.jsonObject(with: data) as? JellyfinWire.JSONDict,
                   let items = object["Items"] as? [JellyfinWire.JSONDict] {
                    byId = JellyfinWire.itemsById(items)
                }
            }
            if byId.isEmpty, let full = session["NowPlayingQueueFullItems"] as? [JellyfinWire.JSONDict] {
                byId = JellyfinWire.itemsById(full)
            }
            guard self.running, self.lifecycle == token else {
                completion([])
                return
            }
            completion(JellyfinWire.queueItems(
                entries: entries,
                itemsById: byId,
                currentPlaylistItemId: session["PlaylistItemId"] as? String,
                currentItemId: (session["NowPlayingItem"] as? JellyfinWire.JSONDict)?["Id"] as? String))
        }
    }

    // MARK: - Polling

    private func poll() {
        guard running, !pollingInFlight else { return }
        pollingInFlight = true
        let token = lifecycle
        Task { @MainActor [weak self] in
            defer {
                if let self, self.lifecycle == token { self.pollingInFlight = false }
            }
            guard let self else { return }
            let (sessions, status) = await self.fetchSessions()
            guard self.running, self.lifecycle == token else { return }
            guard let sessions else {
                self.reportError(status == 401 || status == 403 ? self.authMessage : self.unreachableMessage)
                self.publish(nil)
                return
            }
            if self.userId == nil {
                self.userId = await self.fetchUserID()
                guard self.running, self.lifecycle == token else { return }
            }
            guard let session = JellyfinWire.pickSession(sessions: sessions, userId: self.userId) else {
                self.sessionId = nil
                self.supported = []
                self.reportError(nil)
                self.publish(nil)
                return
            }
            self.sessionId = session["Id"] as? String
            self.supported = JellyfinWire.supportedCommands(session)
            self.reportError(nil)
            self.publish(JellyfinWire.state(session: session, artworkURL: JellyfinWire.artworkURL(session: session, baseURL: baseURL, token: JellyfinKeychain.token())))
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

    // MARK: - HTTP

    private func fetchSessions() async -> ([JellyfinWire.JSONDict]?, Int?) {
        let (data, status) = await fetchData("/Sessions")
        guard let data, status == 200,
              let parsed = try? JSONSerialization.jsonObject(with: data) as? [JellyfinWire.JSONDict] else {
            return (nil, status)
        }
        return (parsed, status)
    }

    private func fetchUserID() async -> String? {
        let (data, status) = await fetchData("/Users/Me")
        guard let data, status == 200,
              let parsed = try? JSONSerialization.jsonObject(with: data) as? JellyfinWire.JSONDict else {
            return nil
        }
        return JellyfinWire.string(parsed, "Id")
    }

    private func fetchData(_ path: String, method: String = "GET", body: Data? = nil) async -> (Data?, Int?) {
        guard let url = URL(string: baseURL + path) else { return (nil, nil) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        request.httpMethod = method
        let token = JellyfinKeychain.token() ?? ""
        request.setValue(
            "MediaBrowser Client=\"MenuBarPlayer\", Device=\"Mac\", DeviceId=\"\(deviceID)\", Version=\"1.0.0\", Token=\"\(token)\"",
            forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        guard let (data, response) = try? await URLSession.shared.data(for: request) else {
            return (nil, nil)
        }
        return (data, (response as? HTTPURLResponse)?.statusCode)
    }
}
