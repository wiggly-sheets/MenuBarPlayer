import Foundation
import Testing
@testable import MenuBarPlayer

@Suite("JRiver wire")
struct JRiverWireTests {
    private let infoXML = """
    <?xml version="1.0" encoding="utf-8" standalone="yes"?>
    <Response Status="OK" Type="MCWS"><Item Name="State">2</Item><Item Name="PositionMS">30000</Item><Item Name="DurationMS">240000</Item><Item Name="PlayingNowPosition">4</Item><Item Name="Name">Song</Item><Item Name="Artist">Band</Item><Item Name="Album">Record</Item></Response>
    """

    private func info(_ xml: String) -> [String: String] {
        JRiverWire.parseItems(Data(xml.utf8))
    }

    @Test func stateMapsPlayingShuffleAndRepeat() {
        let state = JRiverWire.state(info: info(infoXML), shuffleMode: "On", repeatMode: "Track", now: Date())
        #expect(state?.track?.title == "Song")
        #expect(state?.track?.artist == "Band")
        #expect(state?.track?.album == "Record")
        #expect(state?.track?.duration == 240)
        #expect(state?.position == 30)
        #expect(state?.status == .playing)
        #expect(state?.shuffle == true)
        #expect(state?.repeatMode == .one)
    }

    @Test func statePausedAndStopRepeatIsNil() {
        let xml = infoXML.replacingOccurrences(of: "<Item Name=\"State\">2</Item>", with: "<Item Name=\"State\">1</Item>")
        let state = JRiverWire.state(info: info(xml), shuffleMode: "Off", repeatMode: "Stop", now: Date())
        #expect(state?.status == .paused)
        #expect(state?.shuffle == false)
        #expect(state?.repeatMode == nil)
    }

    @Test func stateNilWhenStopped() {
        let xml = infoXML.replacingOccurrences(of: "<Item Name=\"State\">2</Item>", with: "<Item Name=\"State\">0</Item>")
        #expect(JRiverWire.state(info: info(xml), shuffleMode: nil, repeatMode: nil, now: Date()) == nil)
    }

    @Test func playingNowPositionReadsOrDefaults() {
        #expect(JRiverWire.playingNowPosition(info: info(infoXML)) == 4)
        #expect(JRiverWire.playingNowPosition(info: ["Name": "Song"]) == -1)
    }

    @Test func queueItemsMarkCurrentAndKeepKeys() {
        let json = """
        [{"Key":101,"Name":"First","Artist":"A","Album":"Q","Duration":"180"},{"Key":102,"Name":"Second","Artist":"B","Album":"Q","Duration":"200"}]
        """
        let items = JRiverWire.queueItems(json: Data(json.utf8), currentPosition: 1)
        #expect(items.count == 2)
        #expect(items[0].title == "First")
        #expect(items[0].isCurrent == false)
        #expect(items[1].isCurrent == true)
        #expect(items.map(\.identifier) == ["101", "102"])
    }
}