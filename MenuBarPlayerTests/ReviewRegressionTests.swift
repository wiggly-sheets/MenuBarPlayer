import AppKit
import Combine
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

    @Test func noOpArtworkTintSyncDoesNotPublishSettingsChanges() {
        let suite = "com.zm.menubarplayer.tests.tintloop.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        let coordinator = Coordinator()
        let controller = PopoverWindowController(
            coordinator: coordinator,
            settings: settings,
            analyzer: SpectrumAnalyzer()
        )
        var changes = 0
        let cancellable = settings.objectWillChange.sink { changes += 1 }
        defer { cancellable.cancel() }

        controller.updateVisualizerArtworkTint()
        controller.updateVisualizerArtworkTint()
        controller.updateVisualizerArtworkTint()

        #expect(changes == 0)
    }

    @Test func marqueeOverlayDrawsWithLayersOnly() {
        let view = MarqueeOverlayView(frame: NSRect(x: 0, y: 0, width: 120, height: 18))
        view.update(text: "A long title", font: .systemFont(ofSize: 12), color: .black, dimmed: false, reduceMotion: true)
        let textLayers = view.layer?.sublayers?.compactMap { $0 as? CATextLayer } ?? []
        #expect(view.subviews.isEmpty)
        #expect(!textLayers.isEmpty)
        #expect(!textLayers[0].isHidden)
        #expect(textLayers[0].truncationMode == .end)
        #expect((textLayers[0].string as? NSAttributedString)?.string == "A long title")
    }

    @Test func visualizerOverlayFreezesPausedFrameAndResumesImmediately() {
        let display = SpectrumDisplay()
        display.isRunning = true
        display.bands = [0.2, 0.4, 0.7, 0.9, 0.5, 0.3, 0.6, 0.8, 0.4, 0.2, 0.5, 0.7, 0.3, 0.6, 0.8, 0.1]
        let view = VisualizerOverlayView(frame: NSRect(x: 0, y: 0, width: 40, height: 14))
        view.layoutSubtreeIfNeeded()
        let pixels: (CGImage) -> Data? = { image in
            guard let data = image.dataProvider?.data else { return nil }
            return data as Data
        }
        func image() -> CGImage? {
            guard let contents = view.layer?.sublayers?.first?.contents else { return nil }
            return (contents as! CGImage)
        }

        view.update(
            style: .spectrum, playing: true, tint: .systemBlue, labelColor: .labelColor,
            dimmed: false, reduceMotion: false, spectrum: display, scale: 2
        )
        view.stop()
        guard let activeImage = image(), let activePixels = pixels(activeImage) else {
            Issue.record("active visualizer image missing")
            return
        }

        display.isRunning = false
        display.bands = Array(repeating: 0, count: display.bands.count)
        view.update(
            style: .spectrum, playing: false, tint: .systemBlue, labelColor: .labelColor,
            dimmed: false, reduceMotion: false, spectrum: display, scale: 2
        )
        guard let pausedImage = image() else {
            Issue.record("paused visualizer image missing")
            return
        }
        #expect(pixels(pausedImage) == activePixels)

        display.isRunning = true
        view.update(
            style: .spectrum, playing: true, tint: .systemBlue, labelColor: .labelColor,
            dimmed: false, reduceMotion: false, spectrum: display, scale: 2
        )
        view.stop()
        guard let resumedImage = image() else {
            Issue.record("resumed visualizer image missing")
            return
        }
        #expect(pixels(resumedImage) == activePixels)
    }

    @Test func kodiRemoteArtworkPathIsNotReturnedAsLocalFile() {
        let local: KodiWire.JSONDict = ["art": ["thumb": "image://%2Ftmp%2Fdefinitely-not-existing-cover.jpg"]]
        #expect(KodiWire.kodiArtworkURL(local) == nil)
        let remote: KodiWire.JSONDict = ["art": ["thumb": "image://http%3A%2F%2Fexample.com%2Fcover.jpg"]]
        #expect(KodiWire.kodiArtworkURL(remote)?.absoluteString == "http://example.com/cover.jpg")
    }
}
