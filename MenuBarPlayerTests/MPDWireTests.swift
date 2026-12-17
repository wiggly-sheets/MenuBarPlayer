import Foundation
import Testing

@testable import MenuBarPlayer

@Suite("MPD wire")
struct MPDWireTests {
    @Test func parsesKeyValueLines() {
        let values = MPDWire.parse(["state: play", "volume:70", "artist: A: B", "garbage"])
        #expect(values["state"] == "play")
        #expect(values["volume"] == "70")
        #expect(values["artist"] == "A: B")
        #expect(values["garbage"] == nil)
    }

    @Test func buildsPlayingState() {
        let state = MPDWire.state(
            status: ["state": "play", "elapsed": "12.5", "duration": "200"],
            song: ["Title": "Song", "Artist": "Band", "Album": "Record"]
        )
        #expect(state.status == .playing)
        #expect(state.track?.title == "Song")
        #expect(state.track?.artist == "Band")
        #expect(state.position == 12.5)
        #expect(state.track?.duration == 200)
    }

    @Test func fallsBackToFileNameAndAlbumArtist() {
        let state = MPDWire.state(
            status: ["state": "pause"],
            song: ["file": "music/band/track.flac", "AlbumArtist": "Band"]
        )
        #expect(state.status == .paused)
        #expect(state.track?.title == "track.flac")
        #expect(state.track?.artist == "Band")
    }

    @Test func artworkURLPassesThrough() {
        let url = URL(fileURLWithPath: "/tmp/cover.jpg")
        let withArt = MPDWire.state(
            status: ["state": "play"],
            song: ["Title": "Song"],
            artworkURL: url
        )
        #expect(withArt.track?.artworkURL == url)
        let withoutArt = MPDWire.state(status: ["state": "play"], song: ["Title": "Song"])
        #expect(withoutArt.track?.artworkURL == nil)
    }

    @Test func emptySongYieldsNoTrack() {
        let state = MPDWire.state(status: ["state": "stop"], song: [:])
        #expect(state.track == nil)
        #expect(state.status == .stopped)
        #expect(!state.hasSession)
    }

    @Test func freshPositionGetsFreshTimestamp() {
        let old = Date(timeIntervalSince1970: 100)
        let now = Date(timeIntervalSince1970: 120)
        let previous = PlaybackState(
            track: Track(title: "Song", artist: "Band"),
            status: .playing,
            position: 10,
            updatedAt: old
        )
        var moved = previous
        moved.position = 12
        let published = MPDWire.publishedState(previous: previous, candidate: moved, now: now)
        #expect(published?.position == 12)
        #expect(published?.updatedAt == now)

        var unchanged = previous
        unchanged.updatedAt = now
        #expect(MPDWire.publishedState(previous: previous, candidate: unchanged, now: now) == nil)
    }

    @Test func queueItemsParsesPlaylistinfo() {
        let lines = [
            "file: music/a.flac",
            "Artist: Band A",
            "Title: First",
            "Pos: 0",
            "file: music/b.flac",
            "Artist: Band B",
            "Title: Second",
            "Pos: 1",
        ]
        let items = MPDWire.queueItems(from: lines, currentPosition: 1)
        #expect(items.count == 2)
        #expect(items[0].position == 0)
        #expect(items[0].title == "First")
        #expect(items[0].artist == "Band A")
        #expect(!items[0].isCurrent)
        #expect(items[1].isCurrent)
    }

    @Test func consumeReconcileFollowsSingleState() {
        let empty = MPDWire.ConsumeState()
        // Repeat-single on with consume on must suspend, whatever set it.
        var result = MPDWire.consumeReconcile(single: "1", consume: "1", state: empty)
        #expect(result.action == .suspend("1"))
        #expect(result.state.saved == "1")
        #expect(result.state.suspendedConfirmed == false)
        result = MPDWire.consumeReconcile(single: "1", consume: "oneshot", state: empty)
        #expect(result.action == .suspend("oneshot"))
        // Consume already off: nothing to suspend, and no saved value
        // is invented (app-restart migration edge).
        result = MPDWire.consumeReconcile(single: "1", consume: "0", state: empty)
        #expect(result.action == .none)
        #expect(result.state.saved == nil)
        result = MPDWire.consumeReconcile(single: "1", consume: nil, state: empty)
        #expect(result.action == .none)
        // Not repeat-single: restore a suspended value once, then leave alone.
        let saved = MPDWire.ConsumeState(saved: "1")
        result = MPDWire.consumeReconcile(single: "0", consume: "0", state: saved)
        #expect(result.action == .restore("1"))
        #expect(result.state.saved == nil)
        result = MPDWire.consumeReconcile(single: "oneshot", consume: "0", state: saved)
        #expect(result.action == .restore("1"))
        result = MPDWire.consumeReconcile(single: nil, consume: nil, state: saved)
        #expect(result.action == .restore("1"))
        result = MPDWire.consumeReconcile(single: "0", consume: "1", state: empty)
        #expect(result.action == .none)
        // Oneshot is not looping: never suspends with nothing saved.
        result = MPDWire.consumeReconcile(single: "oneshot", consume: "1", state: empty)
        #expect(result.action == .none)
    }

