import Foundation
import Testing
@testable import MenuBarPlayer

private func lyrionDict(_ json: String) -> [String: Any] {
    let data = Data(json.utf8)
    return (try! JSONSerialization.jsonObject(with: data) as! [String: Any])
}

@Suite("Lyrion wire")
struct LyrionWireTests {
    @Test func stateMapsModesAndLoopEntry() {
        let result = lyrionDict("""
        {"mode":"play","time":42.5,"playlist repeat":1,"playlist shuffle":2,
         "playlist_loop":[{"title":"Song","artist":"Band","album":"Record","duration":"200","id":7}]}
        """)
        let state = LyrionWire.state(result: result, now: Date(timeIntervalSince1970: 0))
        #expect(state?.track?.title == "Song")
        #expect(state?.track?.artist == "Band")
        #expect(state?.track?.album == "Record")
        #expect(state?.track?.duration == 200)
        #expect(state?.status == .playing)
        #expect(state?.position == 42.5)
        #expect(state?.shuffle == true)
        #expect(state?.repeatMode == .one)
    }

    @Test func statePausedRepeatAllAndNoShuffle() {
        let result = lyrionDict("""
        {"mode":"pause","_time":3,"playlist repeat":2,"playlist shuffle":0,
         "playlist_loop":[{"title":"Quiet","artist":["A","B"],"album":"","duration":0}]}
        """)
        let state = LyrionWire.state(result: result, now: Date(timeIntervalSince1970: 0))
        #expect(state?.status == .paused)
        #expect(state?.position == 3)
        #expect(state?.shuffle == false)
        #expect(state?.repeatMode == .all)
        #expect(state?.track?.artist == "A, B")
        #expect(state?.track?.duration == nil)
    }

    @Test func stateNilWhenStoppedOrEmpty() {
        let stopped = lyrionDict(#"{"mode":"stop","playlist_loop":[{"title":"Song"}]}"#)
        #expect(LyrionWire.state(result: stopped, now: Date(timeIntervalSince1970: 0)) == nil)
        let empty = lyrionDict(#"{"mode":"play","playlist_loop":[]}"#)
        #expect(LyrionWire.state(result: empty, now: Date(timeIntervalSince1970: 0)) == nil)
    }

    @Test func pickPlayerPrefersPlaying() {
        let result = lyrionDict("""
        {"players_loop":[
          {"playerid":"aa:bb","name":"Kitchen","isplaying":0},
          {"playerid":"cc:dd","name":"Office","isplaying":1}]}
        """)
        let players = LyrionWire.players(result)
        #expect(LyrionWire.pickPlayer(players)?.id == "cc:dd")
        #expect(LyrionWire.pickPlayer([]) == nil)
    }

    @Test func queueItemsMarkCurrentAndKeepIdentifiers() {
        let result = lyrionDict("""
        {"playlist_cur_index":"1","playlist_loop":[
          {"title":"One","artist":"A","id":11},
          {"title":"Two","artist":"B","id":12},
          {"artist":"C"}]}
        """)
        let items = LyrionWire.queueItems(result: result)
        #expect(items.count == 3)
        #expect(items[1].isCurrent)
        #expect(!items[0].isCurrent)
        #expect(items[2].title == "Unknown")
        #expect(items[0].identifier == "11")
    }
}

@Suite("Lyrion artwork")
struct LyrionArtworkTests {
    @Test func coverIDFromLoopOrResult() {
        let result: [String: Any] = ["mode": "play", "playlist_loop": [["title": "Song", "coverid": "12345"] as [String: Any]]] 
        #expect(LyrionWire.coverID(result: result) == "12345")
        let top: [String: Any] = ["mode": "play", "coverid": "678", "playlist_loop": [] as [Any]]
        #expect(LyrionWire.coverID(result: top) == "678")
    }
}
