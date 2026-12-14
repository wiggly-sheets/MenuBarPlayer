import Foundation
import Testing
@testable import MenuBarPlayer

@Suite("Plexamp wire")
struct PlexampWireTests {
    private let queueJSON = """
    {"version":1,"data":{"MediaContainer":{"playQueueID":1544,"playQueueSelectedItemID":19802,"playQueueSelectedMetadataItemID":"48558","Metadata":[
      {"playQueueItemID":19801,"ratingKey":"48570","key":"/library/metadata/48570","title":"Song One","grandparentTitle":"Artist One","parentTitle":"Album One","duration":160365},
      {"playQueueItemID":19802,"ratingKey":48558,"key":"/library/metadata/48558","title":"Song Two","grandparentTitle":"Artist Two","parentTitle":"Album Two","duration":200000},
      {"title":"Song Three","grandparentTitle":"Artist Three","parentTitle":"Album Three"}
    ]}}}
    """

    private var entries: [PlexampWire.Entry] {
        PlexampWire.parseQueueFile(Data(queueJSON.utf8))?.entries ?? []
    }

    @Test func parseTimelinesAndPlayer() {
        let xml = """
        <Response><Timeline type="music" state="playing" time="7000" duration="200000" playQueueItemID="19802" ratingKey="48558" shuffle="1" repeat="2"/><Timeline type="video" state="playing"/></Response>
        """
        let timelines = PlexampWire.parseTimelines(Data(xml.utf8))
        #expect(timelines.count == 2)
        let picked = PlexampWire.pickTimeline(timelines)
        #expect(picked?["playQueueItemID"] == "19802")

        let resources = """
        <Response><Player machineIdentifier="abc123" protocolCapabilities="timeline,playback,playqueues"/></Response>
        """
        let player = PlexampWire.parsePlayer(Data(resources.utf8))
        #expect(player?["machineIdentifier"] == "abc123")
    }

    @Test func stoppedTimelineNotPicked() {
        let xml = """
        <Response><Timeline type="music" state="stopped" time="0"/></Response>
        """
        #expect(PlexampWire.pickTimeline(PlexampWire.parseTimelines(Data(xml.utf8))) == nil)
    }

    @Test func stateJoinsQueueEntry() {
        let xml = """
        <Response><Timeline type="music" state="paused" time="7000" duration="200000" playQueueItemID="19802" ratingKey="48558" shuffle="0" repeat="1"/></Response>
        """
        let timeline = PlexampWire.pickTimeline(PlexampWire.parseTimelines(Data(xml.utf8)))!
        let state = PlexampWire.state(timeline: timeline, entries: entries)
        #expect(state?.track?.title == "Song Two")
        #expect(state?.track?.artist == "Artist Two")
        #expect(state?.track?.album == "Album Two")
        #expect(state?.status == .paused)
        #expect(state?.position == 7)
        #expect(state?.track?.duration == 200)
        #expect(state?.shuffle == false)
        #expect(state?.repeatMode == .one)
    }

    @Test func stateNilWithoutJoinableTitle() {
        let timeline: PlexampWire.Attrs = ["state": "playing", "playQueueItemID": "999"]
        #expect(PlexampWire.state(timeline: timeline, entries: entries) == nil)
    }

    @Test func queueItemsMarkCurrentAndCarryKeys() {
        let file = PlexampWire.parseQueueFile(Data(queueJSON.utf8))!
        #expect(file.selectedItemID == "19802")
        #expect(file.selectedRatingKey == "48558")
        let items = PlexampWire.queueItems(entries: file.entries, currentPlayQueueItemID: nil, currentRatingKey: nil, selectedItemID: file.selectedItemID)
        #expect(items.map(\.title) == ["Song One", "Song Two", "Song Three"])
        #expect(items.map(\.isCurrent) == [false, true, false])
        #expect(items.map(\.identifier) == ["/library/metadata/48570", "/library/metadata/48558", nil])

        let byTimeline = PlexampWire.queueItems(entries: file.entries, currentPlayQueueItemID: "19801", currentRatingKey: "48558", selectedItemID: nil)
        #expect(byTimeline.map(\.isCurrent) == [true, false, false])
    }
}