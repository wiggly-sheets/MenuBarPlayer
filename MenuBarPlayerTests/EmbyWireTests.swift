import Foundation
import Testing
@testable import MenuBarPlayer

@Suite("Emby wire")
struct EmbyWireTests {
    private func dict(_ json: String) -> [String: Any] {
        let data = Data(json.utf8)
        return (try! JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    private func array(_ json: String) -> [[String: Any]] {
        let data = Data(json.utf8)
        return (try! JSONSerialization.jsonObject(with: data) as? [[String: Any]]) ?? []
    }

    @Test
    func stateMapsTicksShuffleAndRepeat() {
        let session = dict("""
        {"SupportedCommands": ["SetPlaybackOrder", "SetRepeatMode"],
         "NowPlayingItem": {"Id": "i1", "Name": "Song", "Type": "Audio", "MediaType": "Audio",
          "RunTimeTicks": 1800000000, "Artists": ["A", "B"], "Album": "Alb"},
         "PlayState": {"IsPaused": false, "PositionTicks": 300000000,
          "RepeatMode": "RepeatOne", "PlaybackOrder": "Shuffle", "Shuffle": false}}
        """)
        let state = EmbyWire.state(session: session)
        #expect(state?.status == .playing)
        #expect(state?.track?.title == "Song")
        #expect(state?.track?.artist == "A, B")
        #expect(state?.track?.album == "Alb")
        #expect(state?.track?.duration == 180)
        #expect(state?.position == 30)
        #expect(state?.shuffle == true)
        #expect(state?.repeatMode == .one)
    }

    @Test
    func stateShuffleFlagWhenNoPlaybackOrderAndPaused() {
        let session = dict("""
        {"SupportedCommands": ["SetShuffleQueue", "SetRepeatMode"],
         "NowPlayingItem": {"Id": "i1", "Name": "Song", "Type": "Audio"},
         "PlayState": {"IsPaused": true, "Shuffle": true, "RepeatMode": "RepeatAll"}}
        """)
        let state = EmbyWire.state(session: session)
        #expect(state?.status == .paused)
        #expect(state?.shuffle == true)
        #expect(state?.repeatMode == .all)
        #expect(state?.track?.duration == nil)
    }

    @Test
    func stateNilWithoutItemAndUnknownRepeat() {
        #expect(EmbyWire.state(session: dict("{}")) == nil)
        let session = dict("""
        {"SupportedCommands": ["SetRepeatMode"],
         "NowPlayingItem": {"Id": "i1", "Name": "Song", "Type": "Audio"},
         "PlayState": {"RepeatMode": "Bogus"}}
        """)
        #expect(EmbyWire.state(session: session)?.repeatMode == nil)
    }

    @Test
    func stateHidesModesNotInSupportedCommands() {
        let session = dict("""
        {"NowPlayingItem": {"Id": "i1", "Name": "Song", "Type": "Audio"},
         "PlayState": {"Shuffle": true, "RepeatMode": "RepeatAll"}}
        """)
        let state = EmbyWire.state(session: session)
        #expect(state?.shuffle == nil)
        #expect(state?.repeatMode == nil)

        let shuffleOnly = dict("""
        {"SupportedCommands": ["SetShuffleQueue"],
         "NowPlayingItem": {"Id": "i1", "Name": "Song", "Type": "Audio"},
         "PlayState": {"Shuffle": false, "RepeatMode": "RepeatAll"}}
        """)
        let partial = EmbyWire.state(session: shuffleOnly)
        #expect(partial?.shuffle == false)
        #expect(partial?.repeatMode == nil)

        let repeatOnly = dict("""
        {"SupportedCommands": ["SetRepeatMode"],
         "NowPlayingItem": {"Id": "i1", "Name": "Song", "Type": "Audio"},
         "PlayState": {"Shuffle": true, "RepeatMode": "RepeatAll"}}
        """)
        let other = EmbyWire.state(session: repeatOnly)
        #expect(other?.shuffle == nil)
        #expect(other?.repeatMode == .all)
    }

    @Test
    func pickSessionFiltersVideoAndNonControllable() {
        let sessions = array("""
        [{"Id": "v", "SupportsRemoteControl": true, "SupportedCommands": [],
          "NowPlayingItem": {"Id": "x", "Name": "Film", "MediaType": "Video"}},
         {"Id": "n", "SupportsRemoteControl": false, "SupportedCommands": [],
          "NowPlayingItem": {"Id": "y", "Name": "Nope", "MediaType": "Audio"}},
         {"Id": "ok", "SupportsRemoteControl": true, "SupportedCommands": ["SetRepeatMode"],
          "NowPlayingItem": {"Id": "z", "Name": "Yes", "MediaType": "Audio"}}]
        """)
        let picked = EmbyWire.pickSession(sessions: sessions)
        #expect(picked?["Id"] as? String == "ok")
        #expect(picked.map(EmbyWire.supportedCommands) == ["SetRepeatMode"])
    }

    @Test
    func commandsFollowSupportedCapabilities() {
        let queue = EmbyWire.shuffleCommand(on: true, supported: ["SetShuffleQueue", "SetPlaybackOrder"])
        #expect(queue?.name == "SetShuffleQueue")
        #expect(queue?.arguments == ["ShuffleMode": "Shuffle"])
        let order = EmbyWire.shuffleCommand(on: false, supported: ["SetPlaybackOrder"])
        #expect(order?.name == "SetPlaybackOrder")
        #expect(order?.arguments == ["PlaybackOrder": "Default"])
        #expect(EmbyWire.shuffleCommand(on: true, supported: ["SetRepeatMode"]) == nil)
        #expect(EmbyWire.repeatCommand(mode: .one, supported: ["SetRepeatMode"])?.arguments == ["RepeatMode": "RepeatOne"])
        #expect(EmbyWire.repeatCommand(mode: .off, supported: []) == nil)
    }

    @Test
    func supportedCommandsParseMissingOrInvalidAsEmpty() {
        #expect(EmbyWire.supportedCommands(dict("{}")).isEmpty)
        #expect(EmbyWire.supportedCommands(dict(#"{"SupportedCommands": "Pause"}"#)).isEmpty)
    }

    @Test
    func queueEntriesParseEnvelopeArrayAndInline() {
        let envelope = dict("""
        {"Items": [{"Id": "a", "PlaylistItemId": 1},
                   {"Id": "b", "PlaylistItemId": "p2", "Type": "Audio", "Name": "Bee"}],
         "TotalRecordCount": 2}
        """)
        let entries = EmbyWire.queueEntries(from: envelope)
        #expect(entries.map(\.id) == ["a", "b"])
        #expect(entries.map(\.playlistItemId) == ["1", "p2"])
        #expect(entries[0].inline == nil)
        #expect(entries[1].inline?["Name"] as? String == "Bee")
        let bare = array(#"[{"Id": "a", "PlaylistItemId": "p1"}]"#)
        #expect(EmbyWire.queueEntries(from: bare).map(\.id) == ["a"])
    }

    @Test
    func currentIndexResolutionOrder() {
        let entries = [
            EmbyWire.QueueEntry(id: "a", playlistItemId: "p1", inline: nil),
            EmbyWire.QueueEntry(id: "b", playlistItemId: "p2", inline: nil),
            EmbyWire.QueueEntry(id: "a", playlistItemId: "p3", inline: nil),
        ]
        #expect(EmbyWire.currentIndex(entries: entries, playlistItemId: "p2", playlistIndex: 0, currentItemId: "a") == 1)
        #expect(EmbyWire.currentIndex(entries: entries, playlistItemId: nil, playlistIndex: 2, currentItemId: "a") == 2)
        #expect(EmbyWire.currentIndex(entries: entries, playlistItemId: nil, playlistIndex: nil, currentItemId: "b") == 1)
        #expect(EmbyWire.currentIndex(entries: entries, playlistItemId: nil, playlistIndex: nil, currentItemId: "a") == nil)
    }

    @Test
    func queueItemsJoinAndMarkCurrent() {
        let entries = [
            EmbyWire.QueueEntry(id: "a", playlistItemId: "p1", inline: nil),
            EmbyWire.QueueEntry(id: "b", playlistItemId: "p2", inline: nil),
        ]
        let byId = ["a": dict(#"{"Id": "a", "Name": "Alpha", "Artists": ["AA"]}"#)]
        let items = EmbyWire.queueItems(entries: entries, itemsById: byId, currentIndex: 1)
        #expect(items.map(\.title) == ["Alpha", "Unknown"])
        #expect(items.map(\.artist) == ["AA", ""])
        #expect(items.map(\.isCurrent) == [false, true])
        #expect(items.map(\.identifier) == ["p1", "p2"])
    }
}

@Suite("Emby artwork")
struct EmbyArtworkTests {
    @Test func artworkURLUsesItemIDTagAndToken() {
        let session: [String: Any] = ["NowPlayingItem": ["Name": "Song", "Id": "item42", "ImageTags": ["Primary": "tag123"]] as [String: Any]]
        let url = EmbyWire.artworkURL(session: session, baseURL: "http://127.0.0.1:8096/", token: "TEST")
        #expect(url?.absoluteString == "http://127.0.0.1:8096/Items/item42/Images/Primary?tag=tag123&api_key=TEST")
        #expect(EmbyWire.artworkURL(session: session, baseURL: "http://127.0.0.1:8096", token: nil) == nil)
    }
}
