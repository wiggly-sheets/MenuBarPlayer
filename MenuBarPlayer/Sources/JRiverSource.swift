import Foundation

/// Pure parsers for JRiver MCWS responses: XML `Response/Item`
/// dictionaries for state, and the JSON playlist array for the queue.
enum JRiverWire {
    static func parseItems(_ data: Data) -> [String: String] {
        let parser = XMLParser(data: data)
        let delegate = ItemsParser()
        parser.delegate = delegate
        _ = parser.parse()
        return delegate.items
    }

    static func playingNowPosition(info: [String: String]) -> Int {
        info["PlayingNowPosition"].flatMap(Int.init) ?? -1
    }

    static func state(info: [String: String], shuffleMode: String?, repeatMode: String?, now: Date, artworkURL: URL? = nil) -> PlaybackState? {
        guard let stateValue = info["State"].flatMap(Int.init), stateValue != 0 else { return nil }
        let title = (info["Name"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        let durationMS = info["DurationMS"].flatMap(Double.init) ?? 0
        let positionMS = info["PositionMS"].flatMap(Double.init) ?? 0
        let shuffle: Bool?
        switch shuffleMode {
        case "On", "Automatic", "Reshuffle": shuffle = true
        case "Off": shuffle = false
        default: shuffle = nil
        }
        let repeatModeValue: RepeatMode?
        switch repeatMode {
        case "Playlist": repeatModeValue = .all
        case "Track": repeatModeValue = .one
        case "Off": repeatModeValue = .off
        default: repeatModeValue = nil
        }
        return PlaybackState(
            track: Track(
                title: title,
                artist: info["Artist"] ?? "",
                album: info["Album"] ?? "",
                duration: durationMS > 0 ? durationMS / 1000 : nil,
                artworkURL: artworkURL,
                localPath: info["Filename"].flatMap { $0.hasPrefix("/") ? $0 : nil }
            ),
            status: stateValue == 2 ? .playing : .paused,
            position: positionMS / 1000,
            updatedAt: now,
            shuffle: shuffle,
            repeatMode: repeatModeValue
        )
    }

    static func queueItems(json data: Data, currentPosition: Int) -> [QueueItem] {
        guard let raw = try? JSONSerialization.jsonObject(with: data),
              let entries = raw as? [[String: Any]] else { return [] }
        return entries.enumerated().map { index, entry in
            let key: String?
            if let string = entry["Key"] as? String { key = string }
            else if let number = entry["Key"] as? NSNumber { key = number.stringValue }
            else { key = nil }
            return QueueItem(
                position: index,
                title: (entry["Name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Unknown",
                artist: entry["Artist"] as? String ?? "",
                isCurrent: index == currentPosition,
                identifier: key
            )
        }
    }

    private final class ItemsParser: NSObject, XMLParserDelegate {
        var items: [String: String] = [:]
        private var currentName: String?
        private var currentText = ""

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            if elementName == "Item", let name = attributeDict["Name"] {
                currentName = name
                currentText = ""
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if currentName != nil { currentText += string }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            if elementName == "Item", let name = currentName {
                items[name] = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
                currentName = nil
            }
        }
    }
}

/// JRiver Media Center over MCWS (Settings > Sources). Talks to the web
/// interface JRiver exposes locally; all calls are GETs. There is no
/// verified jump-to-queue-item endpoint, so the queue is display-only.
@MainActor
final class JRiverSource: PlaybackSource {
    let id: SourceID = .jriver
    var onUpdate: ((PlaybackState?) -> Void)?
    var onError: ((String?) -> Void)?

    var supportsQueue: Bool { true }

    private let host: String
    private let port: Int
    private let username: String
    private var timer: Timer?
    private var generation = 0
    private var lifecycle = 0
    private var running = false
    private var lastState: PlaybackState?
    private var lastErrorText: String?
    private var lastPlayingNowPosition = -1

    init(host: String, port: Int, username: String) {
        self.host = host
        self.port = port
        self.username = username.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var zoneQuery: String { "Zone=-1&ZoneType=ID" }

    private var unreachableMessage: String {
        "JRiver unreachable at \(host):\(port). Enable the web interface (Media Network) in JRiver and set host, port and credentials in Settings."
    }

    func start() {
        running = true
        lifecycle += 1
        timer?.invalidate()
        poll()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
        timer?.tolerance = 0.3
    }

    func stop() {
        running = false
        lifecycle += 1
        timer?.invalidate()
        timer = nil
        generation += 1
        reportError(nil)
        publish(nil)
    }

    func send(_ command: PlaybackCommand) {
        let path: String
        switch command {
        case .playPause: path = "Playback/PlayPause?\(zoneQuery)"
        case .play: path = "Playback/Play?\(zoneQuery)"
        case .pause: path = "Playback/Pause?\(zoneQuery)"
        case .stop: path = "Playback/Stop?\(zoneQuery)"
        case .next: path = "Playback/Next?\(zoneQuery)"
        case .previous: path = "Playback/Previous?\(zoneQuery)"
        case .seek(let seconds): path = "Playback/Position?Position=\(Int(max(0, seconds) * 1000))&\(zoneQuery)"
        case .seekRelative, .playAtPosition: return
        case .setShuffle(let on): path = "Playback/Shuffle?Mode=\(on ? "On" : "Off")&\(zoneQuery)"
        case .setRepeat(let mode):
            let value: String
            switch mode {
            case .off: value = "Off"
            case .all: value = "Playlist"
            case .one: value = "Track"
            }
            path = "Playback/Repeat?Mode=\(value)&\(zoneQuery)"
        }
        let gen = generation
        Task { @MainActor [weak self] in
            guard let self else { return }
            _ = await self.fetch(path)
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard gen == self.generation else { return }
            self.poll()
        }
    }

    func fetchQueue(completion: @escaping ([QueueItem]) -> Void) {
        guard running else { completion([]); return }
        let token = lifecycle
        Task { @MainActor [weak self] in
            guard let self else { completion([]); return }
            let data = await self.fetch("Playback/Playlist?Action=JSON&Fields=Key,Name,Artist,Album,Duration&\(self.zoneQuery)")
            guard self.running, self.lifecycle == token else { completion([]); return }
            completion(data.map { JRiverWire.queueItems(json: $0, currentPosition: self.lastPlayingNowPosition) } ?? [])
        }
    }

    private func fetch(_ path: String) async -> Data? {
        guard let url = URL(string: "http://\(host):\(port)/MCWS/v1/\(path)") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        let password = JRiverKeychain.password() ?? ""
        if !username.isEmpty || !password.isEmpty {
            let credentials = "\(username):\(password)"
            if let data = credentials.data(using: .utf8) {
                request.setValue("Basic \(data.base64EncodedString())", forHTTPHeaderField: "Authorization")
            }
        }
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return data
        } catch {
            return nil
        }
    }

    private var artworkCache: [String: URL] = [:]

    private func cachedArtworkURL(info: [String: String]) async -> URL? {
        guard let key = info["FileKey"], !key.isEmpty else { return nil }
        if let cached = artworkCache[key] { return cached }
        guard let data = await fetch("Playback/Artwork?FileKey=\(key)&\(zoneQuery)"), !data.isEmpty else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("jriver-art-\(key).jpg")
        try? data.write(to: url)
        artworkCache[key] = url
        return url
    }

    private func poll() {
        generation += 1
        let gen = generation
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard let data = await self.fetch("Playback/Info?\(self.zoneQuery)") else {
                guard gen == self.generation else { return }
                self.reportError(self.unreachableMessage)
                self.publish(nil)
                return
            }
            let info = JRiverWire.parseItems(data)
            guard gen == self.generation else { return }
            if info["Status"] == "Failure" || info["State"] == nil {
                self.reportError(self.unreachableMessage)
                self.publish(nil)
                return
            }
            self.lastPlayingNowPosition = JRiverWire.playingNowPosition(info: info)
            var shuffleMode: String?
            if let shuffleData = await self.fetch("Playback/Shuffle?\(self.zoneQuery)") {
                shuffleMode = JRiverWire.parseItems(shuffleData)["Mode"]
            }
            var repeatMode: String?
            if let repeatData = await self.fetch("Playback/Repeat?\(self.zoneQuery)") {
                repeatMode = JRiverWire.parseItems(repeatData)["Mode"]
            }
            guard gen == self.generation else { return }
            self.reportError(nil)
            let artwork = await self.cachedArtworkURL(info: info)
            guard gen == self.generation else { return }
            self.publish(JRiverWire.state(info: info, shuffleMode: shuffleMode, repeatMode: repeatMode, now: Date(), artworkURL: artwork))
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