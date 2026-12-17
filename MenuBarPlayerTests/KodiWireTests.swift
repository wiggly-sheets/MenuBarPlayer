import Foundation
import Testing
@testable import MenuBarPlayer

@Suite("Kodi wire")
struct KodiWireTests {
    private func json(_ text: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
    }

    @Test func stateMapsSpeedShuffleRepeat() {
        let properties = json("""
        {"speed":1,"time":{"hours":0,"minutes":1,"seconds":30,"milliseconds":500},"totaltime":{"hours":0,"minutes":3,"seconds":20,"milliseconds":0},"playlistid":0,"position":2,"repeat":"one","shuffled":true,"canshuffle":true}
        """)
        let item = json("""
        {"title":"Song","artist":["Artist A","Artist B"],"album":"Album","duration":200}
        """)
        let state = KodiWire.state(properties: properties, item: item)
        #expect(state?.track?.title == "Song")
        #expect(state?.track?.artist == "Artist A, Artist B")
        #expect(state?.status == .playing)
        #expect(state?.position == 90.5)
        #expect(state?.track?.duration == 200)
        #expect(state?.shuffle == true)
        #expect(state?.repeatMode == .one)
    }

    @Test func pausedWhenSpeedZeroAndShuffleNilWhenUnsupported() {
        let properties = json("""
        {"speed":0,"repeat":"all","shuffled":false,"canshuffle":false}
        """)
        let item = json("""
        {"label":"Fallback Title","artist":"Solo Artist","duration":0}
        """)
        let state = KodiWire.state(properties: properties, item: item)
        #expect(state?.track?.title == "Fallback Title")
        #expect(state?.track?.artist == "Solo Artist")
        #expect(state?.status == .paused)
        #expect(state?.shuffle == nil)
        #expect(state?.repeatMode == .all)
        #expect(state?.track?.duration == nil)
    }

    @Test func audioPlayerPicked() {
        let active = [json("""
        {"playerid":1,"type":"video"}
        """), json("""
        {"playerid":0,"type":"audio"}
        """)]
        #expect(KodiWire.audioPlayerID(activePlayers: active) == 0)
        #expect(KodiWire.audioPlayerID(activePlayers: [active[0]]) == nil)
    }

    @Test func queueItemsMarkCurrent() {
        let items = [
            json("""
            {"label":"One","artist":["A1"]}
            """),
            json("""
            {"title":"Two","artist":["A2","A3"],"duration":120}
            """),
        ]
        let queue = KodiWire.queueItems(items: items, currentPosition: 1)
        #expect(queue.map(\.title) == ["One", "Two"])
        #expect(queue.map(\.isCurrent) == [false, true])
        #expect(queue[1].artist == "A2, A3")
    }

    @Test func localPathFromItemFile() {
        let properties = json("{\"speed\":1,\"repeat\":\"off\"}")
        let item = json("{\"title\":\"Song\",\"file\":\"/music/song.mp3\"}")
        #expect(KodiWire.state(properties: properties, item: item)?.track?.localPath == "/music/song.mp3")
        let remoteItem = json("{\"title\":\"Song\",\"file\":\"smb://nas/music/song.mp3\"}")
        #expect(KodiWire.state(properties: properties, item: remoteItem)?.track?.localPath == nil)
    }

    @Test func canRepeatFalseHidesRepeatMode() {
        let properties = json("""
        {"speed": 1, "repeat": "all", "canrepeat": false}
        """)
        let item = json("""
        {"title": "Song", "artist": ["Artist"], "duration": 200}
        """)
        let state = KodiWire.state(properties: properties, item: item)
        #expect(state?.repeatMode == nil)
    }

    @Test func canSeekMapsSupportsSeek() {
        let item = json("""
        {"title": "Song", "artist": ["Artist"], "duration": 200}
        """)
        let yes = json("""
        {"speed": 1, "canseek": true}
        """)
        let no = json("""
        {"speed": 1, "canseek": false}
        """)
        #expect(KodiWire.state(properties: yes, item: item)?.supportsSeek == true)
        #expect(KodiWire.state(properties: no, item: item)?.supportsSeek == false)
    }

}

@Suite("Kodi artwork")
struct KodiArtworkTests {
    @Test func artworkURLDecodesImageScheme() {
        let item: [String: Any] = ["title": "Song", "art": ["thumb": "image://http%3A%2F%2Fhost%2Fimg.jpg"] as [String: Any]]
        #expect(KodiWire.state(properties: [:], item: item)?.track?.artworkURL?.absoluteString == "http://host/img.jpg")
        let httpItem: [String: Any] = ["title": "Song", "art": ["thumb": "https://host/cover.jpg"] as [String: Any]]
        #expect(KodiWire.state(properties: [:], item: httpItem)?.track?.artworkURL?.absoluteString == "https://host/cover.jpg")
    }
}
