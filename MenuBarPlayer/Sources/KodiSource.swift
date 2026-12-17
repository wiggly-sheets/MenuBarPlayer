import Foundation

/// Pure conversions between Kodi JSON-RPC payloads (as dictionaries
/// from JSONSerialization) and app types.
enum KodiWire {
    typealias JSONDict = [String: Any]

    static func timeToSeconds(_ value: Any?) -> Double? {
        guard let time = value as? JSONDict else { return nil }
        func num(_ key: String) -> Double { (time[key] as? NSNumber)?.doubleValue ?? 0 }
        return num("hours") * 3600 + num("minutes") * 60 + num("seconds") + num("milliseconds") / 1000
    }

    static func stringList(_ value: Any?) -> String {
        if let list = value as? [String] { return list.joined(separator: ", ") }
        if let text = value as? String { return text }
        return ""
    }

    static func audioPlayerID(activePlayers: Any?) -> Int? {
        guard let list = activePlayers as? [JSONDict] else { return nil }
        for player in list where (player["type"] as? String) == "audio" {
            if let id = (player["playerid"] as? NSNumber)?.intValue { return id }
        }
        return nil
    }

    static func kodiArtworkURL(_ item: JSONDict) -> URL? {
        guard let art = item["art"] as? JSONDict,
              let thumb = art["thumb"] as? String, !thumb.isEmpty else { return nil }
        if thumb.hasPrefix("http://") || thumb.hasPrefix("https://") { return URL(string: thumb) }
        if thumb.hasPrefix("image://") {
            let rest = String(thumb.dropFirst(8))
            let decoded = rest.removingPercentEncoding ?? rest
            if decoded.hasPrefix("http://") || decoded.hasPrefix("https://") { return URL(string: decoded) }
            if decoded.hasPrefix("/") {
                return FileManager.default.fileExists(atPath: decoded) ? URL(fileURLWithPath: decoded) : nil
            }
        }
        return nil
    }

