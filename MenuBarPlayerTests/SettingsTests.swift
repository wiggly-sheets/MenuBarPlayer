import Combine
import Foundation
import Testing

@testable import MenuBarPlayer

@Suite("Settings persistence")
@MainActor
struct SettingsTests {
    private func makeDefaults(_ suite: String) -> (defaults: UserDefaults, name: String) {
        let name = "com.zm.menubarplayer.tests.\(suite).\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return (defaults, name)
    }

    @Test func freshInstallUsesExpectedDefaults() {
        let (defaults, suite) = makeDefaults("defaults")
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)

        #expect(settings.showArtwork)
        #expect(settings.showTitle)
        #expect(settings.showSongTitle)
        #expect(settings.showArtist)
        #expect(!settings.showAlbum)
        #expect(settings.showHoverTooltip)
        #expect(settings.hoverShowSongTitle)
        #expect(settings.hoverShowAlbum)
        #expect(settings.hoverShowArtist)
        #expect(!settings.marquee)
        #expect(!settings.showControls)
        #expect(!settings.showVisualizer)
        #expect(settings.menuBarVisualizer)
        #expect(settings.popoverVisualizer)
        #expect(!settings.popoverMarquee)
        #expect(settings.popoverControls == TransportControl.allCases)
        #expect(settings.hiddenPopoverControls == [.skipBack, .skipForward, .stop])
        #expect(settings.sourcePriority == SourceID.defaultPriority)
        #expect(!settings.sourcePriorityEnabled)
        #expect(settings.pausedMenuBarDisplay == .normal)
        #expect(settings.titleWidth == 170)
        #expect(settings.menuBarFontName == "System")
        #expect(settings.menuBarFontSize == 13)
        #expect(settings.timeDisplayMode == .elapsed)
        #expect(settings.statusClickAction == .popover)
        #expect(settings.scrollWheelVolume)
        #expect(!settings.notificationsEnabled)
        #expect(!settings.autoHide)
        #expect(settings.showMenuBarItem)
        #expect(settings.hotKeyKeyCode == 49)
        #expect(settings.hotKeyDisplay == "⌃⌥⌘Space")
        #expect(settings.playPauseHotKeyKeyCode == -1)
        #expect(settings.playPauseHotKeyModifiers == 0)
        #expect(settings.playPauseHotKeyDisplay == "")
        #expect(settings.nextHotKeyKeyCode == -1)
        #expect(settings.previousHotKeyKeyCode == -1)
        #expect(settings.spotifyEnabled)
        #expect(settings.musicEnabled)
        #expect(settings.mediaRemoteEnabled)
        #expect(!settings.mpdEnabled)
        #expect(settings.mpdHost == "127.0.0.1")
        #expect(settings.mpdPort == 6600)
        #expect(!settings.vlcEnabled)
        #expect(settings.vlcHost == "127.0.0.1")
        #expect(settings.vlcPort == 8080)
        #expect(settings.kodiUsername == "kodi")
        #expect(settings.jriverPort == 52199)
        #expect(settings.foobarPort == 8880)
        #expect(settings.lyrionPort == 9000)
        #expect(settings.embyBaseURL == "http://127.0.0.1:8096/emby")
        #expect(settings.spotifyAppPath == "")
        #expect(settings.preferredSourceRaw == "")
        #expect(settings.popoverMaterial == .glass)
        #expect(settings.adaptiveTint)
        #expect(settings.menuBarVisualizerStyle == .spectrum)
        #expect(settings.popoverVisualizerStyle == .spectrum)
        #expect(settings.seekBarStyle == .flat)
        #expect(settings.menuBarTintMode == .primary)
        #expect(settings.popoverTintMode == .primary)
        #expect(settings.menuBarCustomHex == "FFFFFF")
        #expect(settings.popoverCustomHex == "FFFFFF")
        #expect(settings.accentModeRaw == "system")
        #expect(settings.accentHex == "0A84FF")
    }

    @Test func changesPersistAcrossInstances() {
        let (defaults, suite) = makeDefaults("roundtrip")
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        let priority = [SourceID.vlc, .mpd] + SourceID.defaultPriority.filter { $0 != .vlc && $0 != .mpd }
        let controls: [TransportControl] = [.playPause, .next, .previous, .stop, .skipBack, .skipForward, .shuffle, .toggleRepeat, .queue]

        settings.showArtwork = false
        settings.mpdPort = 7777
        settings.mpvSocketPath = "/tmp/custom-mpv.sock"
        settings.menuBarVisualizer = false
        settings.popoverControls = controls
        settings.hiddenPopoverControls = []
        settings.sourcePriority = priority
        settings.pausedMenuBarDisplay = .hide
        settings.timeDisplayMode = .remaining
        settings.menuBarFontName = "Menlo-Regular"
        settings.menuBarFontSize = 15
        settings.menuBarVisualizerStyle = .mirror
        settings.menuBarTintMode = .custom
        settings.menuBarCustomHex = "FF0000"
        settings.popoverMaterial = .solid
        settings.accentModeRaw = "custom"
        settings.accentHex = "00FF00"
        settings.playPauseHotKeyKeyCode = 0

        let reloaded = AppSettings(defaults: defaults)

        #expect(!reloaded.showArtwork)
        #expect(reloaded.mpdPort == 7777)
        #expect(reloaded.mpvSocketPath == "/tmp/custom-mpv.sock")
        #expect(!reloaded.menuBarVisualizer)
        #expect(reloaded.popoverControls == controls)
        #expect(reloaded.hiddenPopoverControls == [])
        #expect(reloaded.sourcePriority == priority)
        #expect(reloaded.pausedMenuBarDisplay == .hide)
        #expect(reloaded.timeDisplayMode == .remaining)
        #expect(reloaded.menuBarFontName == "Menlo-Regular")
        #expect(reloaded.menuBarFontSize == 15)
        #expect(reloaded.menuBarVisualizerStyle == .mirror)
        #expect(reloaded.menuBarTintMode == .custom)
        #expect(reloaded.menuBarCustomHex == "FF0000")
        #expect(reloaded.popoverMaterial == .solid)
        #expect(reloaded.accentModeRaw == "custom")
        #expect(reloaded.accentHex == "00FF00")
        #expect(reloaded.playPauseHotKeyKeyCode == 0)

        #expect(defaults.bool(forKey: "showArtwork") == false)
        #expect(defaults.string(forKey: "popoverControls") == "playPause,next,previous,stop,skipBack,skipForward,shuffle,toggleRepeat,queue")
        #expect(defaults.string(forKey: "menuBarVisualizerStyle") == "mirror")
        #expect(defaults.string(forKey: "menuBarTintMode") == "custom")
        #expect(defaults.string(forKey: "popoverMaterial") == "solid")
    }

    @Test func changesNotifyObserversAndPublishers() {
        let (defaults, suite) = makeDefaults("publish")
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        var willChanges = 0
        var observedArtwork: [Bool] = []
        var observedPort: [Int] = []
        let willChangeCancellable = settings.objectWillChange.sink { willChanges += 1 }
        let artworkCancellable = settings.$showArtwork.sink { observedArtwork.append($0) }
        let portCancellable = settings.$mpdPort.sink { observedPort.append($0) }

        settings.showArtwork = false
        settings.showArtwork = true
        settings.mpdPort = 6601

        #expect(willChanges == 3)
        #expect(observedArtwork == [true, false, true])
        #expect(observedPort == [6600, 6601])
        withExtendedLifetime([willChangeCancellable, artworkCancellable, portCancellable]) {}
    }

    @Test func migratesLegacyKeysAndParsesFallbacks() {
        let (defaults, suite) = makeDefaults("migration")
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set(false, forKey: "showVisualizer")
        defaults.set("mirror", forKey: "visualizerStyle")
        defaults.set("custom", forKey: "visualizerTintMode")
        defaults.set("ABCDEF", forKey: "visualizerCustomHex")
        defaults.set("NoSuchFont", forKey: "menuBarFontFamily")
        defaults.set(5, forKey: "menuBarFontSize")

        let settings = AppSettings(defaults: defaults)
        #expect(!settings.menuBarVisualizer)
        #expect(!settings.popoverVisualizer)
        #expect(settings.menuBarVisualizerStyle == .mirror)
        #expect(settings.popoverVisualizerStyle == .mirror)
        #expect(settings.menuBarTintMode == .custom)
        #expect(settings.popoverTintMode == .custom)
        #expect(settings.menuBarCustomHex == "ABCDEF")
        #expect(settings.popoverCustomHex == "ABCDEF")
        #expect(settings.menuBarFontName == "NoSuchFont")
        #expect(settings.menuBarFontSize == 9)
        #expect(settings.playPauseHotKeyKeyCode == -1)

        defaults.set(true, forKey: "menuBarVisualizer")
        defaults.set("pulsar", forKey: "menuBarVisualizerStyle")
        defaults.set("aurora", forKey: "popoverVisualizerStyle")
        let overridden = AppSettings(defaults: defaults)
        #expect(overridden.menuBarVisualizer)
        #expect(overridden.menuBarVisualizerStyle == .spectrum)
        #expect(overridden.popoverVisualizerStyle == .aurora)
    }
}
