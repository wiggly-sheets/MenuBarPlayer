import Foundation

/// Pure conversions for the Plexamp Companion (controller) API on
/// 127.0.0.1:32500 plus the local PlayQueue.json the app writes.
enum PlexampWire {
    typealias Attrs = [String: String]

    struct Entry {
        var playQueueItemID: String?
        var ratingKey: String?
        var key: String
        var title: String
        var artist: String
        var album: String
        var artPath: String? = nil
        var thumbPath: String? = nil
        var parentRatingKey: String? = nil
        var grandparentRatingKey: String? = nil
    }

    struct QueueFile {
        var entries: [Entry]
        var selectedItemID: String?
        var selectedRatingKey: String?
    }

    // MARK: - XML

    private final class AttrCollector: NSObject, XMLParserDelegate {
        let elementName: String
        var collected: [Attrs] = []
        init(elementName: String) { self.elementName = elementName }
        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            if elementName == self.elementName {
                collected.append(attributeDict)
            }
        }
    }

    static func parseTimelines(_ data: Data) -> [Attrs] {
        let collector = AttrCollector(elementName: "Timeline")
        let parser = XMLParser(data: data)
        parser.delegate = collector
        _ = parser.parse()
        return collector.collected
    }

    static func parsePlayer(_ data: Data) -> Attrs? {
        let collector = AttrCollector(elementName: "Player")
        let parser = XMLParser(data: data)
        parser.delegate = collector
        _ = parser.parse()
        return collector.collected.first
    }

    /// First non-stopped music timeline, if any.
    static func pickTimeline(_ timelines: [Attrs]) -> Attrs? {
        timelines.first { timeline in
            let type = timeline["type"] ?? "music"
            guard type == "music" else { return false }
            return (timeline["state"] ?? "stopped") != "stopped"
        }
    }

    static func boolAttr(_ timeline: Attrs, _ key: String) -> Bool? {
        switch timeline[key] {
        case "1", "true": return true
        case "0", "false": return false
        default: return nil
        }
    }

    static func msToSeconds(_ value: String?) -> Double? {
        guard let value, let ms = Double(value), ms > 0 else { return nil }
        return ms / 1000
    }

    static func joinedEntry(timeline: Attrs, entries: [Entry]) -> Entry? {
        if let id = timeline["playQueueItemID"], !id.isEmpty,
           let entry = entries.first(where: { $0.playQueueItemID == id }) {
            return entry
        }
        if let ratingKey = timeline["ratingKey"], !ratingKey.isEmpty,
           let entry = entries.first(where: { $0.ratingKey == ratingKey }) {
            return entry
        }
        if let key = timeline["key"], !key.isEmpty,
           let entry = entries.first(where: { $0.key == key }) {
            return entry
        }
        return nil
    }

    /// Metadata id embedded in an art/thumb path, if any.
    static func metadataID(from path: String?) -> String? {
        guard let path, path.hasPrefix("/library/metadata/") else { return nil }
        return path.dropFirst("/library/metadata/".count).split(separator: "/").first.map(String.init)
    }

    /// Album cover path: the candidate tagged with the album (parent)
    /// rating key; Plexamp queues tag `art` with the artist instead.
    static func albumCoverPath(_ entry: Entry?) -> String? {
        guard let entry else { return nil }
        if let parent = entry.parentRatingKey, !parent.isEmpty {
            if metadataID(from: entry.artPath) == parent { return entry.artPath }
            if metadataID(from: entry.thumbPath) == parent { return entry.thumbPath }
            return entry.thumbPath ?? entry.artPath
        }
        return entry.artPath ?? entry.thumbPath
    }

    /// Cover URL on the Plex server named by the timeline attrs, using
    /// the user's own token read from Plexamp storage at runtime.
    /// Part key from PMS metadata XML: first <Part key="..."> attribute.
    static func partKey(fromXML data: Data) -> String? {
        guard let xml = String(data: data, encoding: .utf8),
              let partRange = xml.range(of: "<Part ") else { return nil }
        let tail = xml[partRange.lowerBound...]
        guard let keyRange = tail.range(of: "key=\"") else { return nil }
        let rest = tail[keyRange.upperBound...]
        return rest.split(separator: "\"", maxSplits: 1).first.map(String.init)
    }

    /// Direct stream URL for a metadata item part on the timeline server.
    /// partKey is the full PMS path ("/library/parts/...").
    static func streamURL(timeline: Attrs, token: String?, partKey: String) -> URL? {
        guard let token, !token.isEmpty,
              let proto = timeline["protocol"], !proto.isEmpty,
              let address = timeline["address"], !address.isEmpty,
              let port = timeline["port"], !port.isEmpty else { return nil }
        let encoded = token.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? token
        return URL(string: "\(proto)://\(address):\(port)\(partKey)?X-Plex-Token=\(encoded)")
    }

    /// Fingerprint for a resolved stream URL: the item, server endpoint and
    /// token must all match or the cached URL is stale.
    static func streamCacheKey(timeline: Attrs, token: String?) -> String? {
        guard let token, !token.isEmpty,
              let ratingKey = timeline["ratingKey"], !ratingKey.isEmpty,
              let proto = timeline["protocol"], !proto.isEmpty,
              let address = timeline["address"], !address.isEmpty,
              let port = timeline["port"], !port.isEmpty else { return nil }
        return [ratingKey, proto, address, port, token].joined(separator: "\u{1F}")
    }

    static func artworkURL(entry: Entry?, timeline: Attrs, token: String?) -> URL? {
        guard let token, !token.isEmpty,
              let proto = timeline["protocol"], !proto.isEmpty,
              let address = timeline["address"], !address.isEmpty,
              let port = timeline["port"], !port.isEmpty,
              let path = albumCoverPath(entry), !path.isEmpty else { return nil }
        let encoded = token.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? token
        return URL(string: "\(proto)://\(address):\(port)\(path)?X-Plex-Token=\(encoded)")
    }
    static func state(timeline: Attrs, entries: [Entry], now: Date = Date(), artworkToken: String? = nil) -> PlaybackState? {
        let status: PlaybackStatus
        switch timeline["state"] {
        case "playing": status = .playing
        case "paused", "buffering": status = .paused
        default: return nil
        }
        let entry = joinedEntry(timeline: timeline, entries: entries)
        let title = timeline["title"] ?? entry?.title ?? ""
        guard !title.isEmpty else { return nil }
        let controllable = Set((timeline["controllable"] ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty })
        let repeatMode: RepeatMode?
        if controllable.isEmpty || controllable.contains("repeat") {
            switch timeline["repeat"] {
            case "0": repeatMode = .off
            case "1": repeatMode = .one
            case "2": repeatMode = .all
            default: repeatMode = nil
            }
        } else {
            repeatMode = nil
        }
        let shuffle: Bool? = controllable.isEmpty
            ? boolAttr(timeline, "shuffle")
            : (controllable.contains("shuffle") ? (boolAttr(timeline, "shuffle") ?? false) : nil)
        let positionMs = timeline["time"].flatMap { Double($0) } ?? 0
        return PlaybackState(
            track: Track(
                title: title,
                artist: entry?.artist ?? timeline["grandparentTitle"] ?? "",
                album: entry?.album ?? timeline["parentTitle"] ?? "",
                duration: msToSeconds(timeline["duration"]),
                artworkURL: artworkURL(entry: entry, timeline: timeline, token: artworkToken)),
            status: status,
            position: max(0, positionMs / 1000),
            updatedAt: now,
            sourceBundleIdentifier: nil,
            shuffle: shuffle,
            repeatMode: repeatMode)
    }

    // MARK: - PlayQueue.json

    static func stringID(_ value: Any?) -> String? {
        if let number = value as? NSNumber { return number.stringValue }
        if let text = value as? String, !text.isEmpty { return text }
        return nil
    }

    static func parseQueueFile(_ data: Data) -> QueueFile? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let container: [String: Any]?
        if let dataDict = root["data"] as? [String: Any] {
            container = dataDict["MediaContainer"] as? [String: Any]
        } else {
            container = root["MediaContainer"] as? [String: Any] ?? root
        }
        guard let container else { return nil }
        let rawEntries = container["Metadata"] as? [[String: Any]] ?? []
        var entries: [Entry] = []
        for raw in rawEntries {
            let ratingKey = stringID(raw["ratingKey"])
            let key = (raw["key"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? ratingKey.map { "/library/metadata/\($0)" }
                ?? ""
            entries.append(Entry(
                playQueueItemID: stringID(raw["playQueueItemID"]),
                ratingKey: ratingKey,
                key: key,
                title: (raw["title"] as? String) ?? "Unknown",
                artist: (raw["grandparentTitle"] as? String) ?? "",
                album: (raw["parentTitle"] as? String) ?? "",
                artPath: raw["art"] as? String,
                thumbPath: raw["thumb"] as? String, parentRatingKey: stringID(raw["parentRatingKey"]), grandparentRatingKey: stringID(raw["grandparentRatingKey"]) ))
        }
        return QueueFile(
            entries: entries,
            selectedItemID: stringID(container["playQueueSelectedItemID"]),
            selectedRatingKey: stringID(container["playQueueSelectedMetadataItemID"]))
    }

    static func queueItems(entries: [Entry], currentPlayQueueItemID: String?, currentRatingKey: String?, selectedItemID: String?) -> [QueueItem] {
        var currentIndex: Int? = nil
        if let currentPlayQueueItemID, !currentPlayQueueItemID.isEmpty {
            currentIndex = entries.firstIndex { $0.playQueueItemID == currentPlayQueueItemID }
        }
        if currentIndex == nil, let currentRatingKey, !currentRatingKey.isEmpty {
            currentIndex = entries.firstIndex { $0.ratingKey == currentRatingKey }
        }
        if currentIndex == nil, let selectedItemID, !selectedItemID.isEmpty {
            currentIndex = entries.firstIndex { $0.playQueueItemID == selectedItemID }
        }
        return entries.enumerated().map { index, entry in
            QueueItem(
                position: index,
                title: entry.title,
                artist: entry.artist,
                isCurrent: index == currentIndex,
                identifier: entry.key.isEmpty ? nil : entry.key)
        }
    }
}

