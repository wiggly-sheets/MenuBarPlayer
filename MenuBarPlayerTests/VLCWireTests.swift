import Foundation
import Testing

@testable import MenuBarPlayer

@Suite("VLC wire")
struct VLCWireTests {
    private let playingXML = """
    <root><state>playing</state><time>7</time><length>180</length>    <random>true</random><loop>false</loop><repeat>true</repeat><currentplid>3</currentplid>    <information><category name="meta"><info name="title">Song</info>    <info name="artist">Band</info><info name="album">Record</info></category></information></root>
    """

    @Test func parsesStatusAndBuildsState() {
        let (scalars, meta) = VLCWire.parseStatus(playingXML)
        #expect(scalars["state"] == "playing")
        #expect(meta["title"] == "Song")
        let state = VLCWire.state(scalars: scalars, meta: meta, currentName: nil)
        #expect(state?.status == .playing)
        #expect(state?.track?.title == "Song")
        #expect(state?.track?.artist == "Band")
        #expect(state?.track?.album == "Record")
        #expect(state?.position == 7)
        #expect(state?.track?.duration == 180)
        #expect(state?.shuffle == true)
        #expect(state?.repeatMode == .one)
    }

    @Test func stoppedHasNoState() {
        let (scalars, meta) = VLCWire.parseStatus("<root><state>stopped</state></root>")
        #expect(VLCWire.state(scalars: scalars, meta: meta, currentName: "x.wav") == nil)
    }

    @Test func loopMeansRepeatAllAndTitleFallsBackToLeafName() {
        let state = VLCWire.state(
            scalars: ["state": "paused", "loop": "true", "repeat": "false", "random": "false"],
            meta: ["title": ""],
            currentName: "leaf name.wav")
        #expect(state?.repeatMode == .all)
        #expect(state?.status == .paused)
        #expect(state?.shuffle == false)
        #expect(state?.track?.title == "leaf name.wav")
    }

    @Test func parsesPlaylistLeavesUnderPlaylistNodeOnly() {
        let xml = """
        <node id="1" name="Playlist"><leaf id="2" name="first.wav" duration="100"/>        <leaf id="3" name="Song B" current="current"/></node>
        """
        let leaves = VLCWire.parsePlaylist(xml)
        #expect(leaves.map(\.id) == [2, 3])
        #expect(leaves.map(\.name) == ["first.wav", "Song B"])
    }

    @Test func localFilePathParsesFileURLs() {
        #expect(VLCWire.localFilePath("file:///Users/me/my%20song.flac", isLocalHost: true) == "/Users/me/my song.flac")
        #expect(VLCWire.localFilePath("file://localhost/Users/me/my%20song.flac", isLocalHost: true) == "/Users/me/my song.flac")
        #expect(VLCWire.localFilePath("https://example.com/song.flac", isLocalHost: true) == nil)
        #expect(VLCWire.localFilePath("not a url", isLocalHost: true) == nil)
    }

    @Test func localFilePathRequiresLoopbackHost() {
        #expect(VLCWire.localFilePath("file:///Users/me/my%20song.flac", isLocalHost: false) == nil)
        #expect(VLCWire.localFilePath("file:///Users/me/my%20song.flac") == nil)
    }

    @Test func loopbackHostDetection() {
        #expect(VLCWire.isLoopback(host: "localhost"))
        #expect(VLCWire.isLoopback(host: "LOCALHOST"))
        #expect(VLCWire.isLoopback(host: "127.0.0.1"))
        #expect(VLCWire.isLoopback(host: "::1"))
        #expect(VLCWire.isLoopback(host: "[::1]"))
        #expect(!VLCWire.isLoopback(host: "192.168.1.10"))
        #expect(!VLCWire.isLoopback(host: "vlc.example.com"))
        #expect(!VLCWire.isLoopback(host: "127.0.0.2"))
    }

    @Test func queueItemsMarkCurrentByLeafID() {
        let leaves = [
            VLCWire.Leaf(id: 2, name: "first.wav", duration: 100),
            VLCWire.Leaf(id: 3, name: "Song B", duration: nil),
        ]
        let items = VLCWire.queueItems(leaves: leaves, currentLeafID: 3)
        #expect(items.count == 2)
        #expect(items[0].isCurrent == false)
        #expect(items[1].isCurrent == true)
        #expect(items[1].position == 1)
        let none = VLCWire.queueItems(leaves: leaves, currentLeafID: nil)
        #expect(none.allSatisfy { !$0.isCurrent })
    }
}

@Suite("VLC artwork")
struct VLCArtworkTests {
    @Test func artworkURLFromMetaArtURL() {
        let scalars = ["state": "playing", "time": "3", "length": "200"]
        let meta = ["title": "Song", "arturl": "https://img.example/cover.jpg"]
        #expect(VLCWire.state(scalars: scalars, meta: meta, currentName: nil, now: Date())?.track?.artworkURL?.absoluteString == "https://img.example/cover.jpg")
        let fileMeta = ["title": "Song", "arturl": "file:///tmp/cover.jpg"]
        #expect(VLCWire.state(scalars: scalars, meta: fileMeta, currentName: nil, now: Date(), isLocalHost: true)?.track?.artworkURL?.isFileURL == true)
        let badMeta = ["title": "Song", "arturl": "ftp://example.com/cover.jpg"]
        #expect(VLCWire.state(scalars: scalars, meta: badMeta, currentName: nil, now: Date(), isLocalHost: true)?.track?.artworkURL == nil)
    }

    @Test func localArtworkAllowedOnlyForLoopbackHost() {
        let scalars = ["state": "playing", "time": "3", "length": "200"]
        let pathMeta = ["title": "Song", "arturl": "/tmp/cover.jpg"]
        let fileMeta = ["title": "Song", "arturl": "file:///tmp/cover.jpg"]
        let httpMeta = ["title": "Song", "arturl": "http://img.example/cover.jpg"]
        #expect(VLCWire.state(scalars: scalars, meta: pathMeta, currentName: nil, isLocalHost: true)?.track?.artworkURL?.isFileURL == true)
        #expect(VLCWire.state(scalars: scalars, meta: fileMeta, currentName: nil, isLocalHost: true)?.track?.artworkURL?.isFileURL == true)
        #expect(VLCWire.state(scalars: scalars, meta: httpMeta, currentName: nil, isLocalHost: true)?.track?.artworkURL?.absoluteString == "http://img.example/cover.jpg")
        #expect(VLCWire.state(scalars: scalars, meta: pathMeta, currentName: nil, isLocalHost: false)?.track?.artworkURL == nil)
        #expect(VLCWire.state(scalars: scalars, meta: fileMeta, currentName: nil, isLocalHost: false)?.track?.artworkURL == nil)
        #expect(VLCWire.state(scalars: scalars, meta: pathMeta, currentName: nil)?.track?.artworkURL == nil)
        #expect(VLCWire.state(scalars: scalars, meta: httpMeta, currentName: nil, isLocalHost: false)?.track?.artworkURL?.absoluteString == "http://img.example/cover.jpg")
    }
}
