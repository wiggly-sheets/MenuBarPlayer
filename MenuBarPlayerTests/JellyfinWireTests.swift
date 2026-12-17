import Foundation
import Testing
@testable import MenuBarPlayer

@Suite("Jellyfin wire")
struct JellyfinWireTests {

    private func dict(_ json: String) -> JellyfinWire.JSONDict {
        let object = try! JSONSerialization.jsonObject(with: Data(json.utf8))
        return object as! JellyfinWire.JSONDict
    }

    private func array(_ json: String) -> [JellyfinWire.JSONDict] {
        let object = try! JSONSerialization.jsonObject(with: Data(json.utf8))
        return object as! [JellyfinWire.JSONDict]
    }

    private let sessionJSON = """
    {"Id":"s1","UserId":"u1","SupportsRemoteControl":true,
     "SupportedCommands":["SetPlaybackOrder","SetRepeatMode"],
     "PlayState":{"IsPaused":false,"PositionTicks":70000000,"PlaybackOrder":"Shuffle","RepeatMode":"RepeatOne"},
     "NowPlayingItem":{"Id":"i1","Name":"Song One","Album":"Album A","Artists":["Artist A","Guest"],"MediaType":"Audio","RunTimeTicks":1800000000},
     "NowPlayingQueue":[{"Id":"i1","PlaylistItemId":"p1"},{"Id":"i2","PlaylistItemId":"p2"},{"Id":"i1","PlaylistItemId":"p3"}]}
    """

    @Test func stateMapsTicksShuffleAndRepeat() {
        let state = JellyfinWire.state(session: dict(sessionJSON))
        #expect(state?.track?.title == "Song One")
        #expect(state?.track?.artist == "Artist A, Guest")
        #expect(state?.track?.album == "Album A")
        #expect(state?.track?.duration == 180)
        #expect(state?.position == 7)
        #expect(state?.status == .playing)
        #expect(state?.shuffle == true)
        #expect(state?.repeatMode == .one)
    }

    @Test func statePausedWithUnknownModes() {
        let session = dict("""
        {"PlayState":{"IsPaused":true,"PositionTicks":"30000000"},
         "NowPlayingItem":{"Name":"Quiet Song","MediaType":"Audio"}}
        """)
        let state = JellyfinWire.state(session: session)
        #expect(state?.status == .paused)
        #expect(state?.position == 3)
        #expect(state?.shuffle == nil)
        #expect(state?.repeatMode == nil)
        #expect(state?.track?.duration == nil)
    }

    @Test func stateHidesModesNotInSupportedCommands() {
        let session = dict("""
        {"PlayState":{"PlaybackOrder":"Shuffle","RepeatMode":"RepeatAll"},
         "NowPlayingItem":{"Name":"Song","MediaType":"Audio"}}
        """)
        let state = JellyfinWire.state(session: session)
        #expect(state?.shuffle == nil)
        #expect(state?.repeatMode == nil)

        let shuffleOnly = dict("""
        {"SupportedCommands":["SetShuffleQueue"],
         "PlayState":{"PlaybackOrder":"Shuffle","RepeatMode":"RepeatAll"},
         "NowPlayingItem":{"Name":"Song","MediaType":"Audio"}}
        """)
        let partial = JellyfinWire.state(session: shuffleOnly)
        #expect(partial?.shuffle == true)
        #expect(partial?.repeatMode == nil)

        let repeatOnly = dict("""
        {"SupportedCommands":["SetRepeatMode"],
         "PlayState":{"PlaybackOrder":"Shuffle","RepeatMode":"RepeatOne"},
         "NowPlayingItem":{"Name":"Song","MediaType":"Audio"}}
        """)
        let other = JellyfinWire.state(session: repeatOnly)
        #expect(other?.shuffle == nil)
        #expect(other?.repeatMode == .one)
    }

    @Test func stateNilWithoutNowPlayingItem() {
        #expect(JellyfinWire.state(session: dict("{\"PlayState\":{}}")) == nil)
    }

    @Test func pickSessionFiltersAndPrefersUser() {
        let other = dict("{\"Id\":\"other\",\"UserId\":\"u2\",\"SupportsRemoteControl\":true,\"NowPlayingItem\":{\"MediaType\":\"Audio\"}}")
        let mine = dict("{\"Id\":\"mine\",\"UserId\":\"u1\",\"SupportsRemoteControl\":true,\"NowPlayingItem\":{\"MediaType\":\"Audio\"}}")
        let video = dict("{\"Id\":\"video\",\"UserId\":\"u1\",\"SupportsRemoteControl\":true,\"NowPlayingItem\":{\"MediaType\":\"Video\"}}")
        let locked = dict("{\"Id\":\"locked\",\"UserId\":\"u1\",\"SupportsRemoteControl\":false,\"NowPlayingItem\":{\"MediaType\":\"Audio\"}}")
        let idle = dict("{\"Id\":\"idle\",\"UserId\":\"u1\",\"SupportsRemoteControl\":true}")
        let picked = JellyfinWire.pickSession(sessions: [other, video, locked, idle, mine], userId: "u1")
        #expect(picked?["Id"] as? String == "mine")
        let fallback = JellyfinWire.pickSession(sessions: [other, mine], userId: "nobody")
        #expect(fallback?["Id"] as? String == "other")
        #expect(JellyfinWire.pickSession(sessions: [video, idle], userId: nil) == nil)
    }

