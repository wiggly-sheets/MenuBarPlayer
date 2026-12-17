import Foundation
import Testing
@testable import MenuBarPlayer

@Suite("Review regressions")
@MainActor
struct ReviewRegressionTests {
    @Test func storedEmptyPopoverControlsStaysEmpty() {
        #expect(AppSettings.parseControls("") == [])
        #expect(AppSettings.parseControls(nil) == nil)
        #expect(AppSettings.parseControls(",") == nil)
    }

    @Test func visualizerTintSupportMatchesPainters() {
        #expect(!VisualizerStyle.retro.usesTint)
        #expect(!VisualizerStyle.aurora.usesTint)
        #expect(!VisualizerStyle.lava.usesTint)
        #expect(!VisualizerStyle.fireflies.usesTint)
        #expect(!VisualizerStyle.orb.usesTint)
        #expect(VisualizerStyle.vinyl.usesTint)
        #expect(VisualizerStyle.helix.usesTint)
        #expect(VisualizerStyle.shell.usesTint)
    }

    @Test func embyNormalizationKeepsExplicitReverseProxyPaths() {
        #expect(EmbySource.normalizedBaseURL("http://127.0.0.1:8096") == "http://127.0.0.1:8096/emby")
        #expect(EmbySource.normalizedBaseURL("http://127.0.0.1:8096/") == "http://127.0.0.1:8096/emby")
        #expect(EmbySource.normalizedBaseURL("https://host:8920") == "https://host:8920/emby")
        #expect(EmbySource.normalizedBaseURL("https://music.example.com") == "https://music.example.com")
        #expect(EmbySource.normalizedBaseURL("https://music.example.com/custom") == "https://music.example.com/custom")
        #expect(EmbySource.normalizedBaseURL("https://music.example.com/emby") == "https://music.example.com/emby")
    }

    @Test func pickerColorRoundTripsStoredHex() {
        #expect(AppSettings.baseColor(fromHex: "0A84FF") != nil)
        #expect(AppSettings.hexString(AppSettings.pickerColor(fromHex: "0A84FF")) == "0A84FF")
    }

    @Test func kodiRemoteArtworkPathIsNotReturnedAsLocalFile() {
        let local: KodiWire.JSONDict = ["art": ["thumb": "image://%2Ftmp%2Fdefinitely-not-existing-cover.jpg"]]
        #expect(KodiWire.kodiArtworkURL(local) == nil)
        let remote: KodiWire.JSONDict = ["art": ["thumb": "image://http%3A%2F%2Fexample.com%2Fcover.jpg"]]
        #expect(KodiWire.kodiArtworkURL(remote)?.absoluteString == "http://example.com/cover.jpg")
    }
}
