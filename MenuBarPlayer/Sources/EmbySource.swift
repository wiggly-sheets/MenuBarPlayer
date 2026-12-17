import Foundation

/// Pure conversions between Emby session JSON (as dictionaries from
/// JSONSerialization) and app types. Emby shares the Jellyfin session
/// lineage: one tick is 100 ns. Differences from Jellyfin: remote
/// control capability is SupportsRemoteControl at the top level, the
/// queue comes from GET /Sessions/PlayQueue instead of the session
/// DTO, and PlaylistIndex/PlaylistLength live on the session.
enum EmbyWire {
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
    /// control. An API key has no owning user, so there is no
    /// own-session preference like Jellyfin's.
    static func pickSession(sessions: [JSONDict]) -> JSONDict? {
        sessions.first { session in
            guard let item = session["NowPlayingItem"] as? JSONDict else { return false }
            let mediaType = (item["MediaType"] as? String) ?? (item["Type"] as? String)
            guard mediaType == "Audio" else { return false }
            if let remote = session["SupportsRemoteControl"] as? NSNumber, !remote.boolValue {
                return false
            }
            return true
        }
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
        url += (url.contains("?") ? "&" : "?") + "api_key=\(token.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? token)"
        return URL(string: url)
    }

    static func state(session: JSONDict, now: Date = Date(), artworkURL: URL? = nil) -> PlaybackState? {
        guard let item = session["NowPlayingItem"] as? JSONDict,
              let title = string(item, "Name") else { return nil }
        let playState = session["PlayState"] as? JSONDict ?? [:]
        let paused = (playState["IsPaused"] as? NSNumber)?.boolValue ?? false
        let supported = supportedCommands(session)
        let canShuffle = supported.contains("SetShuffleQueue") || supported.contains("SetPlaybackOrder")
        var shuffle: Bool?
        if canShuffle {
            if let flag = playState["Shuffle"] as? NSNumber {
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
    }

    /// Parses a PlayQueue response: either a bare array of entries
    /// or an {Items, TotalRecordCount} envelope.
    static func queueEntries(from object: Any?) -> [QueueEntry] {
        let rows: [JSONDict]
        if let array = object as? [JSONDict] {
            rows = array
        } else if let dict = object as? JSONDict,
                  let items = dict["Items"] as? [JSONDict] {
            rows = items
        } else {
            return []
        }
        return rows.compactMap { entry in
            guard let id = idString(entry["Id"]) else { return nil }
            let hasMetadata = entry["Type"] as? String != nil && string(entry, "Name") != nil
            return QueueEntry(
                id: id,
                playlistItemId: idString(entry["PlaylistItemId"]),
                inline: hasMetadata ? entry : nil)
        }
    }

    /// Current-row resolution, most specific signal first:
    /// PlaylistItemId, then PlaylistIndex when it names the playing
    /// item, then a unique item-id match (duplicates stay unmatched).
    static func currentIndex(
        entries: [QueueEntry],
        playlistItemId: String?,
        playlistIndex: Int?,
        currentItemId: String?
    ) -> Int? {
        if let playlistItemId,
           let index = entries.firstIndex(where: { $0.playlistItemId == playlistItemId }) {
            return index
        }
        if let playlistIndex, entries.indices.contains(playlistIndex),
           let currentItemId, entries[playlistIndex].id == currentItemId {
            return playlistIndex
        }
        guard let currentItemId else { return nil }
        let matches = entries.indices.filter { entries[$0].id == currentItemId }
        return matches.count == 1 ? matches[0] : nil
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

    static func itemsById(_ items: [JSONDict]) -> [String: JSONDict] {
        var result: [String: JSONDict] = [:]
        for item in items {
            if let id = idString(item["Id"]) {
                result[id] = item
            }
        }
        return result
    }

    static func inlineItems(_ entries: [QueueEntry]) -> [String: JSONDict] {
        var result: [String: JSONDict] = [:]
        for entry in entries {
            if let inline = entry.inline {
                result[entry.id] = inline
            }
        }
        return result
    }
}

/// Playback source for Emby: polls the server session list with an
/// API key and remote-controls the active audio session. The API key
/// lives in the Keychain. Queue rows are display-only: jumping via
/// PlayNow would replace the client's queue context.
@MainActor
final class EmbySource: PlaybackSource {
    let id: SourceID = .emby
    var onUpdate: ((PlaybackState?) -> Void)?
    var onError: ((String?) -> Void)?

    var supportsQueue: Bool { true }
    var supportsQueueJump: Bool { false }

    private let baseURL: String
    private var timer: Timer?
    private var running = false
    private var generation = 0
    private var lifecycle = 0
    private var pollingInFlight = false
    private var lastState = PlaybackState.idle
    private var lastErrorText: String?
    private var sessionId: String?
    private var sessionUserId: String?
    private var supported: Set<String> = []

    private var unreachableMessage: String {
        "Emby unreachable at \(baseURL). Check the server address in Settings."
    }

    private var authMessage: String {
        "Emby rejected the API key. Paste a current API key in Settings."
    }

    init(baseURL: String) {
        self.baseURL = Self.normalizedBaseURL(baseURL)
    }

    /// Emby's direct server API lives under /emby. Only add it for an
    /// empty base path on the default Emby ports; explicit paths belong to
    /// reverse proxies (including root-mounted proxies).
    nonisolated static func normalizedBaseURL(_ value: String) -> String {
        var result = value.trimmingCharacters(in: .whitespacesAndNewlines)
        while result.hasSuffix("/") {
            result.removeLast()
        }
        if result.isEmpty { result = "http://127.0.0.1:8096/emby" }
        guard let url = URL(string: result) else { return result }
        let path = url.path
        if path.lowercased().hasSuffix("/emby") {
            return result
        }
        if (path.isEmpty || path == "/"), (url.port == 8096 || url.port == 8920) {
            return result + "/emby"
        }
        return result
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
        sessionUserId = nil
        supported = []
        lastErrorText = nil
        onError?(nil)
        publish(nil)
    }

    func send(_ command: PlaybackCommand) {
        guard running, let sessionId else { return }
        var requests: [(path: String, method: String, body: Data?)] = []
        func playing(_ name: String, ticks: Int64? = nil) {
            var body: [String: Any] = ["Command": name]
            if let sessionUserId {
                body["ControllingUserId"] = sessionUserId
            }
            var query = ""
            if let ticks {
                body["SeekPositionTicks"] = ticks
                query = "?SeekPositionTicks=\(ticks)"
            }
            let data = try? JSONSerialization.data(withJSONObject: body)
            requests.append(("/Sessions/\(sessionId)/Playing/\(name)\(query)", "POST", data))
        }
        func remoteCommand(_ name: String, _ arguments: [String: String]) {
            let data = try? JSONSerialization.data(withJSONObject: ["Arguments": arguments])
            requests.append(("/Sessions/\(sessionId)/Command/\(name)", "POST", data))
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
            playing("Seek", ticks: Int64(max(0, seconds) * 10_000_000))
        case .seekRelative:
            return
        case .setShuffle(let on):
            guard let command = EmbyWire.shuffleCommand(on: on, supported: supported) else { return }
            remoteCommand(command.name, command.arguments)
        case .setRepeat(let mode):
            guard let command = EmbyWire.repeatCommand(mode: mode, supported: supported) else { return }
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
            let borrowed = self.sessionId
            let (sessions, _) = await self.fetchSessions()
            guard self.running, self.lifecycle == token else {
                completion([])
                return
            }
            guard let sessions,
                  let session = EmbyWire.pickSession(sessions: sessions),
                  let pickedId = EmbyWire.idString(session["Id"]) ?? borrowed else {
                completion([])
                return
            }
            let (data, status) = await self.fetchData(
                "/Sessions/PlayQueue?Id=\(pickedId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? pickedId)")
            guard self.running, self.lifecycle == token else {
                completion([])
                return
            }
            guard let data, status == 200,
                  let object = try? JSONSerialization.jsonObject(with: data) else {
                completion([])
                return
            }
            let entries = EmbyWire.queueEntries(from: object)
            guard !entries.isEmpty else {
                completion([])
                return
            }
            var byId = EmbyWire.inlineItems(entries)
            let known = Set(byId.keys)
            let missing = entries.map(\.id).filter { !known.contains($0) }
            if !missing.isEmpty {
                // One metadata request, capped: queue rows past the cap
                // read as Unknown rather than stalling the popover.
                let ids = Array(missing.prefix(500)).joined(separator: ",")
                let userId = EmbyWire.idString(session["UserId"])
                let path: String
                if let userId {
                    path = "/Users/\(userId)/Items?Ids=\(ids)&Fields=Artists,Album&enableImages=false&enableUserData=false"
                } else {
                    path = "/Items?Ids=\(ids)&Fields=Artists,Album&enableImages=false&enableUserData=false"
                }
                let (itemsData, itemsStatus) = await self.fetchData(path)
                guard self.running, self.lifecycle == token else {
                    completion([])
                    return
                }
                if let itemsData, itemsStatus == 200,
                   let parsed = try? JSONSerialization.jsonObject(with: itemsData) as? EmbyWire.JSONDict,
                   let items = parsed["Items"] as? [EmbyWire.JSONDict] {
                    byId.merge(EmbyWire.itemsById(items)) { _, new in new }
                }
            }
            guard self.running, self.lifecycle == token else {
                completion([])
                return
            }
            let current = EmbyWire.currentIndex(
                entries: entries,
                playlistItemId: EmbyWire.idString(session["PlaylistItemId"]),
                playlistIndex: (session["PlaylistIndex"] as? NSNumber)?.intValue,
                currentItemId: EmbyWire.idString((session["NowPlayingItem"] as? EmbyWire.JSONDict)?["Id"]))
            completion(EmbyWire.queueItems(entries: entries, itemsById: byId, currentIndex: current))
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
            guard let session = EmbyWire.pickSession(sessions: sessions) else {
                self.sessionId = nil
                self.sessionUserId = nil
                self.supported = []
                self.reportError(nil)
                self.publish(nil)
                return
            }
            self.sessionId = EmbyWire.idString(session["Id"])
            self.sessionUserId = EmbyWire.idString(session["UserId"])
            self.supported = EmbyWire.supportedCommands(session)
            self.reportError(nil)
            self.publish(EmbyWire.state(session: session, artworkURL: EmbyWire.artworkURL(session: session, baseURL: baseURL, token: EmbyKeychain.token())))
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

    private func fetchSessions() async -> ([EmbyWire.JSONDict]?, Int?) {
        let (data, status) = await fetchData("/Sessions")
        guard let data, status == 200,
              let parsed = try? JSONSerialization.jsonObject(with: data) as? [EmbyWire.JSONDict] else {
            return (nil, status)
        }
        return (parsed, status)
    }

    private func fetchData(_ path: String, method: String = "GET", body: Data? = nil) async -> (Data?, Int?) {
        guard let url = URL(string: baseURL + path) else { return (nil, nil) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        request.httpMethod = method
        let token = EmbyKeychain.token() ?? ""
        if !token.isEmpty {
            request.setValue(token, forHTTPHeaderField: "X-Emby-Token")
        }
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
