import Foundation
import Testing
@testable import MenuBarPlayer

@Suite("Plexamp wire")
struct PlexampWireTests {
    private let queueJSON = """
    {"version":1,"data":{"MediaContainer":{"playQueueID":1544,"playQueueSelectedItemID":19802,"playQueueSelectedMetadataItemID":"48558","Metadata":[
      {"playQueueItemID":19801,"ratingKey":"48570","key":"/library/metadata/48570","title":"Song One","grandparentTitle":"Artist One","parentTitle":"Album One","duration":160365},
      {"playQueueItemID":19802,"ratingKey":48558,"key":"/library/metadata/48558","title":"Song Two","grandparentTitle":"Artist Two","parentTitle":"Album Two","duration":200000},
      {"title":"Song Three","grandparentTitle":"Artist Three","parentTitle":"Album Three"}
    ]}}}
    """

    private var entries: [PlexampWire.Entry] {
        PlexampWire.parseQueueFile(Data(queueJSON.utf8))?.entries ?? []
    }

    @Test func parseTimelinesAndPlayer() {
        let xml = """
        <Response><Timeline type="music" state="playing" time="7000" duration="200000" playQueueItemID="19802" ratingKey="48558" shuffle="1" repeat="2"/><Timeline type="video" state="playing"/></Response>
        """
        let timelines = PlexampWire.parseTimelines(Data(xml.utf8))
        #expect(timelines.count == 2)
        let picked = PlexampWire.pickTimeline(timelines)
        #expect(picked?["playQueueItemID"] == "19802")

        let resources = """
        <Response><Player machineIdentifier="abc123" protocolCapabilities="timeline,playback,playqueues"/></Response>
        """
        let player = PlexampWire.parsePlayer(Data(resources.utf8))
        #expect(player?["machineIdentifier"] == "abc123")
    }

    @Test func stoppedTimelineNotPicked() {
        let xml = """
        <Response><Timeline type="music" state="stopped" time="0"/></Response>
        """
        #expect(PlexampWire.pickTimeline(PlexampWire.parseTimelines(Data(xml.utf8))) == nil)
    }

    @Test func stateJoinsQueueEntry() {
        let xml = """
        <Response><Timeline type="music" state="paused" time="7000" duration="200000" playQueueItemID="19802" ratingKey="48558" shuffle="0" repeat="1"/></Response>
        """
        let timeline = PlexampWire.pickTimeline(PlexampWire.parseTimelines(Data(xml.utf8)))!
        let state = PlexampWire.state(timeline: timeline, entries: entries)
        #expect(state?.track?.title == "Song Two")
        #expect(state?.track?.artist == "Artist Two")
        #expect(state?.track?.album == "Album Two")
        #expect(state?.status == .paused)
        #expect(state?.position == 7)
        #expect(state?.track?.duration == 200)
        #expect(state?.shuffle == false)
        #expect(state?.repeatMode == .one)
    }

    @Test func artworkURLFromEntryArtAndTimelineServer() {
        var entry = PlexampWire.Entry(playQueueItemID: "1", ratingKey: "9", key: "/library/metadata/9", title: "T", artist: "A", album: "B")
        entry.artPath = "/library/metadata/9/art/1"
        entry.thumbPath = "/library/metadata/9/thumb/2"
        let timeline: PlexampWire.Attrs = ["protocol": "https", "address": "example.plex.direct", "port": "32400"]
        #expect(PlexampWire.artworkURL(entry: entry, timeline: timeline, token: "TEST")?.absoluteString == "https://example.plex.direct:32400/library/metadata/9/art/1?X-Plex-Token=TEST")
        #expect(PlexampWire.artworkURL(entry: entry, timeline: timeline, token: nil) == nil)
    }

    @Test func stateNilWithoutJoinableTitle() {
        let timeline: PlexampWire.Attrs = ["state": "playing", "playQueueItemID": "999"]
        #expect(PlexampWire.state(timeline: timeline, entries: entries) == nil)
    }

    @Test func queueItemsMarkCurrentAndCarryKeys() {
        let file = PlexampWire.parseQueueFile(Data(queueJSON.utf8))!
        #expect(file.selectedItemID == "19802")
        #expect(file.selectedRatingKey == "48558")
        let items = PlexampWire.queueItems(entries: file.entries, currentPlayQueueItemID: nil, currentRatingKey: nil, selectedItemID: file.selectedItemID)
        #expect(items.map(\.title) == ["Song One", "Song Two", "Song Three"])
        #expect(items.map(\.isCurrent) == [false, true, false])
        #expect(items.map(\.identifier) == ["/library/metadata/48570", "/library/metadata/48558", nil])

        let byTimeline = PlexampWire.queueItems(entries: file.entries, currentPlayQueueItemID: "19801", currentRatingKey: "48558", selectedItemID: nil)
        #expect(byTimeline.map(\.isCurrent) == [true, false, false])
    }

