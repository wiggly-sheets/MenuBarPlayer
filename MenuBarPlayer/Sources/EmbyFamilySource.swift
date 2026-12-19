import Foundation

/// Wire rules shared by Jellyfin and Emby. Both use the same session
/// JSON lineage (one tick is 100 ns); the per-server types keep only
/// their genuine differences.
enum EmbyFamilyWire {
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

    /// Ids arrive as strings or numbers (PlaylistItemId especially).
    static func idString(_ value: Any?) -> String? {
        if let text = value as? String, !text.isEmpty {
            return text
        }
        if let number = value as? NSNumber {
            return number.stringValue
        }
        return nil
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
    /// commands, preferring the token owner's own session when known.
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

    static func artworkURL(session: JSONDict, baseURL: String, token: String?, tokenKey: String) -> URL? {
        guard let token, !token.isEmpty,
              let item = session["NowPlayingItem"] as? JSONDict,
              let id = item["Id"] as? String, !id.isEmpty else { return nil }
        let trimmed = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        var url = "\(trimmed)/Items/\(id)/Images/Primary"
        if let tags = item["ImageTags"] as? JSONDict, let tag = tags["Primary"] as? String, !tag.isEmpty {
            url += "?tag=\(tag)"
        }
        url += (url.contains("?") ? "&" : "?") + "\(tokenKey)=\(token.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? token)"
        return URL(string: url)
    }

    static func state(
        session: JSONDict,
        now: Date = Date(),
        artworkURL: URL? = nil,
        readsShuffleFlag: Bool
    ) -> PlaybackState? {
        guard let item = session["NowPlayingItem"] as? JSONDict,
              let title = string(item, "Name") else { return nil }
        let playState = session["PlayState"] as? JSONDict ?? [:]
        let paused = (playState["IsPaused"] as? NSNumber)?.boolValue ?? false
        let supported = supportedCommands(session)
        let canShuffle = supported.contains("SetShuffleQueue") || supported.contains("SetPlaybackOrder")
        var shuffle: Bool?
        if canShuffle {
            if readsShuffleFlag, let flag = playState["Shuffle"] as? NSNumber {
                shuffle = flag.boolValue
            }
            switch playState["PlaybackOrder"] as? String {
            case "Shuffle": shuffle = true
            case "Default": shuffle = false
            default: break
            }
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
        /// The queue row itself when the server embedded metadata.
        var inline: JSONDict?

        init(id: String, playlistItemId: String?, inline: JSONDict? = nil) {
            self.id = id
            self.playlistItemId = playlistItemId
            self.inline = inline
        }
    }

    static func queueItems(
        entries: [QueueEntry],
        itemsById: [String: JSONDict],
        currentIndex: Int?
    ) -> [QueueItem] {
        entries.enumerated().map { index, entry in
            let item = itemsById[entry.id]
            return QueueItem(
                position: index,
                title: item.flatMap { string($0, "Name") } ?? "Unknown",
                artist: item.map(artistName) ?? "",
                isCurrent: index == currentIndex,
                identifier: entry.playlistItemId ?? entry.id)
        }
    }

    static func itemsById(_ items: [JSONDict], id: (JSONDict) -> String?) -> [String: JSONDict] {
        var result: [String: JSONDict] = [:]
        for item in items {
            if let id = id(item) {
                result[id] = item
            }
        }
        return result
    }
}

/// Shared session polling and HTTP handling for the Jellyfin/Emby family.
/// Subclasses supply the server-specific URL, messages, wire mapping,
/// command request shapes and queue source.
@MainActor
class EmbyFamilySource: PollingSource {
    override var supportsQueue: Bool { true }

    let baseURL: String
    private(set) var sessionId: String?
    private(set) var supported: Set<String> = []

    var unreachableMessage: String { fatalError("subclass must provide unreachableMessage") }
    var authMessage: String { fatalError("subclass must provide authMessage") }

    init(id: SourceID, baseURL: String) {
        self.baseURL = baseURL
        super.init(id: id)
    }

    override func didStop() {
        clearSession()
    }

    override func send(_ command: PlaybackCommand) {
        guard running, let sessionId else { return }
        let requests = buildRequests(for: command, sessionId: sessionId)
        guard !requests.isEmpty else { return }
        let token = lifecycle
        Task { @MainActor [weak self] in
            guard let self else { return }
            for request in requests {
                _ = await self.fetchData(request.path, method: request.method, body: request.body)
                guard self.isActive(token) else { return }
            }
            self.pollSoon(token: token)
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
            completion(await self.fetchQueueItems(token: token))
        }
    }

    // MARK: - Subclass hooks

    func authorize(_ request: inout URLRequest) {
        fatalError("subclass must provide authorize")
    }

    func sessionIdentifier(_ session: [String: Any]) -> String? {
        fatalError("subclass must provide sessionIdentifier")
    }

    func didApplySession(_ session: [String: Any]) {}

    func clearSessionExtra() {}

    func pickSession(sessions: [[String: Any]], token: Int) async -> [String: Any]? {
        fatalError("subclass must provide pickSession")
    }

    func renderState(session: [String: Any]) -> PlaybackState? {
        fatalError("subclass must provide renderState")
    }

    func buildRequests(
        for command: PlaybackCommand,
        sessionId: String
    ) -> [(path: String, method: String, body: Data?)] {
        fatalError("subclass must provide buildRequests")
    }

    func fetchQueueItems(token: Int) async -> [QueueItem] {
        fatalError("subclass must provide fetchQueueItems")
    }

    // MARK: - Polling

    override func pollOnce(token: Int) async {
        let (sessions, status) = await fetchSessions()
        guard isActive(token) else { return }
        guard let sessions else {
            reportError(status == 401 || status == 403 ? authMessage : unreachableMessage)
            publish(nil)
            return
        }
        guard let session = await pickSession(sessions: sessions, token: token) else {
            guard isActive(token) else { return }
            clearSession()
            reportError(nil)
            publish(nil)
            return
        }
        guard isActive(token) else { return }
        applySession(session)
        reportError(nil)
        publish(renderState(session: session))
    }

    private func applySession(_ session: [String: Any]) {
        sessionId = sessionIdentifier(session)
        supported = EmbyFamilyWire.supportedCommands(session)
        didApplySession(session)
    }

    private func clearSession() {
        sessionId = nil
        supported = []
        clearSessionExtra()
    }

    // MARK: - HTTP

    func fetchSessions() async -> ([[String: Any]]?, Int?) {
        let (data, status) = await fetchData("/Sessions")
        guard let data, status == 200,
              let parsed = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return (nil, status)
        }
        return (parsed, status)
    }

    func fetchUserID() async -> String? {
        let (data, status) = await fetchData("/Users/Me")
        guard let data, status == 200,
              let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return EmbyFamilyWire.string(parsed, "Id")
    }

    func fetchData(_ path: String, method: String = "GET", body: Data? = nil) async -> (Data?, Int?) {
        guard let url = URL(string: baseURL + path) else { return (nil, nil) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        request.httpMethod = method
        authorize(&request)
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
