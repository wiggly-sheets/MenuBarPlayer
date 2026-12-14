import Foundation
import Testing
@testable import MenuBarPlayer

@Suite("foobar2000 wire")
struct FoobarWireTests {
    private let playerJSON = """
    {"player":{"playbackState":"playing","activeItem":{"playlistId":"guid-1","playlistIndex":0,"index":2,"position":45.5,"duration":210,"columns":["Song","Band","Record"]},"playbackMode":5,"options":[{"id":"playbackOrder","value":5,"enumNames":["Default","Shuffle (tracks)","Shuffle (albums)","Shuffle (folders)","Repeat (playlist)","Repeat (track)"]}]}}
    """

    private func player(_ json: String = "") -> [String: Any] {
        let data = Data((json.isEmpty ? playerJSON : json).utf8)
        let root = FoobarWire.dict(data) ?? [:]
        return FoobarWire.player(in: root) ?? [:]
    }

    @Test func stateMapsPlayingAndRepeatTrackMode() {
        let state = FoobarWire.state(player: player(), now: Date())
        #expect(state?.track?.title == "Song")
        #expect(state?.track?.artist == "Band")
        #expect(state?.track?.album == "Record")
        #expect(state?.track?.duration == 210)
        #expect(state?.position == 45.5)
        #expect(state?.status == .playing)
        #expect(state?.shuffle == nil)
        #expect(state?.repeatMode == .one)
    }

    @Test func modeStateCoversConflatedEnum() {
        let names = ["Default", "Shuffle (tracks)", "Shuffle (albums)", "Shuffle (folders)", "Repeat (playlist)", "Repeat (track)"]
        #expect(FoobarWire.modeState(names: names, index: 0).shuffle == false)
        #expect(FoobarWire.modeState(names: names, index: 0).repeatMode == .off)
        #expect(FoobarWire.modeState(names: names, index: 2).shuffle == true)
        #expect(FoobarWire.modeState(names: names, index: 2).repeatMode == nil)
        #expect(FoobarWire.modeState(names: names, index: 4).shuffle == nil)
        #expect(FoobarWire.modeState(names: names, index: 4).repeatMode == .all)
        #expect(FoobarWire.modeState(names: names, index: 9).shuffle == nil)
    }

    @Test func stateNilWhenStopped() {
        let json = playerJSON.replacingOccurrences(of: "\"playing\"", with: "\"stopped\"")
        #expect(FoobarWire.state(player: player(json), now: Date()) == nil)
    }

    @Test func queueItemsFromColumnsAndCurrentIndex() {
        let items: [[String: Any]] = [
            ["columns": ["First", "A"]],
            ["columns": ["Second", "B"]],
            ["columns": [String]()],
        ]
        let queue = FoobarWire.queueItems(items: items, currentIndex: 1)
        #expect(queue.count == 3)
        #expect(queue[0].title == "First")
        #expect(queue[1].isCurrent == true)
        #expect(queue[2].title == "Unknown")
    }

    @Test func currentPlaylistPrefersFlaggedThenIndex() {
        let json = """
        {"playlists":[{"id":"p0","index":0,"isCurrent":false},{"id":"p1","index":1,"isCurrent":true}]}
        """
        let root = FoobarWire.dict(Data(json.utf8)) ?? [:]
        #expect(FoobarWire.currentPlaylist(in: root, playlistIndex: 0) == "p1")
        #expect(FoobarWire.currentPlaylist(in: root, playlistIndex: 5) == "p1")
    }

    @Test func localPathFromFourthColumn() {
        let json = playerJSON.replacingOccurrences(of: "\"Record\"]}", with: "\"Record\",\"/music/song.flac\"]}")
        let state = FoobarWire.state(player: player(json), now: Date())
        #expect(state?.track?.localPath == "/music/song.flac")
        #expect(FoobarWire.state(player: player(), now: Date())?.track?.localPath == nil)
    }
}