import Foundation

/// Pure conversions between VLC HTTP interface XML and app types.
enum VLCWire {
    struct Leaf: Equatable {
        var id: Int
        var name: String
        var duration: Double?
        var uri: String? = nil
    }

    static func parseStatus(_ xml: String) -> (scalars: [String: String], meta: [String: String]) {
        let parser = StatusXMLParser()
        parser.parse(xml)
        return (parser.scalars, parser.meta)
    }

    static func parsePlaylist(_ xml: String) -> [Leaf] {
        let parser = PlaylistXMLParser()
        parser.parse(xml)
        return parser.leaves
    }

    static func isLoopback(host: String) -> Bool {
        let normalized = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized == "localhost" || normalized == "127.0.0.1"
            || normalized == "::1" || normalized == "[::1]"
    }

    static func state(
        scalars: [String: String],
        meta: [String: String],
        currentName: String?,
        now: Date = Date(),
        isLocalHost: Bool = false
    ) -> PlaybackState? {
        let state = scalars["state"]?.lowercased()
        guard state == "playing" || state == "paused" else { return nil }
        let title = nonEmpty(meta["title"]) ?? nonEmpty(currentName) ?? ""
        guard !title.isEmpty else { return nil }
        let length = Double(scalars["length"] ?? "")
        let repeatMode: RepeatMode?
        if scalars["repeat"] == "true" {
            repeatMode = .one
        } else if scalars["loop"] == "true" {
            repeatMode = .all
        } else if scalars["repeat"] != nil || scalars["loop"] != nil {
            repeatMode = .off
        } else {
            repeatMode = nil
        }
        return PlaybackState(
            track: Track(
                title: title,
                artist: meta["artist"] ?? "",
                album: meta["album"] ?? "",
                duration: (length ?? 0) > 0 ? length : nil,
                artworkURL: meta["arturl"].flatMap { artworkURL($0, isLocalHost: isLocalHost) }),
            status: state == "playing" ? .playing : .paused,
            position: Double(scalars["time"] ?? "") ?? 0,
            updatedAt: now,
            sourceBundleIdentifier: nil,
            shuffle: scalars["random"].map { $0 == "true" },
            repeatMode: repeatMode)
    }

    private static func artworkURL(_ raw: String, isLocalHost: Bool) -> URL? {
        if raw.hasPrefix("/") { return isLocalHost ? URL(fileURLWithPath: raw) : nil }
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" || (scheme == "file" && isLocalHost) else { return nil }
        return url
    }

    static func localFilePath(_ raw: String, isLocalHost: Bool = false) -> String? {
        guard isLocalHost, let url = URL(string: raw), url.isFileURL else { return nil }
        return url.path
    }

    static func queueItems(leaves: [Leaf], currentLeafID: Int?) -> [QueueItem] {
        let current = currentLeafID.flatMap { id in leaves.firstIndex { $0.id == id } }
        return leaves.enumerated().map { index, leaf in
            QueueItem(position: index, title: leaf.name, artist: "", isCurrent: index == current)
        }
    }

    private static func nonEmpty(_ s: String?) -> String? {
        guard let s, !s.isEmpty else { return nil }
        return s
    }
}

private final class StatusXMLParser: NSObject, XMLParserDelegate {
    private(set) var scalars: [String: String] = [:]
    private(set) var meta: [String: String] = [:]
    private var inMeta = false
    private var currentInfo: String?
    private var captureTag: String?
    private var buffer = ""

    func parse(_ xml: String) {
        guard let data = xml.data(using: .utf8) else { return }
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.parse()
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        buffer = ""
        if elementName == "category", attributeDict["name"] == "meta" {
            inMeta = true
        } else if elementName == "info", inMeta {
            currentInfo = attributeDict["name"]
        } else if !inMeta {
            captureTag = elementName
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        if elementName == "category" {
            inMeta = false
        } else if elementName == "info", inMeta, let currentInfo {
            meta[currentInfo] = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            self.currentInfo = nil
        } else if elementName == captureTag {
            scalars[elementName] = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            captureTag = nil
        }
        buffer = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        buffer += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if let text = String(data: CDATABlock, encoding: .utf8) {
            buffer += text
        }
    }
}

private final class PlaylistXMLParser: NSObject, XMLParserDelegate {
    private(set) var leaves: [VLCWire.Leaf] = []
    /// Ancestor node ids; leaves count only under node id "1" (Playlist).
    private var nodeStack: [String?] = []

    func parse(_ xml: String) {
        guard let data = xml.data(using: .utf8) else { return }
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.parse()
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        if elementName == "node" {
            nodeStack.append(attributeDict["id"])
        } else if elementName == "leaf", nodeStack.contains("1"),
                  let id = attributeDict["id"].flatMap(Int.init) {
            leaves.append(VLCWire.Leaf(
                id: id,
                name: attributeDict["name"] ?? "",
                duration: attributeDict["duration"].flatMap(Double.init),
                uri: attributeDict["uri"]))
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        if elementName == "node" {
            _ = nodeStack.popLast()
        }
    }
}

/// Playback source for VLC over its HTTP interface. Requires the web
/// interface enabled in VLC; its password lives in the Keychain.
@MainActor
final class VLCSource: PlaybackSource {
    let id: SourceID = .vlc
    var onUpdate: ((PlaybackState?) -> Void)?
    var onError: ((String?) -> Void)?

    var supportsQueue: Bool { true }
    var supportsQueueJump: Bool { true }

