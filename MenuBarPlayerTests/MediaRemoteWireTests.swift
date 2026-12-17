import AppKit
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

    @Test func artworkURLIncludesAlbumDurationAndContentID() {
        let base = MediaRemoteWire.artworkURL(
            bundleIdentifier: "com.apple.Music",
            contentItemIdentifier: "item-a",
            title: "Song",
            artist: "Band",
            album: "Album A",
            duration: 200
        )
        let otherAlbum = MediaRemoteWire.artworkURL(
            bundleIdentifier: "com.apple.Music",
            contentItemIdentifier: "item-a",
            title: "Song",
            artist: "Band",
            album: "Album B",
            duration: 200
        )
        let otherDuration = MediaRemoteWire.artworkURL(
            bundleIdentifier: "com.apple.Music",
            contentItemIdentifier: "item-a",
            title: "Song",
            artist: "Band",
            album: "Album A",
            duration: 201
        )
        let otherItem = MediaRemoteWire.artworkURL(
            bundleIdentifier: "com.apple.Music",
            contentItemIdentifier: "item-b",
            title: "Song",
            artist: "Band",
            album: "Album A",
            duration: 200
        )
        #expect(base != nil)
        #expect(base != otherAlbum)
        #expect(base != otherDuration)
        #expect(base != otherItem)
    }

    @Test func artworkURLIncludesArtworkRevision() {
        let base = MediaRemoteWire.artworkURL(
            bundleIdentifier: "com.apple.Music",
            contentItemIdentifier: "item-a",
            title: "Song",
            artist: "Band",
            album: "Album A",
            duration: 200
        )
        let first = MediaRemoteWire.artworkURL(
            bundleIdentifier: "com.apple.Music",
            contentItemIdentifier: "item-a",
            title: "Song",
            artist: "Band",
            album: "Album A",
            duration: 200,
            artworkRevision: "aaa"
        )
        let second = MediaRemoteWire.artworkURL(
            bundleIdentifier: "com.apple.Music",
            contentItemIdentifier: "item-a",
            title: "Song",
            artist: "Band",
            album: "Album A",
            duration: 200,
            artworkRevision: "bbb"
        )
        #expect(base != first)
        #expect(first != second)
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

    @Test func shuffleAndRepeatDefaultOffWhenAdvertisedByCommands() {
        let info: [String: Any] = [
            "title": "Song",
            "playing": true,
            "supportedCommands": [
                ["id": 6, "enabled": true],
                ["id": 7, "enabled": true],
            ],
        ]
        let state = MediaRemoteWire.state(from: info)
        #expect(state?.shuffle == false)
        #expect(state?.repeatMode == .off)
    }

    @Test func onlyAdvertisedShuffleOrRepeatBecomesAvailable() {
        let shuffleOnly: [String: Any] = [
            "title": "Song",
            "supportedCommands": [["id": 6, "enabled": true]],
        ]
        let shuffleState = MediaRemoteWire.state(from: shuffleOnly)
        #expect(shuffleState?.shuffle == false)
        #expect(shuffleState?.repeatMode == nil)

        let repeatOnly: [String: Any] = [
            "title": "Song",
            "supportedCommands": [["id": 7, "enabled": true]],
        ]
        let repeatState = MediaRemoteWire.state(from: repeatOnly)
        #expect(repeatState?.shuffle == nil)
        #expect(repeatState?.repeatMode == .off)
    }

    @Test func disabledOrMissingCommandsDoNotEnableShuffleOrRepeat() {
        let disabled: [String: Any] = [
            "title": "Song",
            "supportedCommands": [
                ["id": 6, "enabled": false],
                ["id": 7, "enabled": false],
            ],
        ]
        let disabledState = MediaRemoteWire.state(from: disabled)
        #expect(disabledState?.shuffle == nil)
        #expect(disabledState?.repeatMode == nil)

        let missing: [String: Any] = [
            "title": "Song",
            "supportedCommands": [["id": 4, "enabled": true]],
        ]
        let missingState = MediaRemoteWire.state(from: missing)
        #expect(missingState?.shuffle == nil)
        #expect(missingState?.repeatMode == nil)
    }

    @Test func reportedModesWinOverCommandAvailability() {
        let info: [String: Any] = [
            "title": "Song",
            "shuffleMode": 3,
            "repeatMode": 2,
            "supportedCommands": [
                ["id": 6, "enabled": true],
                ["id": 7, "enabled": true],
            ],
        ]
        let state = MediaRemoteWire.state(from: info)
        #expect(state?.shuffle == true)
        #expect(state?.repeatMode == .one)
    }

    @Test func unknownModeValuesStillExposeAdvertisedModes() {
        let info: [String: Any] = [
            "title": "Song",
            "shuffleMode": 0,
            "repeatMode": 0,
            "supportedCommands": [],
        ]
        let state = MediaRemoteWire.state(from: info)
        #expect(state?.shuffle == false)
        #expect(state?.repeatMode == .off)
    }

    @Test func transportCapabilitiesFollowEnabledCommands() {
        let info: [String: Any] = [
            "title": "Song",
            "playing": true,
            "supportedCommands": [
                ["id": 0, "enabled": true],
                ["id": 1, "enabled": true],
                ["id": 2, "enabled": false],
                ["id": 3, "enabled": false],
                ["id": 4, "enabled": true],
                ["id": 5, "enabled": false],
            ],
        ]
        let state = MediaRemoteWire.state(from: info)
        #expect(state?.supportsPlayPause == false)
        #expect(state?.supportsPlay == true)
        #expect(state?.supportsPause == true)
        #expect(state?.supportsStop == true)
        #expect(state?.supportsNext == true)
        #expect(state?.supportsPrevious == false)

        let unknown = MediaRemoteWire.state(from: ["title": "Song", "playing": true])
        #expect(unknown?.supportsPlayPause == nil)
        #expect(unknown?.supportsPlay == nil)
        #expect(unknown?.supportsPause == nil)
        #expect(unknown?.supportsStop == nil)
        #expect(unknown?.supportsNext == nil)
        #expect(unknown?.supportsPrevious == nil)
    }

    @Test func scrubbingRequiresEnabledCommandWithOption() {
        let key = "kMRMediaRemoteCommandInfoCanBeControlledByScrubbingKey"
        let enabled: [String: Any] = [
            "supportedCommands": [["id": 24, "enabled": true, "options": [key: true]]],
        ]
        let disabled: [String: Any] = [
            "supportedCommands": [["id": 24, "enabled": false, "options": [key: true]]],
        ]
        let optionOff: [String: Any] = [
            "supportedCommands": [["id": 24, "enabled": true, "options": [key: false]]],
        ]
        #expect(MediaRemoteSource.scrubbingSupported(enabled) == true)
        #expect(MediaRemoteSource.scrubbingSupported(disabled) == false)
        #expect(MediaRemoteSource.scrubbingSupported(optionOff) == false)
    }

    @Test func duplicateQueuePositionsUseFirstIdentifier() {
        let items = [
            QueueItem(position: 0, title: "One", artist: "", isCurrent: true, identifier: "first"),
            QueueItem(position: 0, title: "Duplicate", artist: "", isCurrent: true, identifier: "second"),
            QueueItem(position: 1, title: "Two", artist: "", isCurrent: false, identifier: "next"),
        ]
        let identifiers = MediaRemoteWire.queueIdentifiers(from: items)
        #expect(identifiers[0] == "first")
        #expect(identifiers[1] == "next")
    }

    @Test func commandSupportRequiresEnabledFlag() {
        let info: [String: Any] = [
            "supportedCommands": [
                ["id": 3, "enabled": true],
                ["id": 4, "enabled": false],
                ["id": 7],
            ],
        ]
        #expect(MediaRemoteWire.commandSupported(info, id: 3) == true)
        #expect(MediaRemoteWire.commandSupported(info, id: 4) == false)
        #expect(MediaRemoteWire.commandSupported(info, id: 7) == true)
        #expect(MediaRemoteWire.commandSupported(info, id: 5) == false)
    }

    @Test func transportConsultsAdvertisedCommandsWhenPresent() {
        let commands: Set<Int> = [0, 2, 4]
        #expect(MediaRemoteSource.transportAllowed(2, advertisedCommands: commands) == true)
        #expect(MediaRemoteSource.transportAllowed(4, advertisedCommands: commands) == true)
        #expect(MediaRemoteSource.transportAllowed(5, advertisedCommands: commands) == false)
        #expect(MediaRemoteSource.transportAllowed(5, advertisedCommands: []) == false)
        #expect(MediaRemoteSource.transportAllowed(5, advertisedCommands: nil) == true)
    }

    @Test func stopFallbackRequiresPauseAdvertised() {
        #expect(MediaRemoteSource.stopCommandID(stopSupported: true, advertisedCommands: []) == 3)
        #expect(MediaRemoteSource.stopCommandID(stopSupported: false, advertisedCommands: [1, 2]) == 1)
        #expect(MediaRemoteSource.stopCommandID(stopSupported: false, advertisedCommands: [2]) == nil)
        #expect(MediaRemoteSource.stopCommandID(stopSupported: false, advertisedCommands: nil) == 1)
    }

    @Test func reportedElapsedPositionAcceptsSameTrackRestart() {
        let track = Track(title: "Song", artist: "Band", duration: 200)
        let origin = Date(timeIntervalSince1970: 1_000)
        let state = PlaybackState(track: track, status: .playing, position: 0, updatedAt: origin.addingTimeInterval(1))
        let result = MediaRemoteSource.stabilize(
            state,
            previousKey: MediaRemoteSource.stabilizeKey(track: track, bundleID: nil),
            previousPos: 100,
            previousDate: origin,
            expectedSeekDate: nil,
            reportedPosition: true
        )
        #expect(result.position == 0)
    }

    private func pngData(pixels: Int) -> Data {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixels,
            pixelsHigh: pixels,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        return rep.representation(using: .png, properties: [:])!
    }

    @Test @MainActor func artworkUpdatesWhenDataChangesForSameKey() async {
        ArtworkStore.shared.clear()
        let source = MediaRemoteSource()
        var info: [String: Any] = [
            "bundleIdentifier": "com.apple.Music",
            "contentItemIdentifier": "item-a",
            "title": "Song",
            "artist": "Band",
            "album": "Album",
            "duration": 200,
        ]
        info["artworkData"] = pngData(pixels: 4).base64EncodedString()
        let url = source.artworkURL(from: info, decode: true)
        #expect(url != nil)
        #expect(await ArtworkStore.shared.image(for: url)?.size.width == 4)
        #expect(source.artworkURL(from: info, decode: true) == url)

        info["artworkData"] = pngData(pixels: 8).base64EncodedString()
        let updatedURL = source.artworkURL(from: info, decode: true)
        #expect(updatedURL != nil)
        #expect(updatedURL != url)
        #expect(await ArtworkStore.shared.image(for: updatedURL)?.size.width == 8)

        var tickInfo = info
        tickInfo.removeValue(forKey: "artworkData")
        #expect(source.artworkURL(from: tickInfo, decode: false) == updatedURL)
        #expect(await ArtworkStore.shared.image(for: url)?.size.width == 4)
        ArtworkStore.shared.clear()
    }

    @Test func timestampOnlyPayloadStillClampsBackwardJump() {
        let track = Track(title: "Song", artist: "Band", duration: 200)
        let origin = Date(timeIntervalSince1970: 1_000)
        let state = PlaybackState(track: track, status: .playing, position: 0, updatedAt: origin.addingTimeInterval(1))
        let result = MediaRemoteSource.stabilize(
            state,
            previousKey: MediaRemoteSource.stabilizeKey(track: track, bundleID: nil),
            previousPos: 100,
            previousDate: origin,
            expectedSeekDate: nil,
            reportedPosition: false
        )
        #expect(result.position == 101)
    }
}