    @Test func commandsFollowSupportedCapabilities() {
        let session = dict("{\"SupportedCommands\":[\"SetShuffleQueue\",\"SetRepeatMode\"]}")
        let supported = JellyfinWire.supportedCommands(session)
        #expect(supported == ["SetShuffleQueue", "SetRepeatMode"])
        #expect(JellyfinWire.supportedCommands(dict("{}")).isEmpty)
        let queue = JellyfinWire.shuffleCommand(on: true, supported: supported)
        #expect(queue?.name == "SetShuffleQueue")
        #expect(queue?.arguments == ["ShuffleMode": "Shuffle"])
        let order = JellyfinWire.shuffleCommand(on: false, supported: ["SetPlaybackOrder"])
        #expect(order?.name == "SetPlaybackOrder")
        #expect(order?.arguments == ["PlaybackOrder": "Default"])
        #expect(JellyfinWire.shuffleCommand(on: true, supported: []) == nil)
        #expect(JellyfinWire.repeatCommand(mode: .all, supported: supported)?.arguments == ["RepeatMode": "RepeatAll"])
        #expect(JellyfinWire.repeatCommand(mode: .off, supported: ["SetShuffleQueue"]) == nil)
    }

    @Test func queueItemsJoinByIdAndMarkCurrent() {
        let session = dict(sessionJSON)
        let entries = JellyfinWire.queueEntries(session: session)
        #expect(entries.count == 3)
        #expect(entries[1].id == "i2")
        #expect(entries[1].playlistItemId == "p2")
        let items = JellyfinWire.itemsById(array("""
        [{"Id":"i2","Name":"Song Two","Album":"Album B","Artists":["Artist B"]},
         {"Id":"i1","Name":"Song One","Album":"Album A","Artists":["Artist A"]}]
        """))
        let queue = JellyfinWire.queueItems(entries: entries, itemsById: items, currentPlaylistItemId: "p2", currentItemId: "i1")
        #expect(queue.map(\.title) == ["Song One", "Song Two", "Song One"])
        #expect(queue.map(\.position) == [0, 1, 2])
        #expect(queue.map(\.isCurrent) == [false, true, false])
        #expect(queue.map(\.identifier) == ["p1", "p2", "p3"])
        #expect(queue[1].artist == "Artist B")
    }

    @Test func queueItemsFallBackToItemIdAndUnknownTitles() {
        let entries = [
            JellyfinWire.QueueEntry(id: "i9", playlistItemId: nil),
            JellyfinWire.QueueEntry(id: "i2", playlistItemId: "p2"),
        ]
        let items = JellyfinWire.itemsById(array("[{\"Id\":\"i2\",\"Name\":\"Song Two\",\"Artists\":[\"Artist B\"]}]"))
        let queue = JellyfinWire.queueItems(entries: entries, itemsById: items, currentPlaylistItemId: nil, currentItemId: "i2")
        #expect(queue[0].title == "Unknown")
        #expect(queue[0].artist == "")
        #expect(queue.map(\.isCurrent) == [false, true])
        #expect(queue[0].identifier == "i9")
    }

    @Test func ticksToSecondsHandlesNumbersAndStrings() {
        #expect(JellyfinWire.ticksToSeconds(NSNumber(value: 70_000_000)) == 7)
        #expect(JellyfinWire.ticksToSeconds("70000000") == 7)
        #expect(JellyfinWire.ticksToSeconds("soon") == nil)
        #expect(JellyfinWire.ticksToSeconds(nil) == nil)
    }
}

@Suite("Jellyfin artwork")
struct JellyfinArtworkTests {
    @Test func artworkURLUsesItemIDTagAndToken() {
        let session: [String: Any] = ["NowPlayingItem": ["Name": "Song", "Id": "item42", "ImageTags": ["Primary": "tag123"]] as [String: Any]]
        let url = JellyfinWire.artworkURL(session: session, baseURL: "http://127.0.0.1:8096/", token: "TEST")
        #expect(url?.absoluteString == "http://127.0.0.1:8096/Items/item42/Images/Primary?tag=tag123&api_key=TEST")
        #expect(JellyfinWire.artworkURL(session: session, baseURL: "http://127.0.0.1:8096", token: nil) == nil)
    }
}
