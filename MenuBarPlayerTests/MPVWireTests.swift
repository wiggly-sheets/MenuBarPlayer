import Foundation
import Testing

@testable import MenuBarPlayer

@Suite("mpv wire")
struct MPVWireTests {
    @Test func readsMetadataShuffleAndRepeatOne() {
        let state = MPVWire.state(properties: [
            "media-title": "Song",
            "metadata": ["artist": "Band", "album": "Record", "title": "ignored"],
            "pause": false,
            "time-pos": 12.0,
            "duration": 200.0,
            "shuffle": true,
            "loop-file": "inf",
            "loop-playlist": false,
        ])
        #expect(state?.status == .playing)
        #expect(state?.track?.title == "Song")
        #expect(state?.track?.artist == "Band")
        #expect(state?.track?.album == "Record")
        #expect(state?.position == 12.0)
        #expect(state?.track?.duration == 200.0)
        #expect(state?.shuffle == true)
        #expect(state?.repeatMode == .one)
    }

    @Test func repeatAllOffAndUnknown() {
        let all = MPVWire.state(properties: [
            "media-title": "Song", "pause": true,
            "loop-file": false, "loop-playlist": true,
        ])
        #expect(all?.repeatMode == .all)
        #expect(all?.status == .paused)
        #expect(all?.shuffle == nil)

        let off = MPVWire.state(properties: [
            "media-title": "Song", "pause": false,
            "loop-file": false, "loop-playlist": false, "shuffle": false,
        ])
        #expect(off?.repeatMode == .off)
        #expect(off?.shuffle == false)

        let unknown = MPVWire.state(properties: ["media-title": "Song"])
        #expect(unknown?.repeatMode == nil)
    }

    @Test func titleFallbacks() {
        let fromMeta = MPVWire.state(properties: [
            "metadata": ["title": "Meta Song"], "pause": false,
        ])
        #expect(fromMeta?.track?.title == "Meta Song")

        let fromPath = MPVWire.state(properties: [
            "path": "file:///music/my%20song.flac", "pause": false,
        ])
        #expect(fromPath?.track?.title == "my song.flac")

        #expect(MPVWire.state(properties: ["pause": false]) == nil)
        #expect(MPVWire.state(properties: [:]) == nil)
    }

    @Test func queueItemsMarkCurrentAndBasename() {
        let playlist: [[String: Any]] = [
            ["filename": "file:///music/first.flac", "playing": false],
            ["filename": "/music/second track.flac", "title": "Second", "playing": true],
        ]
        let items = MPVWire.queueItems(playlist: playlist, currentIndex: 1)
        #expect(items.count == 2)
        #expect(items[0].title == "first.flac")
        #expect(items[0].isCurrent == false)
        #expect(items[1].title == "Second")
        #expect(items[1].isCurrent == true)
        #expect(items[1].position == 1)
    }

    @Test func currentIndexResolutionOrder() {
        let playlist: [[String: Any]] = [
            ["filename": "a.flac", "current": true],
            ["filename": "b.flac", "playing": true],
            ["filename": "c.flac"],
        ]
        #expect(MPVWire.currentIndex(playlist: playlist, playingPos: 2, playlistPos: 0) == 2)
        #expect(MPVWire.currentIndex(playlist: playlist, playingPos: nil, playlistPos: 0) == 1)
        #expect(MPVWire.currentIndex(playlist: playlist, playingPos: 99, playlistPos: nil) == 1)
        let noFlags: [[String: Any]] = [["filename": "a.flac"], ["filename": "b.flac"]]
        #expect(MPVWire.currentIndex(playlist: noFlags, playingPos: nil, playlistPos: 1) == 1)
        #expect(MPVWire.currentIndex(playlist: noFlags, playingPos: nil, playlistPos: nil) == -1)
    }

    @Test func localPathOnlyForFiles() {
        let local = MPVWire.state(properties: ["media-title": "Song", "pause": false, "path": "/music/song.flac"])
        #expect(local?.track?.localPath == "/music/song.flac")
        let remote = MPVWire.state(properties: ["media-title": "Song", "pause": false, "path": "https://example.com/song.flac"])
        #expect(remote?.track?.localPath == nil)
        let fileURL = MPVWire.state(properties: ["media-title": "Song", "pause": false, "path": "file:///music/my%20song.flac"])
        #expect(fileURL?.track?.localPath == "/music/my song.flac")
        let localhostURL = MPVWire.state(properties: ["media-title": "Song", "pause": false, "path": "file://localhost/music/my%20song.flac"])
        #expect(localhostURL?.track?.localPath == "/music/my song.flac")
        let unencodedSpace = MPVWire.state(properties: ["media-title": "Song", "pause": false, "path": "file:///music/my song.flac"])
        #expect(unencodedSpace?.track?.localPath == "/music/my song.flac")
        #expect(MPVWire.fileBasename("file://localhost/music/my%20song.flac") == "my song.flac")
    }
}

@Suite("mpv embedded cover")
struct MPVEmbeddedCoverTests {
    @Test func missingFileYieldsNil() {
        #expect(MPVWire.embeddedCoverURL(path: "/nonexistent/nope.mp3") == nil)
    }
}
