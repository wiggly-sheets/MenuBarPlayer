import Foundation

/// Pure conversions between Emby session JSON (as dictionaries from
/// JSONSerialization) and app types. Emby shares the Jellyfin session
/// lineage: one tick is 100 ns. Differences from Jellyfin: remote
/// control capability is SupportsRemoteControl at the top level, the
/// queue comes from GET /Sessions/PlayQueue instead of the session
/// DTO, ids can be numbers, and PlaylistIndex/PlaylistLength live on
/// the session.
enum EmbyWire {
    typealias JSONDict = EmbyFamilyWire.JSONDict
    typealias RemoteCommand = EmbyFamilyWire.RemoteCommand
    typealias QueueEntry = EmbyFamilyWire.QueueEntry

    static func ticksToSeconds(_ value: Any?) -> Double? {
        EmbyFamilyWire.ticksToSeconds(value)
    }

    static func string(_ dict: JSONDict, _ key: String) -> String? {
        EmbyFamilyWire.string(dict, key)
    }

    static func idString(_ value: Any?) -> String? {
        EmbyFamilyWire.idString(value)
    }

    static func supportedCommands(_ session: JSONDict) -> Set<String> {
        EmbyFamilyWire.supportedCommands(session)
    }

    static func shuffleCommand(on: Bool, supported: Set<String>) -> RemoteCommand? {
        EmbyFamilyWire.shuffleCommand(on: on, supported: supported)
    }

    static func repeatCommand(mode: RepeatMode, supported: Set<String>) -> RemoteCommand? {
        EmbyFamilyWire.repeatCommand(mode: mode, supported: supported)
    }

    /// First audio session with a now-playing item that accepts remote
    /// control. An API key has no owning user, so there is no
    /// own-session preference like Jellyfin's.
    static func pickSession(sessions: [JSONDict]) -> JSONDict? {
        EmbyFamilyWire.pickSession(sessions: sessions, userId: nil)
    }

    static func artworkURL(session: JSONDict, baseURL: String, token: String?) -> URL? {
        EmbyFamilyWire.artworkURL(session: session, baseURL: baseURL, token: token, tokenKey: "api_key")
    }

    static func state(session: JSONDict, now: Date = Date(), artworkURL: URL? = nil) -> PlaybackState? {
        EmbyFamilyWire.state(session: session, now: now, artworkURL: artworkURL, readsShuffleFlag: true)
    }

    static func artistName(_ item: JSONDict) -> String {
        EmbyFamilyWire.artistName(item)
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
        EmbyFamilyWire.queueItems(entries: entries, itemsById: itemsById, currentIndex: currentIndex)
    }

    static func itemsById(_ items: [JSONDict]) -> [String: JSONDict] {
        EmbyFamilyWire.itemsById(items) { EmbyFamilyWire.idString($0["Id"]) }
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
final class EmbySource: EmbyFamilySource {
    private var sessionUserId: String?

    override var unreachableMessage: String {
        "Emby unreachable at \(baseURL). Check the server address in Settings."
    }

    override var authMessage: String {
        "Emby rejected the API key. Paste a current API key in Settings."
    }

    init(baseURL: String) {
        super.init(id: .emby, baseURL: Self.normalizedBaseURL(baseURL))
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

    override func authorize(_ request: inout URLRequest) {
        let token = EmbyKeychain.token() ?? ""
        if !token.isEmpty {
            request.setValue(token, forHTTPHeaderField: "X-Emby-Token")
        }
    }

    override func sessionIdentifier(_ session: [String: Any]) -> String? {
        EmbyWire.idString(session["Id"])
    }

    override func didApplySession(_ session: [String: Any]) {
        sessionUserId = EmbyWire.idString(session["UserId"])
    }

    override func clearSessionExtra() {
        sessionUserId = nil
    }

    override func pickSession(sessions: [[String: Any]], token: Int) async -> [String: Any]? {
        EmbyWire.pickSession(sessions: sessions)
    }

    override func renderState(session: [String: Any]) -> PlaybackState? {
        EmbyWire.state(session: session, artworkURL: EmbyWire.artworkURL(session: session, baseURL: baseURL, token: EmbyKeychain.token()))
    }

    override func buildRequests(
        for command: PlaybackCommand,
        sessionId: String
    ) -> [(path: String, method: String, body: Data?)] {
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
            return []
        case .setShuffle(let on):
            guard let command = EmbyWire.shuffleCommand(on: on, supported: supported) else { return [] }
            remoteCommand(command.name, command.arguments)
        case .setRepeat(let mode):
            guard let command = EmbyWire.repeatCommand(mode: mode, supported: supported) else { return [] }
            remoteCommand(command.name, command.arguments)
        case .playAtPosition:
            return []
        }
        return requests
    }

    override func fetchQueueItems(token: Int) async -> [QueueItem] {
        let borrowed = sessionId
        let (sessions, _) = await fetchSessions()
        guard isActive(token) else { return [] }
        guard let sessions,
              let session = EmbyWire.pickSession(sessions: sessions),
              let pickedId = EmbyWire.idString(session["Id"]) ?? borrowed else {
            return []
        }
        let (data, status) = await fetchData(
            "/Sessions/PlayQueue?Id=\(pickedId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? pickedId)")
        guard isActive(token) else { return [] }
        guard let data, status == 200,
              let object = try? JSONSerialization.jsonObject(with: data) else {
            return []
        }
        let entries = EmbyWire.queueEntries(from: object)
        guard !entries.isEmpty else { return [] }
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
            let (itemsData, itemsStatus) = await fetchData(path)
            guard isActive(token) else { return [] }
            if let itemsData, itemsStatus == 200,
               let parsed = try? JSONSerialization.jsonObject(with: itemsData) as? EmbyWire.JSONDict,
               let items = parsed["Items"] as? [EmbyWire.JSONDict] {
                byId.merge(EmbyWire.itemsById(items)) { _, new in new }
            }
        }
        guard isActive(token) else { return [] }
        let current = EmbyWire.currentIndex(
            entries: entries,
            playlistItemId: EmbyWire.idString(session["PlaylistItemId"]),
            playlistIndex: (session["PlaylistIndex"] as? NSNumber)?.intValue,
            currentItemId: EmbyWire.idString((session["NowPlayingItem"] as? EmbyWire.JSONDict)?["Id"]))
        return EmbyWire.queueItems(entries: entries, itemsById: byId, currentIndex: current)
    }
}