    @Test func controllableListGatesShuffleAndRepeat() {
        let xml = """
        <Response><Timeline type="music" state="playing" time="7000" duration="200000" playQueueItemID="19802" ratingKey="48558" shuffle="1" repeat="2" controllable="volume,skipNext"/></Response>
        """
        let timeline = PlexampWire.pickTimeline(PlexampWire.parseTimelines(Data(xml.utf8)))!
        let state = PlexampWire.state(timeline: timeline, entries: entries)
        #expect(state?.track?.title == "Song Two")
        #expect(state?.shuffle == nil)
        #expect(state?.repeatMode == nil)
    }

    @Test func controllableListAllowsShuffleAndRepeat() {
        let xml = """
        <Response><Timeline type="music" state="playing" time="7000" duration="200000" playQueueItemID="19802" ratingKey="48558" shuffle="1" repeat="2" controllable="shuffle,repeat"/></Response>
        """
        let timeline = PlexampWire.pickTimeline(PlexampWire.parseTimelines(Data(xml.utf8)))!
        let state = PlexampWire.state(timeline: timeline, entries: entries)
        #expect(state?.shuffle == true)
        #expect(state?.repeatMode == .all)
    }

    @Test func controllableShuffleWithoutRepeatLeavesRepeatUnavailable() {
        let xml = """
        <Response><Timeline type="music" state="playing" time="7000" duration="200000" playQueueItemID="19802" ratingKey="48558" shuffle="0" repeat="1" controllable="shuffle"/></Response>
        """
        let timeline = PlexampWire.pickTimeline(PlexampWire.parseTimelines(Data(xml.utf8)))!
        let state = PlexampWire.state(timeline: timeline, entries: entries)
        #expect(state?.shuffle == false)
        #expect(state?.repeatMode == nil)
    }
}

@Suite("Plexamp album cover")
struct PlexampAlbumCoverTests {
    @Test func artworkPrefersAlbumPathOverArtistArt() {
        let entry = PlexampWire.Entry(
            playQueueItemID: "19922", ratingKey: "119916", key: "/library/metadata/119916",
            title: "Song", artist: "Artist", album: "Album",
            artPath: "/library/metadata/119875/art/1",
            thumbPath: "/library/metadata/119914/thumb/2",
            parentRatingKey: "119914", grandparentRatingKey: "119875")
        let timeline: [String: String] = ["protocol": "https", "address": "example.plex.direct", "port": "32400"]
        let url = PlexampWire.artworkURL(entry: entry, timeline: timeline, token: "TEST")
        #expect(url?.absoluteString == "https://example.plex.direct:32400/library/metadata/119914/thumb/2?X-Plex-Token=TEST")
    }
}

@Suite("Plexamp stream")
struct PlexampStreamTests {
    @Test func partKeyAndStreamURL() {
        let xml = "<MediaContainer><Video><Media><Part key=\"/library/parts/7/8/song.flac\"/></Media></Video></MediaContainer>"
        #expect(PlexampWire.partKey(fromXML: Data(xml.utf8)) == "/library/parts/7/8/song.flac")
        let timeline: [String: String] = ["protocol": "https", "address": "example.plex.direct", "port": "32400"]
        let url = PlexampWire.streamURL(timeline: timeline, token: "TEST", partKey: "/library/parts/7/8/song.flac")
        #expect(url?.absoluteString == "https://example.plex.direct:32400/library/parts/7/8/song.flac?X-Plex-Token=TEST")
    }
}

final class PlexampStubURLProtocol: URLProtocol {
    struct Reply {
        var status: Int = 200
        var data: Data
        var delay: TimeInterval = 0
    }

    private static let lock = NSLock()
    private static var handler: ((URLRequest) -> Reply)?
    private static var recorded: [URLRequest] = []

    static func reset(_ handler: @escaping (URLRequest) -> Reply) {
        lock.lock()
        self.handler = handler
        recorded = []
        lock.unlock()
    }

    static func requests() -> [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    private static func reply(for request: URLRequest) -> Reply? {
        lock.lock()
        defer { lock.unlock() }
        recorded.append(request)
        return handler?(request)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let request = self.request
        guard let reply = Self.reply(for: request), let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let deliver = { [weak self] in
            guard let self else { return }
            let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: nil)!
            self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            self.client?.urlProtocol(self, didLoad: reply.data)
            self.client?.urlProtocolDidFinishLoading(self)
        }
        if reply.delay > 0 {
            DispatchQueue.global().asyncAfter(deadline: .now() + reply.delay, execute: deliver)
        } else {
            deliver()
        }
    }

    override func stopLoading() {}
}

