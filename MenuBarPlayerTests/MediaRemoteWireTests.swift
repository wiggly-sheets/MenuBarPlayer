import Foundation
import Testing
@testable import MenuBarPlayer

@Suite("MediaRemoteWire")
struct MediaRemoteWireTests {
    @Test("playing advances position from elapsed plus rate since timestamp")
    func playingAdvances() {
        let info: [String: Any] = [
            "title": "Stain",
            "artist": "Nirvana",
            "album": "Incesticide",
            "duration": 160.94,
            "elapsedTime": 30.0,
            "playbackRate": 1.0,
            "playing": true,
            "timestamp": "2026-12-13T18:53:53Z",
        ]
        let now = ISO8601DateFormatter().date(from: "2026-12-13T18:54:03Z")!
        let state = MediaRemoteWire.state(from: info, now: now)
        #expect(state?.status == .playing)
        #expect(state?.track?.title == "Stain")
        #expect(state?.track?.artist == "Nirvana")
        #expect(state?.position == 40.0)
    }

    @Test("paused keeps elapsed position")
    func pausedKeepsElapsed() {
        let info: [String: Any] = [
            "title": "Song",
            "artist": "Band",
            "elapsedTime": 12.5,
            "playbackRate": 0.0,
            "playing": false,
            "timestamp": "2026-12-13T18:53:53Z",
        ]
        let now = ISO8601DateFormatter().date(from: "2026-12-13T19:53:53Z")!
        let state = MediaRemoteWire.state(from: info, now: now)
        #expect(state?.status == .paused)
        #expect(state?.position == 12.5)
    }

    @Test("missing title yields no state")
    func missingTitle() {
        let info: [String: Any] = ["artist": "Band", "playing": true]
        #expect(MediaRemoteWire.state(from: info) == nil)
    }

    @Test("plexamp shape without elapsed keys still yields a session")
    func noElapsedKeys() {
        let info: [String: Any] = [
            "title": "Stain",
            "artist": "Nirvana",
            "album": "Incesticide",
            "duration": 160.94,
            "playing": false,
            "timestamp": "2026-12-13T18:53:53Z",
        ]
        let state = MediaRemoteWire.state(from: info, now: Date())
        #expect(state?.status == .paused)
        #expect(state?.position == 0)
        #expect(state?.track?.duration == 160.94)
    }

    @Test("stream envelope unwraps to its payload")
    func streamEnvelope() {
        let inner: [String: Any] = ["title": "Stain", "playing": true]
        let wrapped: [String: Any] = ["type": "data", "diff": false, "payload": inner]
        #expect(MediaRemoteWire.unwrapped(wrapped)["title"] as? String == "Stain")
        #expect(MediaRemoteWire.unwrapped(inner)["title"] as? String == "Stain")
        #expect(MediaRemoteWire.state(from: MediaRemoteWire.unwrapped(wrapped))?.track?.title == "Stain")
    }

    @Test("artwork URL is valid and encodes separators")
    func artworkURLIsValid() {
        let url = MediaRemoteWire.artworkURL(
            bundleIdentifier: "tv.plex.plexamp",
            contentItemIdentifier: "3F2504E0-4F89-41D3-9A0C-0305E82C3301",
            title: "Stain|Live",
            artist: "Nirvana"
        )
        #expect(url != nil)
        #expect(url?.absoluteString.contains("|") == false)
        #expect(url?.absoluteString.contains("%7C") == true)
    }

    @Test("position clamps to duration")
    func clampsToDuration() {
        let info: [String: Any] = [
            "title": "Song",
            "duration": 60.0,
            "elapsedTime": 59.0,
            "playbackRate": 1.0,
            "playing": true,
            "timestamp": "2026-12-13T18:53:53Z",
        ]
        let now = ISO8601DateFormatter().date(from: "2026-12-13T18:58:53Z")!
        let state = MediaRemoteWire.state(from: info, now: now)
        #expect(state?.position == 60.0)
    }

    @Test("bundle identifier propagates to the state")
    func bundlePropagates() {
        let info: [String: Any] = [
            "title": "Stain",
            "playing": true,
            "bundleIdentifier": "tv.plex.plexamp",
        ]
        let state = MediaRemoteWire.state(from: info, now: Date())
        #expect(state?.sourceBundleIdentifier == "tv.plex.plexamp")
    }

    @Test func queueItemsKeepCurrentWhenIdentifierMatches() {
        let json = #"{"queueItems":[{"identifier":"id-a","title":"One"},{"identifier":"id-b","title":"Two","artist":"Band"}]}"#
        let items = MediaRemoteWire.queueItems(from: Data(json.utf8), currentContentItemIdentifier: "id-a")
        #expect(items?.count == 2)
        #expect(items?[0].isCurrent == true)
        #expect(items?[1].title == "Two")
        #expect(items?[1].artist == "Band")
    }

    @Test func queueItemsCarryIdentifiersAndNativeIndex() {
        // Vendor emits the native queue offset as "index"; a title-less
        // item dropped upstream must not shift later positions, and
        // identifiers must survive for queue jumps.
        let json = #"{"queueItems":[{"identifier":"id-a","title":"One","index":0},{"identifier":"id-x","index":1},{"identifier":"id-c","title":"Three","index":2}]}"#
        let items = MediaRemoteWire.queueItems(from: Data(json.utf8), currentContentItemIdentifier: "id-a")
        #expect(items?.count == 2)
        #expect(items?[0].identifier == "id-a")
        #expect(items?[1].position == 2)
        #expect(items?[1].identifier == "id-c")
        #expect(items?[1].isCurrent == false)
    }

    @Test func queueItemsNilOnMismatchAndNull() {
        let json = #"{"queueItems":[{"identifier":"id-a","title":"One"}]}"#
        #expect(MediaRemoteWire.queueItems(from: Data(json.utf8), currentContentItemIdentifier: "id-x") == nil)
        #expect(MediaRemoteWire.queueItems(from: Data("null".utf8), currentContentItemIdentifier: "id-a") == nil)
        let empty = MediaRemoteWire.queueItems(from: Data(#"{"queueItems":[]}"#.utf8), currentContentItemIdentifier: "id-x")
        #expect(empty != nil)
        #expect(empty?.isEmpty == true)
    }
}