    @Test func consumeReconcileRestoresPersistedValueOnLaunch() {
        // App restarted mid-loop: saved value came back from defaults,
        // looping already ended, so restore it and clear.
        let launched = MPDWire.ConsumeState(saved: "oneshot")
        let result = MPDWire.consumeReconcile(single: "0", consume: "0", state: launched)
        #expect(result.action == .restore("oneshot"))
        #expect(result.state == MPDWire.ConsumeState())
        // Still looping after relaunch: server still reports the old
        // suspension (consume 0), which confirms it without re-sending.
        let looping = MPDWire.consumeReconcile(single: "1", consume: "0", state: MPDWire.ConsumeState(saved: "1"))
        #expect(looping.action == .none)
        #expect(looping.state.suspendedConfirmed == true)
    }

    @Test func consumeReconcileAdoptsManualReenableAfterConfirm() {
        var state = MPDWire.ConsumeState()
        var result = MPDWire.consumeReconcile(single: "1", consume: "1", state: state)
        #expect(result.action == .suspend("1"))
        state = result.state
        result = MPDWire.consumeReconcile(single: "1", consume: "0", state: state)
        #expect(result.action == .none)
        #expect(result.state.suspendedConfirmed == true)
        state = result.state
        // User or another client turned consume back on while looping:
        // adopt the reported value instead of fighting it.
        result = MPDWire.consumeReconcile(single: "1", consume: "oneshot", state: state)
        #expect(result.action == .adopt("oneshot"))
        #expect(result.state.saved == "oneshot")
        #expect(result.state.adopted == true)
        state = result.state
        result = MPDWire.consumeReconcile(single: "1", consume: "oneshot", state: state)
        #expect(result.action == .none)
        #expect(result.state.adopted == true)
        // Cycling single off ends the adoption and restores the value.
        result = MPDWire.consumeReconcile(single: "0", consume: "oneshot", state: state)
        #expect(result.action == .restore("oneshot"))
        #expect(result.state == MPDWire.ConsumeState())
    }

    @Test func consumeReconcileResendsWhenSuspendUnconfirmed() {
        // Our consume 0 send was dropped: server still reports non-zero
        // before any confirmed 0, so send 0 again (self-heal).
        var result = MPDWire.consumeReconcile(single: "1", consume: "1", state: MPDWire.ConsumeState())
        #expect(result.action == .suspend("1"))
        result = MPDWire.consumeReconcile(single: "1", consume: "1", state: result.state)
        #expect(result.action == .suspend("1"))
        #expect(result.state.saved == "1")
        #expect(result.state.suspendedConfirmed == false)
        #expect(result.state.adopted == false)
    }

    @Test func artworkCommandQuotesFile() {
        #expect(MPDWire.artworkCommand(.readPicture, file: "a \"b\" \\c.flac", offset: 4096)
            == "readpicture \"a \\\"b\\\" \\\\c.flac\" 4096")
        #expect(MPDWire.artworkCommand(.albumArt, file: "album/track.flac", offset: 0)
            == "albumart \"album/track.flac\" 0")
    }

    @Test func artworkFallsBackToAlbumArtWhenNoEmbeddedPicture() {
        let action = MPDWire.artworkAction(
            command: .readPicture,
            responseLines: [],
            binary: nil,
            collected: Data(),
            maxBytes: 1024
        )
        #expect(action == .request(.albumArt, offset: 0, collected: Data()))
        let exhausted = MPDWire.artworkAction(
            command: .albumArt,
            responseLines: [],
            binary: nil,
            collected: Data(),
            maxBytes: 1024
        )
        #expect(exhausted == .failed)
    }

    @Test func artworkChunksContinueThenComplete() {
        let first = MPDWire.artworkAction(
            command: .readPicture,
            responseLines: ["size: 4", "type: image/png"],
            binary: Data([1, 2]),
            collected: Data(),
            maxBytes: 1024
        )
        #expect(first == .request(.readPicture, offset: 2, collected: Data([1, 2])))
        let done = MPDWire.artworkAction(
            command: .readPicture,
            responseLines: ["size: 4"],
            binary: Data([3, 4]),
            collected: Data([1, 2]),
            maxBytes: 1024
        )
        #expect(done == .complete(Data([1, 2, 3, 4])))
        let oversized = MPDWire.artworkAction(
            command: .readPicture,
            responseLines: ["size: 5"],
            binary: Data([3, 4]),
            collected: Data([1, 2]),
            maxBytes: 3
        )
        #expect(oversized == .failed)
    }

    @Test func artworkSkipsFailedAndCachedFiles() {
        #expect(MPDWire.shouldFetchArtwork(file: "a.flac", cached: false, failedFiles: []))
        #expect(!MPDWire.shouldFetchArtwork(file: "a.flac", cached: false, failedFiles: ["a.flac"]))
        #expect(MPDWire.shouldFetchArtwork(file: "b.flac", cached: false, failedFiles: ["a.flac"]))
        #expect(!MPDWire.shouldFetchArtwork(file: "a.flac", cached: true, failedFiles: []))
    }

    @Test func artworkExtensionDetectsWebP() {
        let riff = Data([0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x45, 0x42, 0x50])
        #expect(MPDWire.artworkExtension(for: riff) == "webp")
        #expect(MPDWire.artworkExtension(for: Data([0x52, 0x49, 0x46])) == nil)
        #expect(MPDWire.artworkExtension(for: Data([0xFF, 0xD8])) == "jpg")
    }

    @Test func queueItemsFallsBackToFileName() {
        let lines = ["file: music/band/song.flac", "Pos: 0"]
        let items = MPDWire.queueItems(from: lines, currentPosition: nil)
        #expect(items.count == 1)
        #expect(items[0].title == "song.flac")
        #expect(!items[0].isCurrent)
    }
}