/// Plexamp via its Companion (controller) HTTP API on localhost.
/// No token needed on 127.0.0.1:32500. Queue metadata comes from the
/// local PlayQueue.json file; the timeline poll supplies state.
@MainActor
final class PlexampSource: PlaybackSource {
    let id: SourceID = .plexamp
    var onUpdate: ((PlaybackState?) -> Void)?
    var onError: ((String?) -> Void)?
    var supportsQueue: Bool { true }
    var supportsQueueJump: Bool { true }

    static let baseURL = "http://127.0.0.1:32500"
    static var playQueuePath: String {
        let home = NSHomeDirectory()
        return "\(home)/Library/Application Support/tv.plex.plexamp/PlayQueue.json"
    }
    static let unreachableMessage = "Plexamp unreachable at 127.0.0.1:32500. Open Plexamp and keep Companion enabled."

    var session: URLSession = .shared
    var requestTimeout: TimeInterval = 5
    var queueFilePath: String = PlexampSource.playQueuePath
    var tokenProvider: () -> String? = {
        if let manual = PlexampKeychain.token(), !manual.isEmpty { return manual }
        return PlexampSource.storedToken(asyncStoragePath: PlexampSource.asyncStoragePath)
    }

    nonisolated static var asyncStoragePath: String {
        NSHomeDirectory() + "/Library/Application Support/tv.plex.plexamp/AsyncStorage.json"
    }