    static func state(properties: JSONDict, item: JSONDict, now: Date = Date(), artworkURL: URL? = nil) -> PlaybackState? {
        let title = (item["title"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? (item["label"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        guard let title else { return nil }
        let speed = (properties["speed"] as? NSNumber)?.doubleValue ?? 0
        let duration = (item["duration"] as? NSNumber)?.doubleValue
            ?? timeToSeconds(properties["totaltime"])
        let canShuffle = (properties["canshuffle"] as? NSNumber)?.boolValue ?? true
        let shuffle: Bool? = canShuffle ? (properties["shuffled"] as? NSNumber)?.boolValue : nil
        let canRepeat = (properties["canrepeat"] as? NSNumber)?.boolValue ?? true
        let repeatMode: RepeatMode?
        if canRepeat {
            switch properties["repeat"] as? String {
            case "one": repeatMode = .one
            case "all": repeatMode = .all
            case "off": repeatMode = .off
            default: repeatMode = nil
            }
        } else {
            repeatMode = nil
        }
        let canSeek = (properties["canseek"] as? NSNumber)?.boolValue
        return PlaybackState(
            track: Track(
                title: title,
                artist: stringList(item["artist"]),
                album: stringList(item["album"]),
                duration: (duration ?? 0) > 0 ? duration : nil,
                artworkURL: artworkURL ?? kodiArtworkURL(item),
                localPath: (item["file"] as? String).flatMap { $0.hasPrefix("/") ? $0 : nil }),
            status: speed != 0 ? .playing : .paused,
            position: timeToSeconds(properties["time"]) ?? 0,
            updatedAt: now,
            sourceBundleIdentifier: nil,
            shuffle: shuffle,
            repeatMode: repeatMode,
            supportsSeek: canSeek)
    }

    static func queueItems(items: [JSONDict], currentPosition: Int) -> [QueueItem] {
        items.enumerated().map { index, item in
            let title = (item["title"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? (item["label"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? "Unknown"
            return QueueItem(
                position: index,
                title: title,
                artist: stringList(item["artist"]),
                isCurrent: index == currentPosition)
        }
    }
}

/// Kodi over its JSON-RPC HTTP interface (POST /jsonrpc).
@MainActor
final class KodiSource: PlaybackSource {
    let id: SourceID = .kodi
    var onUpdate: ((PlaybackState?) -> Void)?
    var onError: ((String?) -> Void)?
    var supportsQueue: Bool { true }
    var supportsQueueJump: Bool { true }

    private let host: String
    private let port: Int
    private let username: String
    private var timer: Timer?
    private var running = false
    private var generation = 0
    private var lifecycle = 0
    private var pollingInFlight = false
    private var pollRequestedWhileInFlight = false
    private var requestID = 1
    private var lastState = PlaybackState.idle
    private var lastErrorText: String?
    private var playerID: Int?
    private var playlistID: Int?
    private var playlistPosition = -1
    private var lastHTTPStatus: Int?
    private var artworkCache: [String: URL] = [:]
    private var artworkOrder: [String] = []
    private var failedArtwork: [String: Date] = [:]
    private let artworkRetryInterval: TimeInterval = 60
    private let artworkCacheLimit = 16

    init(host: String, port: Int, username: String) {
        self.host = host
        self.port = port
        self.username = username.isEmpty ? "kodi" : username
    }

    private var unreachableMessage: String {
        "Kodi unreachable at \(host):\(port). Enable remote control over HTTP in Kodi settings."
    }
    private var authMessage: String {
        "Kodi rejected the credentials. Check the username and password in Settings."
    }

    private var endpoint: String { "http://\(host):\(port)/jsonrpc" }

    // MARK: - Lifecycle

    func start() {
        guard !running else { return }
        running = true
        lifecycle += 1
        pollingInFlight = false
        pollRequestedWhileInFlight = false
        poll()
        timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.poll() }
        }
        timer?.tolerance = 0.3
    }

    func stop() {
        running = false
        generation += 1
        lifecycle += 1
        pollingInFlight = false
        pollRequestedWhileInFlight = false
        timer?.invalidate()
        timer = nil
        reportError(nil)
        publish(nil)
    }

    // MARK: - Transport

    func send(_ command: PlaybackCommand) {
        guard running else { return }
        generation += 1
        let gen = generation
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard let playerID = await self.resolvePlayerID() else {
                self.reportError(self.unreachableMessage)
                return
            }
            self.playerID = playerID
            var call: (String, KodiWire.JSONDict)?
            switch command {
            case .playPause:
                call = ("Player.PlayPause", ["playerid": playerID])
            case .play:
                call = ("Player.PlayPause", ["playerid": playerID, "play": true])
            case .pause:
                call = ("Player.PlayPause", ["playerid": playerID, "play": false])
            case .stop:
                call = ("Player.Stop", ["playerid": playerID])
            case .next:
                call = ("Player.GoTo", ["playerid": playerID, "to": "next"])
            case .previous:
                call = ("Player.GoTo", ["playerid": playerID, "to": "previous"])
            case .seek(let seconds):
                let total = max(0, seconds)
                let whole = Int(total)
                let time: KodiWire.JSONDict = [
                    "hours": whole / 3600,
                    "minutes": (whole % 3600) / 60,
                    "seconds": whole % 60,
                    "milliseconds": Int((total - Double(whole)) * 1000),
                ]
                call = ("Player.Seek", ["playerid": playerID, "value": ["time": time]])
            case .seekRelative(let delta):
                let current = self.lastState.position + delta
                let duration = self.lastState.track?.duration ?? 0
                let target = max(0, duration > 0 ? min(current, duration) : current)
                let whole = Int(target)
                let time: KodiWire.JSONDict = [
                    "hours": whole / 3600,
                    "minutes": (whole % 3600) / 60,
                    "seconds": whole % 60,
                    "milliseconds": Int((target - Double(whole)) * 1000),
                ]
                call = ("Player.Seek", ["playerid": playerID, "value": ["time": time]])
            case .setShuffle(let on):
                call = ("Player.SetShuffle", ["playerid": playerID, "shuffle": on])
            case .setRepeat(let mode):
                let word: String
                switch mode {
                case .off: word = "off"
                case .one: word = "one"
                case .all: word = "all"
                }
                call = ("Player.SetRepeat", ["playerid": playerID, "repeat": word])
            case .playAtPosition(let position):
                call = ("Player.GoTo", ["playerid": playerID, "to": position])
            }
            if let (method, params) = call {
                _ = await self.rpc(method, params: params)
            }
            guard self.running, self.generation == gen else { return }
            try? await Task.sleep(nanoseconds: 300_000_000)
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
            guard let self else { completion([]); return }
            let playerID = await self.resolvePlayerID()
            guard self.running, self.lifecycle == token else {
                completion([])
                return
            }
            guard let playerID else {
                completion([])
                return
            }
            let playlistID = await self.resolvePlaylistID(playerID: playerID)
            guard self.running, self.lifecycle == token else {
                completion([])
                return
            }
            guard let playlistID else {
                completion([])
                return
            }
            let playlistResult = await self.rpc("Playlist.GetItems", params: [
                "playlistid": playlistID,
                "properties": ["title", "artist", "album", "duration", "file"],
            ])
            guard self.running, self.lifecycle == token else {
                completion([])
                return
            }
            guard let result = playlistResult as? KodiWire.JSONDict else {
                completion([])
                return
            }
            let items = result["items"] as? [KodiWire.JSONDict] ?? []
            completion(KodiWire.queueItems(items: items, currentPosition: self.playlistPosition))
        }
    }

    // MARK: - Polling / HTTP

    private func rpc(_ method: String, params: KodiWire.JSONDict) async -> Any? {
        requestID += 1
        let body: [String: Any] = ["jsonrpc": "2.0", "id": requestID, "method": method, "params": params]
        guard let data = try? JSONSerialization.data(withJSONObject: body),
              let url = URL(string: endpoint) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 5
        request.httpBody = data
        let password = KodiKeychain.password() ?? ""
        let credential = Data("\(username):\(password)".utf8).base64EncodedString()
        request.setValue("Basic \(credential)", forHTTPHeaderField: "Authorization")
        guard let (responseData, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse else {
            lastHTTPStatus = nil
            return nil
        }
        lastHTTPStatus = http.statusCode
        guard http.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: responseData) as? KodiWire.JSONDict else {
            return nil
        }
        return json["result"]
    }

    private func resolvePlayerID() async -> Int? {
        guard let result = await rpc("Player.GetActivePlayers", params: [:]) else { return nil }
        let id = KodiWire.audioPlayerID(activePlayers: result)
        if id != nil { playerID = id }
        return id
    }

    private func resolvePlaylistID(playerID: Int) async -> Int? {
        if let playlistID { return playlistID }
        guard let result = await rpc("Player.GetProperties", params: [
            "playerid": playerID,
            "properties": ["playlistid", "position"],
        ]) as? KodiWire.JSONDict else { return nil }
        if let id = (result["playlistid"] as? NSNumber)?.intValue {
            playlistID = id
            return id
        }
        return nil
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
        Task { @MainActor [weak self] in
            defer {
                if let self, self.lifecycle == token {
                    self.pollingInFlight = false
                    if self.pollRequestedWhileInFlight {
                        self.pollRequestedWhileInFlight = false
                        self.poll()
                    }
                }
            }
            guard let self else { return }
            let active = await self.rpc("Player.GetActivePlayers", params: [:])
            guard self.running, self.lifecycle == token else { return }
            guard let active else {
                self.reportError(self.lastHTTPStatus == 401 || self.lastHTTPStatus == 403 ? self.authMessage : self.unreachableMessage)
                self.publish(nil)
                return
            }
            guard let playerID = KodiWire.audioPlayerID(activePlayers: active) else {
                self.reportError(nil)
                self.playerID = nil
                self.publish(nil)
                return
            }
            self.playerID = playerID
            guard let properties = await self.rpc("Player.GetProperties", params: [
                "playerid": playerID,
                "properties": ["speed", "time", "totaltime", "playlistid", "position", "repeat", "shuffled", "canshuffle", "canrepeat", "canseek"],
            ]) as? KodiWire.JSONDict,
                  let itemResult = await self.rpc("Player.GetItem", params: [
                      "playerid": playerID,
                      "properties": ["title", "artist", "album", "duration", "file", "art"],
                  ]) as? KodiWire.JSONDict,
                  let item = itemResult["item"] as? KodiWire.JSONDict else {
                guard self.running, self.lifecycle == token else { return }
                self.publish(nil)
                return
            }
            guard self.running, self.lifecycle == token else { return }
            if let playlistID = (properties["playlistid"] as? NSNumber)?.intValue {
                self.playlistID = playlistID
            }
            if let position = (properties["position"] as? NSNumber)?.intValue {
                self.playlistPosition = position
            }
            let artworkURL = await self.resolveArtworkURL(for: item)
            guard self.running, self.lifecycle == token else { return }
            self.reportError(nil)
            self.publish(KodiWire.state(properties: properties, item: item, artworkURL: artworkURL))
        }
    }

    private func isSameOrigin(_ url: URL) -> Bool {
        guard let urlHost = url.host?.lowercased(), urlHost == host.lowercased() else { return false }
        let urlPort = url.port ?? (url.scheme?.lowercased() == "https" ? 443 : 80)
        return urlPort == port
    }

    private func unresolvedArtworkPath(item: KodiWire.JSONDict) -> String? {
        guard let art = item["art"] as? KodiWire.JSONDict,
              let thumb = art["thumb"] as? String, !thumb.isEmpty else { return nil }
        if thumb.hasPrefix("http://") || thumb.hasPrefix("https://") { return nil }
        if thumb.hasPrefix("image://") {
            let rest = String(thumb.dropFirst(8))
            let decoded = rest.removingPercentEncoding ?? rest
            if decoded.hasPrefix("http://") || decoded.hasPrefix("https://") { return nil }
            if decoded.hasPrefix("/"), FileManager.default.fileExists(atPath: decoded) { return nil }
            return thumb
        }
        if thumb.hasPrefix("/"), FileManager.default.fileExists(atPath: thumb) { return nil }
        return thumb
    }

    private func resolveArtworkURL(for item: KodiWire.JSONDict) async -> URL? {
        if let direct = KodiWire.kodiArtworkURL(item) { return direct }
        guard let thumb = unresolvedArtworkPath(item: item) else { return nil }
        if let cached = artworkCache[thumb] { return cached }
        if let failed = failedArtwork[thumb], Date().timeIntervalSince(failed) < artworkRetryInterval { return nil }
        failedArtwork.removeValue(forKey: thumb)
        guard let result = await rpc("Files.PrepareDownload", params: ["path": thumb]) as? KodiWire.JSONDict,
              let details = result["details"] as? KodiWire.JSONDict,
              let path = details["path"] as? String, !path.isEmpty else {
            failedArtwork[thumb] = Date()
            return nil
        }
        let url: URL?
        if path.hasPrefix("http://") || path.hasPrefix("https://") {
            url = URL(string: path)
        } else {
            let cleaned = path.hasPrefix("/") ? String(path.dropFirst()) : path
            url = URL(string: cleaned, relativeTo: URL(string: "http://\(host):\(port)/"))?.absoluteURL
        }
        guard let url, isSameOrigin(url) else {
            failedArtwork[thumb] = Date()
            return nil
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        let password = KodiKeychain.password() ?? ""
        let credential = Data("\(username):\(password)".utf8).base64EncodedString()
        request.setValue("Basic \(credential)", forHTTPHeaderField: "Authorization")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty else {
            failedArtwork[thumb] = Date()
            return nil
        }
        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("kodi-art-\(abs(thumb.hashValue)).img")
        guard (try? data.write(to: fileURL, options: .atomic)) != nil else {
            failedArtwork[thumb] = Date()
            return nil
        }
        artworkCache[thumb] = fileURL
        artworkOrder.removeAll { $0 == thumb }
        artworkOrder.append(thumb)
        while artworkOrder.count > artworkCacheLimit {
            let oldKey = artworkOrder.removeFirst()
            if let oldURL = artworkCache.removeValue(forKey: oldKey) {
                try? FileManager.default.removeItem(at: oldURL)
            }
        }
        return fileURL
    }

    // MARK: - Publishing

    private func reportError(_ message: String?) {
        guard message != lastErrorText else { return }
        lastErrorText = message
        onError?(message)
    }

    private func publish(_ state: PlaybackState?) {
        if let state {
            if state != lastState {
                lastState = state
                onUpdate?(state)
            }
        } else if lastState != .idle {
            lastState = .idle
            onUpdate?(nil)
        }
    }
}