    private let host: String
    private let port: Int
    private let isLocalHost: Bool
    private var timer: Timer?
    private var running = false
    private var polling = false
    private var pollRequestedWhileInFlight = false
    private var generation = 0
    private var lifecycle = 0
    private var lastState = PlaybackState.idle
    private var lastErrorText: String?
    private var lastStatusString: String?
    private var lastRandom: Bool?
    private var lastLoop: Bool?
    private var lastRepeat: Bool?
    /// Leaf ids in playlist order from the last fetch; jump addressing
    /// uses leaf ids, the UI addresses rows by position.
    private var leafIDByPosition: [Int: Int] = [:]

    private var unreachableMessage: String {
        "VLC unreachable at \(host):\(port). Enable the web interface in VLC and set its password in Settings."
    }

    init(host: String, port: Int) {
        self.host = host
        self.port = port
        self.isLocalHost = VLCWire.isLoopback(host: host)
    }

    func start() {
        guard timer == nil else { return }
        running = true
        lifecycle += 1
        polling = false
        pollRequestedWhileInFlight = false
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
        polling = false
        pollRequestedWhileInFlight = false
        generation += 1
        lifecycle += 1
        lastErrorText = nil
        onError?(nil)
        publish(nil)
    }

    func send(_ command: PlaybackCommand) {
        guard running else { return }
        var paths: [String] = []
        switch command {
        case .playPause:
            paths.append("status.xml?command=pl_pause")
        case .play:
            paths.append(lastStatusString == "paused" ? "status.xml?command=pl_pause" : "status.xml?command=pl_play")
        case .pause:
            if lastStatusString == "playing" {
                paths.append("status.xml?command=pl_pause")
            }
        case .stop:
            paths.append("status.xml?command=pl_stop")
        case .next:
            paths.append("status.xml?command=pl_next")
        case .previous:
            paths.append("status.xml?command=pl_previous")
        case .seek(let seconds):
            paths.append("status.xml?command=seek&val=\(Int(max(0, seconds)))")
        case .seekRelative:
            return
        case .setShuffle(let on):
            // pl_random toggles; only send when the target differs.
            if let lastRandom, lastRandom != on {
                paths.append("status.xml?command=pl_random")
            }
        case .setRepeat(let mode):
            let target: (loop: Bool, repeat: Bool)
            switch mode {
            case .off: target = (false, false)
            case .all: target = (true, false)
            case .one: target = (false, true)
            }
            if let lastLoop, lastLoop != target.loop {
                paths.append("status.xml?command=pl_loop")
            }
            if let lastRepeat, lastRepeat != target.repeat {
                paths.append("status.xml?command=pl_repeat")
            }
        case .playAtPosition(let position):
            if let leafID = leafIDByPosition[position] {
                paths.append("status.xml?command=in_play&id=\(leafID)")
            }
        }
        guard !paths.isEmpty else { return }
        let token = lifecycle
        Task { @MainActor [weak self] in
            guard let self else { return }
            for path in paths {
                _ = await self.fetch(path)
                guard self.running, self.lifecycle == token else { return }
            }
            try? await Task.sleep(for: .milliseconds(300))
            guard self.running, self.lifecycle == token else { return }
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
            guard let playlistXML = await self.fetch("playlist.xml") else {
                completion([])
                return
            }
            let leaves = VLCWire.parsePlaylist(playlistXML)
            self.leafIDByPosition = Dictionary(
                uniqueKeysWithValues: leaves.enumerated().map { ($0.offset, $0.element.id) })
            var currentLeafID: Int?
            if let statusXML = await self.fetch("status.xml") {
                currentLeafID = VLCWire.parseStatus(statusXML).scalars["currentplid"].flatMap { Int($0) }
            }
            guard self.running, self.lifecycle == token else {
                completion([])
                return
            }
            completion(VLCWire.queueItems(leaves: leaves, currentLeafID: currentLeafID))
        }
    }

    // MARK: - Polling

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
            guard let statusXML = await self.fetch("status.xml") else {
                guard self.running, self.generation == gen else { return }
                self.reportError(self.unreachableMessage)
                self.publish(nil)
                return
            }
            let (scalars, meta) = VLCWire.parseStatus(statusXML)
            self.lastStatusString = scalars["state"]?.lowercased()
            self.lastRandom = scalars["random"].map { $0 == "true" }
            self.lastLoop = scalars["loop"].map { $0 == "true" }
            self.lastRepeat = scalars["repeat"].map { $0 == "true" }
            let currentLeafID = scalars["currentplid"].flatMap { Int($0) }
            var currentName: String?
            var currentURI: String?
            if let playlistXML = await self.fetch("playlist.xml") {
                let leaves = VLCWire.parsePlaylist(playlistXML)
                self.leafIDByPosition = Dictionary(
                    uniqueKeysWithValues: leaves.enumerated().map { ($0.offset, $0.element.id) })
                currentName = leaves.first { $0.id == currentLeafID }?.name
                currentURI = leaves.first { $0.id == currentLeafID }?.uri
            }
            guard self.running, self.generation == gen else { return }
            self.reportError(nil)
            var nextState = VLCWire.state(
                scalars: scalars, meta: meta, currentName: currentName, isLocalHost: self.isLocalHost)
            if let uri = currentURI, let path = VLCWire.localFilePath(uri, isLocalHost: self.isLocalHost) {
                nextState?.track?.localPath = path
            }
            self.publish(nextState)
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

    private func fetch(_ path: String) async -> String? {
        guard let url = URL(string: "http://\(host):\(port)/requests/\(path)") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        let password = VLCKeychain.password() ?? ""
        let credentials = Data(":\(password)".utf8).base64EncodedString()
        request.setValue("Basic \(credentials)", forHTTPHeaderField: "Authorization")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