    nonisolated static func storedToken(asyncStoragePath: String) -> String? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: asyncStoragePath)),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = dict["@Plexamp:user:token"] as? String, !token.isEmpty else { return nil }
        return token
    }

    private var timer: Timer?
    var running = false
    private var generation = 0
    private var lifecycle = 0
    private var pollingInFlight = false
    private var pollRequestedWhileInFlight = false
    private var commandID = 1
    private var lastState = PlaybackState.idle
    private var lastErrorText: String?
    private var lastEntries: [PlexampWire.Entry] = []
    private var lastTimeline: PlexampWire.Attrs?
    private var lastSelectedItemID: String?
    private var artworkHandle: String?

    private func nextCommandID() -> Int {
        defer { commandID += 1 }
        return commandID
    }

    // MARK: - Lifecycle

    func start() {
        guard !running else { return }
        lifecycle += 1
        running = true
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
        invalidateStreams()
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
            let path = await self.commandPath(for: command)
            if let path {
                _ = await self.get(path)
            }
            guard self.running, self.generation == gen else { return }
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard self.running, self.generation == gen else { return }
            self.poll()
        }
    }

    private func commandPath(for command: PlaybackCommand) async -> String? {
        switch command {
        case .playPause:
            return "/player/playback/playPause?commandID=\(nextCommandID())&type=music"
        case .play:
            return "/player/playback/play?commandID=\(nextCommandID())&type=music"
        case .pause:
            return "/player/playback/pause?commandID=\(nextCommandID())&type=music"
        case .stop:
            return "/player/playback/stop?commandID=\(nextCommandID())&type=music"
        case .next:
            return "/player/playback/skipNext?commandID=\(nextCommandID())&type=music"
        case .previous:
            return "/player/playback/skipPrevious?commandID=\(nextCommandID())&type=music"
        case .seek(let seconds):
            let ms = Int(max(0, seconds) * 1000)
            return "/player/playback/seekTo?commandID=\(nextCommandID())&offset=\(ms)&type=music"
        case .seekRelative:
            return nil
        case .setShuffle(let on):
            guard lastState.shuffle != nil else { return nil }
            return "/player/playback/setParameters?commandID=\(nextCommandID())&shuffle=\(on ? 1 : 0)&type=music"
        case .setRepeat(let mode):
            guard lastState.repeatMode != nil else { return nil }
            let value: Int
            switch mode {
            case .off: value = 0
            case .one: value = 1
            case .all: value = 2
            }
            return "/player/playback/setParameters?commandID=\(nextCommandID())&repeat=\(value)&type=music"
        case .playAtPosition(let position):
            if let queueFile = readQueueFile() {
                refresh(from: queueFile)
            }
            guard lastEntries.indices.contains(position), !lastEntries[position].key.isEmpty else { return nil }
            let key = lastEntries[position].key
                .replacingOccurrences(of: "&", with: "%26")
                .replacingOccurrences(of: "?", with: "%3F")
                .replacingOccurrences(of: "#", with: "%23")
            return "/player/playback/skipTo?commandID=\(nextCommandID())&key=\(key)&type=music"
        }
    }

    func fetchQueue(completion: @escaping ([QueueItem]) -> Void) {
        let token = lifecycle
        Task { @MainActor [weak self] in
            guard let self else { completion([]); return }
            var timeline = self.lastTimeline
            if timeline == nil {
                timeline = await self.fetchTimeline()
                guard self.running, self.lifecycle == token else { completion([]); return }
                if let timeline { self.lastTimeline = timeline }
            }
            guard self.running, self.lifecycle == token else { completion([]); return }
            if let queueFile = self.readQueueFile() {
                self.refresh(from: queueFile)
            }
            completion(PlexampWire.queueItems(
                entries: self.lastEntries,
                currentPlayQueueItemID: timeline?["playQueueItemID"],
                currentRatingKey: timeline?["ratingKey"],
                selectedItemID: self.lastSelectedItemID))
        }
    }

    // MARK: - Polling / HTTP

    private func readQueueFile() -> PlexampWire.QueueFile? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: queueFilePath)) else { return nil }
        return PlexampWire.parseQueueFile(data)
    }

    private func refresh(from queueFile: PlexampWire.QueueFile) {
        lastEntries = queueFile.entries
        lastSelectedItemID = queueFile.selectedItemID
    }

    private func get(_ path: String) async -> Data? {
        guard let url = URL(string: Self.baseURL + path) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = requestTimeout
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 200 else { return nil }
        return data
    }

    private func fetchTimeline() async -> PlexampWire.Attrs? {
        guard let data = await get("/player/timeline/poll?commandID=\(nextCommandID())&wait=0") else { return nil }
        return PlexampWire.pickTimeline(PlexampWire.parseTimelines(data))
    }

    private var streamCache: (key: String, handle: String)?
    private var streamResolution: (id: Int, key: String, task: Task<String?, Never>)?
    private var streamResolutionID = 0

    private func invalidateStreamURLs() {
        streamResolution?.task.cancel()
        streamResolution = nil
        streamResolutionID += 1
        if let cached = streamCache {
            WaveformStreamRegistry.shared.unregister(cached.handle)
            streamCache = nil
        }
    }

    private func invalidateStreams() {
        invalidateStreamURLs()
        if let artwork = artworkHandle {
            WaveformStreamRegistry.shared.unregister(artwork)
            artworkHandle = nil
        }
    }

    /// Direct PMS stream URL for the timeline item, cached per
    /// ratingKey/server/token and shared while a resolution is in flight.
    func streamURL(timeline: PlexampWire.Attrs, token: String?) async -> String? {
        guard let token, !token.isEmpty,
              let key = PlexampWire.streamCacheKey(timeline: timeline, token: token) else {
            invalidateStreamURLs()
            return nil
        }
        if let cached = streamCache, cached.key == key { return cached.handle }
        if let pending = streamResolution, pending.key == key {
            return await pending.task.value
        }
        invalidateStreamURLs()
        let id = streamResolutionID
        let task: Task<String?, Never> = Task { @MainActor [weak self] in
            guard let self else { return nil }
            return await self.resolveStreamURL(id: id, key: key, timeline: timeline, token: token)
        }
        streamResolution = (id: id, key: key, task: task)
        let handle = await task.value
        guard streamResolution?.id == id else { return nil }
        streamResolution = nil
        return handle
    }

    private func resolveStreamURL(id: Int, key: String, timeline: PlexampWire.Attrs, token: String) async -> String? {
        guard !Task.isCancelled,
              let ratingKey = timeline["ratingKey"], !ratingKey.isEmpty,
              let proto = timeline["protocol"], !proto.isEmpty,
              let address = timeline["address"], !address.isEmpty,
              let port = timeline["port"], !port.isEmpty else { return nil }
        let encoded = token.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? token
        guard let url = URL(string: "\(proto)://\(address):\(port)/library/metadata/\(ratingKey)?checkFiles=1&X-Plex-Token=\(encoded)") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = requestTimeout
        guard let (data, response) = try? await session.data(for: request),
              !Task.isCancelled,
              streamResolution?.id == id,
              (response as? HTTPURLResponse)?.statusCode == 200,
              let partKey = PlexampWire.partKey(fromXML: data),
              let stream = PlexampWire.streamURL(timeline: timeline, token: token, partKey: partKey) else { return nil }
        guard !Task.isCancelled, streamResolution?.id == id else { return nil }
        let handle = WaveformStreamRegistry.shared.register(stream)
        streamCache = (key: key, handle: handle)
        return handle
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
            guard let data = await self.get("/player/timeline/poll?commandID=\(self.nextCommandID())&wait=0") else {
                guard self.running, self.lifecycle == token else { return }
                self.reportError(Self.unreachableMessage)
                self.lastTimeline = nil
                self.publish(nil)
                return
            }
            guard let timeline = PlexampWire.pickTimeline(PlexampWire.parseTimelines(data)) else {
                guard self.running, self.lifecycle == token else { return }
                self.reportError(nil)
                self.lastTimeline = nil
                self.publish(nil)
                return
            }
            guard self.running, self.lifecycle == token else { return }
            if let queueFile = self.readQueueFile() {
                self.refresh(from: queueFile)
            }
            self.lastTimeline = timeline
            self.reportError(nil)
            let tokenValue = self.tokenProvider()
            let key = tokenValue.flatMap { PlexampWire.streamCacheKey(timeline: timeline, token: $0) }
            if key == nil { self.invalidateStreams() }
            var state = PlexampWire.state(timeline: timeline, entries: self.lastEntries, artworkToken: tokenValue)
            let resolvedTrack = state?.track
            if var current = state {
                if let key, let cached = self.streamCache, cached.key == key {
                    current.track?.localPath = cached.handle
                }
                if let artwork = current.track?.artworkURL {
                    let registered = WaveformStreamRegistry.shared.register(artwork)
                    if self.artworkHandle != registered {
                        if let old = self.artworkHandle {
                            WaveformStreamRegistry.shared.unregister(old)
                        }
                        self.artworkHandle = registered
                    }
                    current.track?.artworkURL = URL(string: registered)
                }
                state = current
                if let key, self.streamCache?.key != key, self.streamResolution?.key != key {
                    self.resolveStreamInBackground(
                        timeline: timeline, token: tokenValue, track: resolvedTrack, lifecycle: self.lifecycle)
                }
            }
            guard self.running, self.lifecycle == token else { return }
            self.publish(state)
        }
    }

    private func resolveStreamInBackground(
        timeline: PlexampWire.Attrs, token: String?, track: Track?, lifecycle: Int
    ) {
        guard let track else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard let handle = await self.streamURL(timeline: timeline, token: token) else { return }
            guard self.running, self.lifecycle == lifecycle,
                  let current = self.lastState.track,
                  current.title == track.title,
                  current.artist == track.artist,
                  current.album == track.album,
                  current.duration == track.duration,
                  current.localPath != handle else { return }
            var patched = self.lastState
            patched.track?.localPath = handle
            self.publish(patched)
        }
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