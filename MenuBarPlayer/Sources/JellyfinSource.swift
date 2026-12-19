import Foundation

/// Pure conversions between Jellyfin session JSON (as dictionaries
/// from JSONSerialization) and app types. One tick is 100 ns.
enum JellyfinWire {
    typealias JSONDict = EmbyFamilyWire.JSONDict
    typealias RemoteCommand = EmbyFamilyWire.RemoteCommand
    typealias QueueEntry = EmbyFamilyWire.QueueEntry

    static func ticksToSeconds(_ value: Any?) -> Double? {
        EmbyFamilyWire.ticksToSeconds(value)
    }

    static func string(_ dict: JSONDict, _ key: String) -> String? {
        EmbyFamilyWire.string(dict, key)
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
    /// commands, preferring the token owner's own session.
    static func pickSession(sessions: [JSONDict], userId: String?) -> JSONDict? {
        EmbyFamilyWire.pickSession(sessions: sessions, userId: userId)
    }

    static func artworkURL(session: JSONDict, baseURL: String, token: String?) -> URL? {
        EmbyFamilyWire.artworkURL(session: session, baseURL: baseURL, token: token, tokenKey: "ApiKey")
    }

    static func state(session: JSONDict, now: Date = Date(), artworkURL: URL? = nil) -> PlaybackState? {
        EmbyFamilyWire.state(session: session, now: now, artworkURL: artworkURL, readsShuffleFlag: false)
    }

    static func artistName(_ item: JSONDict) -> String {
        EmbyFamilyWire.artistName(item)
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
        return EmbyFamilyWire.queueItems(entries: entries, itemsById: itemsById, currentIndex: currentIndex)
    }

    static func itemsById(_ items: [JSONDict]) -> [String: JSONDict] {
        EmbyFamilyWire.itemsById(items) { EmbyFamilyWire.string($0, "Id") }
    }
}

/// Playback source for Jellyfin: polls the server session list and
/// remote-controls the active audio session. The access token lives
/// in the Keychain; queue rows are display-only because Jellyfin has
/// no native jump-to-item command (a PlayNow slice would drop the
/// earlier queue entries).
@MainActor
final class JellyfinSource: EmbyFamilySource {
    private let deviceID: String
    private var userId: String?

    override var unreachableMessage: String {
        "Jellyfin unreachable at \(baseURL). Check the server address in Settings."
    }

    override var authMessage: String {
        "Jellyfin rejected the access token. Paste a current token in Settings."
    }

    init(baseURL: String) {
        if let stored = UserDefaults.standard.string(forKey: "jellyfinDeviceID"), !stored.isEmpty {
            deviceID = stored
        } else {
            let fresh = UUID().uuidString
            UserDefaults.standard.set(fresh, forKey: "jellyfinDeviceID")
            deviceID = fresh
        }
        super.init(id: .jellyfin, baseURL: Self.trimmed(baseURL))
    }

    private static func trimmed(_ value: String) -> String {
        var result = value.trimmingCharacters(in: .whitespacesAndNewlines)
        while result.hasSuffix("/") {
            result.removeLast()
        }
        return result.isEmpty ? "http://127.0.0.1:8096" : result
    }

    override func authorize(_ request: inout URLRequest) {
        let token = JellyfinKeychain.token() ?? ""
        request.setValue(
            "MediaBrowser Client=\"MenuBarPlayer\", Device=\"Mac\", DeviceId=\"\(deviceID)\", Version=\"1.0.0\", Token=\"\(token)\"",
            forHTTPHeaderField: "Authorization")
    }

    override func sessionIdentifier(_ session: [String: Any]) -> String? {
        session["Id"] as? String
    }

    override func pickSession(sessions: [[String: Any]], token: Int) async -> [String: Any]? {
        if userId == nil {
            userId = await fetchUserID()
            guard isActive(token) else { return nil }
        }
        return JellyfinWire.pickSession(sessions: sessions, userId: userId)
    }

    override func renderState(session: [String: Any]) -> PlaybackState? {
        JellyfinWire.state(session: session, artworkURL: JellyfinWire.artworkURL(session: session, baseURL: baseURL, token: JellyfinKeychain.token()))
    }

    override func buildRequests(
        for command: PlaybackCommand,
        sessionId: String
    ) -> [(path: String, method: String, body: Data?)] {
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
            return []
        case .setShuffle(let on):
            guard let command = JellyfinWire.shuffleCommand(on: on, supported: supported) else { return [] }
            remoteCommand(command.name, command.arguments)
        case .setRepeat(let mode):
            guard let command = JellyfinWire.repeatCommand(mode: mode, supported: supported) else { return [] }
            remoteCommand(command.name, command.arguments)
        case .playAtPosition:
            return []
        }
        return requests
    }

    override func fetchQueueItems(token: Int) async -> [QueueItem] {
        let (sessions, _) = await fetchSessions()
        guard isActive(token) else { return [] }
        guard let sessions,
              let session = JellyfinWire.pickSession(sessions: sessions, userId: userId) else {
            return []
        }
        let entries = JellyfinWire.queueEntries(session: session)
        guard !entries.isEmpty else { return [] }
        var byId: [String: JellyfinWire.JSONDict] = [:]
        var resolvedUserId = userId
        if resolvedUserId == nil {
            resolvedUserId = await fetchUserID()
            guard isActive(token) else { return [] }
        }
        if let resolvedUserId {
            userId = resolvedUserId
            let ids = entries.map(\.id).joined(separator: ",")
            let path = "/Items?userId=\(resolvedUserId)&ids=\(ids)&fields=Artists,Album&enableImages=false&enableUserData=false"
            let (data, status) = await fetchData(path)
            guard isActive(token) else { return [] }
            if let data, status == 200,
               let object = try? JSONSerialization.jsonObject(with: data) as? JellyfinWire.JSONDict,
               let items = object["Items"] as? [JellyfinWire.JSONDict] {
                byId = JellyfinWire.itemsById(items)
            }
        }
        if byId.isEmpty, let full = session["NowPlayingQueueFullItems"] as? [JellyfinWire.JSONDict] {
            byId = JellyfinWire.itemsById(full)
        }
        guard isActive(token) else { return [] }
        return JellyfinWire.queueItems(
            entries: entries,
            itemsById: byId,
            currentPlaylistItemId: session["PlaylistItemId"] as? String,
            currentItemId: (session["NowPlayingItem"] as? JellyfinWire.JSONDict)?["Id"] as? String)
    }
}
