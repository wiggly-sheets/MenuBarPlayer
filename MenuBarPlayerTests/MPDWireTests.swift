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
        // Repeat-single on with consume on must suspend, whatever set it.
        #expect(MPDWire.consumeReconcile(single: "1", consume: "1", suspended: false) == .suspend("1"))
        #expect(MPDWire.consumeReconcile(single: "1", consume: "oneshot", suspended: false) == .suspend("oneshot"))
        #expect(MPDWire.consumeReconcile(single: "1", consume: "1", suspended: true) == .none)
        #expect(MPDWire.consumeReconcile(single: "1", consume: "0", suspended: false) == .none)
        #expect(MPDWire.consumeReconcile(single: "1", consume: nil, suspended: false) == .none)
        // Not repeat-single: restore a suspended value once, then leave alone.
        #expect(MPDWire.consumeReconcile(single: "0", consume: "0", suspended: true) == .restore)
        #expect(MPDWire.consumeReconcile(single: "oneshot", consume: "0", suspended: true) == .restore)
        #expect(MPDWire.consumeReconcile(single: nil, consume: nil, suspended: true) == .restore)
        #expect(MPDWire.consumeReconcile(single: "0", consume: "1", suspended: false) == .none)
    }

    @Test func queueItemsFallsBackToFileName() {
        let lines = ["file: music/band/song.flac", "Pos: 0"]
        let items = MPDWire.queueItems(from: lines, currentPosition: nil)
        #expect(items.count == 1)
        #expect(items[0].title == "song.flac")
        #expect(!items[0].isCurrent)
    }
}
