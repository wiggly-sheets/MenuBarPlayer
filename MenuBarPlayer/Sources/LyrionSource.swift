import Foundation

enum LyrionWire {
    typealias JSONDict = [String: Any]

    struct PlayerRef {
        let id: String
        let name: String
        let isPlaying: Bool
    }

    static func string(_ value: Any?) -> String? {
        if let text = value as? String, !text.isEmpty { return text }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    static func stringList(_ value: Any?) -> String? {
        if let list = value as? [Any] {
            let parts = list.compactMap { $0 as? String }.filter { !$0.isEmpty }
            return parts.isEmpty ? nil : parts.joined(separator: ", ")
        }
        return string(value)
    }

    static func intValue(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        if let text = value as? String { return Int(text) }
        return nil
    }

    static func doubleValue(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let text = value as? String { return Double(text) }
        return nil
    }

    static func players(_ result: JSONDict) -> [PlayerRef] {
        ((result["players_loop"] as? [Any]) ?? []).compactMap { entry in
            guard let dict = entry as? JSONDict, let id = string(dict["playerid"]) else { return nil }
            return PlayerRef(id: id, name: string(dict["name"]) ?? "", isPlaying: intValue(dict["isplaying"]) == 1)
        }
    }

    static func pickPlayer(_ players: [PlayerRef]) -> PlayerRef? {
        players.first { $0.isPlaying } ?? players.first
    }

    static func coverID(result: JSONDict) -> String? {
        let loop = (result["playlist_loop"] as? [Any]) ?? []
        if let first = loop.first as? JSONDict, let id = string(first["coverid"]) { return id }
        return string(result["coverid"])
    }

    static func state(result: JSONDict, now: Date, artworkURL: URL? = nil) -> PlaybackState? {
        guard let mode = string(result["mode"]), mode == "play" || mode == "pause" else { return nil }
        let loop = (result["playlist_loop"] as? [Any]) ?? []
        guard let first = loop.first as? JSONDict, let title = string(first["title"]) else { return nil }
        let rawDuration = doubleValue(first["duration"]) ?? doubleValue(result["duration"]) ?? 0
        let position = doubleValue(result["time"]) ?? doubleValue(result["_time"]) ?? 0
        let shuffle: Bool? = intValue(result["playlist shuffle"]).map { $0 > 0 }
        let repeatMode: RepeatMode? = intValue(result["playlist repeat"]).flatMap { value in
            switch value {
            case 0: return .off
            case 1: return .one
            case 2: return .all
            default: return nil
            }
        }
        return PlaybackState(
            track: Track(
                title: title,
                artist: stringList(first["artist"]) ?? "",
                album: string(first["album"]) ?? "",
                duration: rawDuration > 0 ? rawDuration : nil,
                artworkURL: artworkURL
            ),
            status: mode == "play" ? .playing : .paused,
            position: position,
            updatedAt: now,
            shuffle: shuffle,
            repeatMode: repeatMode
        )
    }

    static func queueItems(result: JSONDict) -> [QueueItem] {
        let loop = (result["playlist_loop"] as? [Any]) ?? []
        let current = intValue(result["playlist_cur_index"]) ?? -1
        return loop.enumerated().compactMap { index, entry in
            guard let dict = entry as? JSONDict else { return nil }
            return QueueItem(
                position: index,
                title: string(dict["title"]) ?? "Unknown",
                artist: stringList(dict["artist"]) ?? "",
                isCurrent: index == current,
                identifier: string(dict["id"])
            )
        }
    }
}

@MainActor
final class LyrionSource: PollingSource {
    override var supportsQueue: Bool { true }
    override var supportsQueueJump: Bool { true }

    private let host: String
    private let port: Int
    private var requestID = 0
    private var playerID: String?

    init(host: String, port: Int) {
        self.host = host
        self.port = port
        super.init(id: .lyrion)
    }

    private var baseURL: String { "http://\(host):\(port)" }
    private var unreachableMessage: String {
        "Lyrion unreachable at \(host):\(port). Make sure Lyrion Media Server is running and set host and port in Settings."
    }

    override func send(_ command: PlaybackCommand) {
        let token = lifecycle
        Task { @MainActor [weak self] in
            guard let self else { return }
            var resolved = self.playerID
            if resolved == nil { resolved = await self.resolvePlayerID() }
            guard self.isActive(token), let resolved else { return }
            switch command {
            case .playPause:
                _ = await self.request(params: [resolved, ["pause"]])
            case .play:
                _ = await self.request(params: [resolved, ["play"]])
            case .pause:
                _ = await self.request(params: [resolved, ["pause", "1"]])
            case .stop:
                _ = await self.request(params: [resolved, ["stop"]])
            case .next:
                _ = await self.request(params: [resolved, ["playlist", "index", "+1"]])
            case .previous:
                _ = await self.request(params: [resolved, ["playlist", "index", "-1"]])
            case .seek(let seconds):
                _ = await self.request(params: [resolved, ["time", String(Int(max(0, seconds).rounded()))]])
            case .seekRelative:
                return
            case .setShuffle(let on):
                _ = await self.request(params: [resolved, ["playlist", "shuffle", on ? "1" : "0"]])
            case .setRepeat(let mode):
                let value = mode == .one ? "1" : mode == .all ? "2" : "0"
                _ = await self.request(params: [resolved, ["playlist", "repeat", value]])
            case .playAtPosition(let position):
                _ = await self.request(params: [resolved, ["playlist", "index", String(position)]])
            }
            self.pollSoon(token: token)
        }
    }

    func fetchQueue(completion: @escaping ([QueueItem]) -> Void) {
        guard running else { completion([]); return }
        let token = lifecycle
        Task { @MainActor in
            var resolved = playerID
            if resolved == nil { resolved = await resolvePlayerID() }
            guard self.running, self.lifecycle == token else { completion([]); return }
            guard let resolved,
                  let result = await request(params: [resolved, ["status", "0", "500", "tags:adtl"]]) else {
                guard self.running, self.lifecycle == token else { completion([]); return }
                completion([])
                return
            }
            guard self.running, self.lifecycle == token else { completion([]); return }
            completion(LyrionWire.queueItems(result: result))
        }
    }

    override func pollOnce(token: Int) async {
        guard let resolved = await resolvePlayerID() else {
            guard isActive(token) else { return }
            reportError(unreachableMessage)
            publish(nil)
            return
        }
        guard let result = await request(params: [resolved, ["status", "-", "1", "tags:adtl"]]) else {
            guard isActive(token) else { return }
            reportError(unreachableMessage)
            publish(nil)
            return
        }
        guard isActive(token) else { return }
        reportError(nil)
        publish(LyrionWire.state(result: result, now: Date(), artworkURL: LyrionWire.coverID(result: result).flatMap { URL(string: "http://\(host):\(port)/music/\($0)/cover.jpg") }))
    }

    private func resolvePlayerID() async -> String? {
        guard let result = await request(params: ["", ["players", "0", "100"]]),
              let ref = LyrionWire.pickPlayer(LyrionWire.players(result)) else { return nil }
        playerID = ref.id
        return ref.id
    }

    private func request(params: [Any]) async -> LyrionWire.JSONDict? {
        requestID += 1
        guard let url = URL(string: "\(baseURL)/jsonrpc.js") else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 5)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = ["id": requestID, "method": "slim.request", "params": params]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? LyrionWire.JSONDict,
              let result = dict["result"] as? LyrionWire.JSONDict else { return nil }
        return result
    }

}