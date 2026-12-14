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
            "pos: 0",
            "file: music/a.flac",
            "Title: First",
            "Artist: Band A",
            "pos: 1",
            "file: music/b.flac",
            "Title: Second",
            "Artist: Band B",
        ]
        let items = MPDWire.queueItems(from: lines, currentPosition: 1)
        #expect(items.count == 2)
        #expect(items[0].position == 0)
        #expect(items[0].title == "First")
        #expect(items[0].artist == "Band A")
        #expect(!items[0].isCurrent)
        #expect(items[1].isCurrent)
    }

    @Test func queueItemsFallsBackToFileName() {
        let lines = ["pos: 0", "file: music/band/song.flac"]
        let items = MPDWire.queueItems(from: lines, currentPosition: nil)
        #expect(items.count == 1)
        #expect(items[0].title == "song.flac")
        #expect(!items[0].isCurrent)
    }
}