@Suite("Plexamp source", .serialized)
struct PlexampSourceTests {
    private let queueJSON = """
    {"version":1,"data":{"MediaContainer":{"playQueueSelectedItemID":19802,"playQueueSelectedMetadataItemID":"48558","Metadata":[
      {"playQueueItemID":19801,"ratingKey":"48570","key":"/library/metadata/48570","title":"Song One","grandparentTitle":"Artist One","parentTitle":"Album One"},
      {"playQueueItemID":19802,"ratingKey":"48558","key":"/library/metadata/48558","title":"Song Two","grandparentTitle":"Artist Two","parentTitle":"Album Two"}
    ]}}}
    """
    private let timeline: PlexampWire.Attrs = [
        "ratingKey": "48558", "protocol": "https", "address": "plex.example", "port": "32400",
    ]
    private let metadataXML = Data("<MediaContainer><Video><Media><Part key=\"/library/parts/1/song.flac\"/></Media></Video></MediaContainer>".utf8)

    @MainActor
    private func makeSource() -> PlexampSource {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PlexampStubURLProtocol.self]
        let source = PlexampSource()
        source.session = URLSession(configuration: config)
        source.tokenProvider = { "TOKEN" }
        return source
    }

    @Test func streamCacheKeyTracksTokenAndServer() {
        let key = PlexampWire.streamCacheKey(timeline: timeline, token: "TOKEN_A")
        #expect(key != nil)
        #expect(key != PlexampWire.streamCacheKey(timeline: timeline, token: "TOKEN_B"))
        var moved = timeline
        moved["address"] = "other.plex.direct"
        #expect(key != PlexampWire.streamCacheKey(timeline: moved, token: "TOKEN_A"))
        #expect(PlexampWire.streamCacheKey(timeline: timeline, token: nil) == nil)
        #expect(PlexampWire.streamCacheKey(timeline: timeline, token: "") == nil)
    }

    @Test func storedTokenReflectsAsyncStorageRewrite() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("AsyncStorage.json")
        try Data(#"{"@Plexamp:user:token":"TOKEN_A"}"#.utf8).write(to: file)
        #expect(PlexampSource.storedToken(asyncStoragePath: file.path) == "TOKEN_A")
        try Data(#"{"@Plexamp:user:token":"TOKEN_B"}"#.utf8).write(to: file)
        #expect(PlexampSource.storedToken(asyncStoragePath: file.path) == "TOKEN_B")
    }

    @Test @MainActor func streamURLDedupesConcurrentResolutionAndUsesTimeout() async {
        PlexampStubURLProtocol.reset { _ in
            PlexampStubURLProtocol.Reply(data: metadataXML, delay: 0.2)
        }
        let source = makeSource()
        source.requestTimeout = 3
        async let first = source.streamURL(timeline: timeline, token: "TOKEN")
        async let second = source.streamURL(timeline: timeline, token: "TOKEN")
        let results = await [first, second]
        #expect(results[0] != nil)
        #expect(results[0] == results[1])
        let requests = PlexampStubURLProtocol.requests()
        #expect(requests.count == 1)
        #expect(requests.first?.timeoutInterval == 3)
    }

    @Test @MainActor func streamURLRevalidatesWhenTokenOrServerChanges() async {
        PlexampStubURLProtocol.reset { _ in
            PlexampStubURLProtocol.Reply(data: metadataXML)
        }
        let source = makeSource()
        let noToken = await source.streamURL(timeline: timeline, token: nil)
        #expect(noToken == nil)
        #expect(PlexampStubURLProtocol.requests().isEmpty)

        let first = await source.streamURL(timeline: timeline, token: "TOKEN_A")
        let cached = await source.streamURL(timeline: timeline, token: "TOKEN_A")
        #expect(first != nil)
        #expect(first == cached)
        #expect(PlexampStubURLProtocol.requests().count == 1)

        let newToken = await source.streamURL(timeline: timeline, token: "TOKEN_B")
        #expect(newToken != nil)
        #expect(newToken != first)
        #expect(PlexampStubURLProtocol.requests().count == 2)
        #expect(WaveformStreamRegistry.shared.resolve(newToken!)?.absoluteString.contains("X-Plex-Token=TOKEN_B") == true)
        let cachedNew = await source.streamURL(timeline: timeline, token: "TOKEN_B")
        #expect(cachedNew == newToken)
        #expect(PlexampStubURLProtocol.requests().count == 2)

        var moved = timeline
        moved["address"] = "other.plex.direct"
        let newServer = await source.streamURL(timeline: moved, token: "TOKEN_B")
        #expect(newServer != nil)
        #expect(newServer != newToken)
        #expect(PlexampStubURLProtocol.requests().count == 3)
        #expect(WaveformStreamRegistry.shared.resolve(newServer!)?.host == "other.plex.direct")
    }

    @MainActor
    private func waitForRequestCount(_ count: Int) async {
        for _ in 0..<200 {
            if PlexampStubURLProtocol.requests().count >= count { return }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    @Test @MainActor func streamURLNilTokenClearsCachedHandle() async {
        PlexampStubURLProtocol.reset { _ in
            PlexampStubURLProtocol.Reply(data: metadataXML)
        }
        let source = makeSource()
        let first = await source.streamURL(timeline: timeline, token: "TOKEN_NIL")
        #expect(first != nil)
        #expect(WaveformStreamRegistry.shared.resolve(first!) != nil)

        let cleared = await source.streamURL(timeline: timeline, token: nil)
        #expect(cleared == nil)
        #expect(WaveformStreamRegistry.shared.resolve(first!) == nil)

        let fresh = await source.streamURL(timeline: timeline, token: "TOKEN_NIL")
        #expect(fresh != nil)
        #expect(fresh != first)
        #expect(WaveformStreamRegistry.shared.resolve(fresh!) != nil)
        #expect(PlexampStubURLProtocol.requests().count == 2)
    }

    @Test @MainActor func stopClearsCachedHandle() async {
        PlexampStubURLProtocol.reset { _ in
            PlexampStubURLProtocol.Reply(data: metadataXML)
        }
        let source = makeSource()
        source.running = true
        let handle = await source.streamURL(timeline: timeline, token: "TOKEN_STOP")
        #expect(handle != nil)
        source.stop()
        #expect(WaveformStreamRegistry.shared.resolve(handle!) == nil)

        let fresh = await source.streamURL(timeline: timeline, token: "TOKEN_STOP")
        #expect(fresh != nil)
        #expect(fresh != handle)
        #expect(WaveformStreamRegistry.shared.resolve(fresh!) != nil)
    }

    @Test @MainActor func stopCancelsInFlightResolution() async {
        PlexampStubURLProtocol.reset { _ in
            PlexampStubURLProtocol.Reply(data: metadataXML, delay: 0.15)
        }
        let source = makeSource()
        source.running = true
        let task = Task { await source.streamURL(timeline: timeline, token: "TOKEN_INFLIGHT") }
        await waitForRequestCount(1)
        source.stop()
        let result = await task.value
        #expect(result == nil)
    }

    @Test @MainActor func nilTokenCancelsInFlightResolution() async {
        PlexampStubURLProtocol.reset { _ in
            PlexampStubURLProtocol.Reply(data: metadataXML, delay: 0.15)
        }
        let source = makeSource()
        let task = Task { await source.streamURL(timeline: timeline, token: "TOKEN_NIL_INFLIGHT") }
        await waitForRequestCount(1)
        let cleared = await source.streamURL(timeline: timeline, token: nil)
        #expect(cleared == nil)
        let result = await task.value
        #expect(result == nil)
    }

    @Test @MainActor func tokenChangeUnregistersPreviousHandle() async {
        PlexampStubURLProtocol.reset { _ in
            PlexampStubURLProtocol.Reply(data: metadataXML)
        }
        let source = makeSource()
        let old = await source.streamURL(timeline: timeline, token: "TOKEN_OLD")
        #expect(old != nil)
        let new = await source.streamURL(timeline: timeline, token: "TOKEN_NEW")
        #expect(new != nil)
        #expect(new != old)
        #expect(WaveformStreamRegistry.shared.resolve(old!) == nil)
        #expect(WaveformStreamRegistry.shared.resolve(new!)?.absoluteString.contains("X-Plex-Token=TOKEN_NEW") == true)
    }

    @Test @MainActor func fetchQueueMarksRowsFromFetchedTimeline() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let queueFile = dir.appendingPathComponent("PlayQueue.json")
        try Data(queueJSON.utf8).write(to: queueFile)
        let xml = """
        <Response><Timeline type="music" state="playing" time="1" duration="200000" playQueueItemID="19801" ratingKey="48570"/></Response>
        """
        PlexampStubURLProtocol.reset { _ in
            PlexampStubURLProtocol.Reply(data: Data(xml.utf8))
        }
        let source = makeSource()
        source.queueFilePath = queueFile.path
        source.running = true

        let items: [QueueItem] = await withCheckedContinuation { (continuation: CheckedContinuation<[QueueItem], Never>) in
            source.fetchQueue { continuation.resume(returning: $0) }
        }
        #expect(items.map(\.title) == ["Song One", "Song Two"])
        #expect(items.map(\.isCurrent) == [true, false])
        #expect(PlexampStubURLProtocol.requests().count == 1)

        let again: [QueueItem] = await withCheckedContinuation { (continuation: CheckedContinuation<[QueueItem], Never>) in
            source.fetchQueue { continuation.resume(returning: $0) }
        }
        #expect(again.map(\.isCurrent) == [true, false])
        #expect(PlexampStubURLProtocol.requests().count == 1)
    }
}
