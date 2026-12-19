import AppKit
import Foundation
import ServiceManagement
import SwiftUI

@MainActor
final class AppSettings: ObservableObject {
    private enum Key {
        static let showArtwork = "showArtwork"
        static let showTitle = "showTitle"
        static let titleDetail = "titleDetail"
        static let showSongTitle = "showSongTitle"
        static let showArtist = "showArtist"
        static let showAlbum = "showAlbum"
        static let marquee = "marquee"
        static let showControls = "showControls"
        static let showVisualizer = "showVisualizer"
        static let showHoverTooltip = "showHoverTooltip"
        static let hoverShowSongTitle = "hoverShowSongTitle"
        static let hoverShowAlbum = "hoverShowAlbum"
        static let hoverShowArtist = "hoverShowArtist"
    static let menuBarVisualizer = "menuBarVisualizer"
    static let popoverVisualizer = "popoverVisualizer"
    static let popoverMarquee = "popoverMarquee"
        static let popoverControls = "popoverControls"
        static let hiddenPopoverControls = "hiddenPopoverControls"
        static let sourcePriority = "sourcePriority"
    static let sourcePriorityEnabled = "sourcePriorityEnabled"
        static let pausedMenuBarDisplay = "pausedMenuBarDisplay"
        static let autoHide = "autoHideWhenIdle"
        static let spotifyEnabled = "spotifyEnabled"
        static let musicEnabled = "musicEnabled"
        static let mpdEnabled = "mpdEnabled"
        static let mpdHost = "mpdHost"
        static let mpdPort = "mpdPort"
        static let mediaRemoteEnabled = "mediaRemoteEnabled"
        static let mpvEnabled = "mpvEnabled"
        static let mpvSocketPath = "mpvSocketPath"
        static let vlcEnabled = "vlcEnabled"
        static let vlcHost = "vlcHost"
        static let vlcPort = "vlcPort"
        static let jellyfinEnabled = "jellyfinEnabled"
        static let jellyfinBaseURL = "jellyfinBaseURL"
        static let plexampEnabled = "plexampEnabled"
        static let iinaEnabled = "iinaEnabled"
        static let iinaSocketPath = "iinaSocketPath"
        static let swinsianEnabled = "swinsianEnabled"
        static let kodiEnabled = "kodiEnabled"
        static let kodiHost = "kodiHost"
        static let kodiPort = "kodiPort"
        static let kodiUsername = "kodiUsername"
        static let jriverEnabled = "jriverEnabled"
        static let jriverHost = "jriverHost"
        static let jriverPort = "jriverPort"
        static let jriverUsername = "jriverUsername"
        static let foobarEnabled = "foobarEnabled"
        static let foobarHost = "foobarHost"
        static let foobarPort = "foobarPort"
        static let lyrionEnabled = "lyrionEnabled"
        static let lyrionHost = "lyrionHost"
        static let lyrionPort = "lyrionPort"
        static let embyEnabled = "embyEnabled"
        static let embyBaseURL = "embyBaseURL"
        static let spotifyAppPath = "spotifyAppPath"
        static let preferredSource = "preferredSource"
        static let popoverMaterial = "popoverMaterial"
        static let adaptiveTint = "adaptiveTint"
        // Legacy shared keys, migrated to the per-surface keys below in init.
        static let visualizerStyle = "visualizerStyle"
        static let visualizerTintMode = "visualizerTintMode"
        static let visualizerCustomHex = "visualizerCustomHex"
        static let menuBarVisualizerStyle = "menuBarVisualizerStyle"
        static let popoverVisualizerStyle = "popoverVisualizerStyle"
        static let seekBarStyle = "seekBarStyle"
        static let menuBarTintMode = "menuBarTintMode"
        static let popoverTintMode = "popoverTintMode"
        static let menuBarCustomHex = "menuBarCustomHex"
        static let popoverCustomHex = "popoverCustomHex"
        static let accentMode = "accentMode"
        static let accentHex = "accentHex"
        static let showMenuBarItem = "showMenuBarItem"
        static let launchAtLogin = "launchAtLogin"
        static let hotKeyKeyCode = "popoverHotKeyKeyCode"
        static let hotKeyModifiers = "popoverHotKeyModifiers"
        static let hotKeyDisplay = "popoverHotKeyDisplay"
        static let playPauseHotKeyKeyCode = "playPauseHotKeyKeyCode"
        static let playPauseHotKeyModifiers = "playPauseHotKeyModifiers"
        static let playPauseHotKeyDisplay = "playPauseHotKeyDisplay"
        static let nextHotKeyKeyCode = "nextHotKeyKeyCode"
        static let nextHotKeyModifiers = "nextHotKeyModifiers"
        static let nextHotKeyDisplay = "nextHotKeyDisplay"
        static let previousHotKeyKeyCode = "previousHotKeyKeyCode"
        static let previousHotKeyModifiers = "previousHotKeyModifiers"
        static let previousHotKeyDisplay = "previousHotKeyDisplay"
        static let titleWidth = "titleWidth"
        static let menuBarFontFamily = "menuBarFontFamily"
        static let menuBarFontName = "menuBarFontName"
        static let menuBarFontSize = "menuBarFontSize"
        static let timeDisplayMode = "timeDisplayMode"
        static let statusClickAction = "statusClickAction"
        static let scrollWheelVolume = "scrollWheelVolume"
        static let notificationsEnabled = "notificationsEnabled"
    }

    private let defaults = UserDefaults.standard

    @Published var showArtwork: Bool { didSet { defaults.set(showArtwork, forKey: Key.showArtwork) } }
    @Published var showTitle: Bool { didSet { defaults.set(showTitle, forKey: Key.showTitle) } }
    @Published var titleDetail: TitleDetail { didSet { defaults.set(titleDetail.rawValue, forKey: Key.titleDetail) } }
    @Published var showSongTitle: Bool { didSet { defaults.set(showSongTitle, forKey: Key.showSongTitle) } }
    @Published var showArtist: Bool { didSet { defaults.set(showArtist, forKey: Key.showArtist) } }
    @Published var showAlbum: Bool { didSet { defaults.set(showAlbum, forKey: Key.showAlbum) } }
    @Published var showHoverTooltip: Bool { didSet { defaults.set(showHoverTooltip, forKey: Key.showHoverTooltip) } }
    @Published var hoverShowSongTitle: Bool { didSet { defaults.set(hoverShowSongTitle, forKey: Key.hoverShowSongTitle) } }
    @Published var hoverShowAlbum: Bool { didSet { defaults.set(hoverShowAlbum, forKey: Key.hoverShowAlbum) } }
    @Published var hoverShowArtist: Bool { didSet { defaults.set(hoverShowArtist, forKey: Key.hoverShowArtist) } }
    @Published var marquee: Bool { didSet { defaults.set(marquee, forKey: Key.marquee) } }
    @Published var showControls: Bool { didSet { defaults.set(showControls, forKey: Key.showControls) } }
    @Published var showVisualizer: Bool { didSet { defaults.set(showVisualizer, forKey: Key.showVisualizer) } }
    @Published var menuBarVisualizer: Bool { didSet { defaults.set(menuBarVisualizer, forKey: Key.menuBarVisualizer) } }
    @Published var popoverVisualizer: Bool { didSet { defaults.set(popoverVisualizer, forKey: Key.popoverVisualizer) } }
    @Published var popoverMarquee: Bool { didSet { defaults.set(popoverMarquee, forKey: Key.popoverMarquee) } }
    @Published var popoverControls: [TransportControl] { didSet { defaults.set(popoverControls.map(\.rawValue).joined(separator: ","), forKey: Key.popoverControls) } }
    @Published var hiddenPopoverControls: [TransportControl] { didSet { defaults.set(hiddenPopoverControls.map(\.rawValue).joined(separator: ","), forKey: Key.hiddenPopoverControls) } }
    @Published var sourcePriority: [SourceID] { didSet { defaults.set(sourcePriority.map(\.rawValue).joined(separator: ","), forKey: Key.sourcePriority) } }
    @Published var sourcePriorityEnabled: Bool { didSet { defaults.set(sourcePriorityEnabled, forKey: Key.sourcePriorityEnabled) } }
    @Published var pausedMenuBarDisplay: PausedMenuBarDisplay { didSet { defaults.set(pausedMenuBarDisplay.rawValue, forKey: Key.pausedMenuBarDisplay) } }
    @Published var titleWidth: Int { didSet { defaults.set(titleWidth, forKey: Key.titleWidth) } }
    @Published var menuBarFontName: String { didSet { defaults.set(menuBarFontName, forKey: Key.menuBarFontName) } }
    @Published var menuBarFontSize: Int { didSet { defaults.set(menuBarFontSize, forKey: Key.menuBarFontSize) } }
    @Published var timeDisplayMode: TimeDisplayMode { didSet { defaults.set(timeDisplayMode.rawValue, forKey: Key.timeDisplayMode) } }
    @Published var statusClickAction: StatusClickAction { didSet { defaults.set(statusClickAction.rawValue, forKey: Key.statusClickAction) } }
    @Published var scrollWheelVolume: Bool { didSet { defaults.set(scrollWheelVolume, forKey: Key.scrollWheelVolume) } }
    @Published var notificationsEnabled: Bool { didSet { defaults.set(notificationsEnabled, forKey: Key.notificationsEnabled) } }
    /// Transient: user tapped the time labels in toggle mode.
    @Published var timeDisplayFlipped = false
    @Published var popoverQueuePage = false
    @Published var autoHide: Bool { didSet { defaults.set(autoHide, forKey: Key.autoHide) } }
    @Published var showMenuBarItem: Bool { didSet { defaults.set(showMenuBarItem, forKey: Key.showMenuBarItem) } }
    private var suppressLaunchApply = false
    @Published var launchAtLoginError: String?
    @Published var hotKeyError: String?
    @Published var transportHotKeyError: String?
    @Published var launchAtLogin: Bool {
        didSet {
            defaults.set(launchAtLogin, forKey: Key.launchAtLogin)
            guard !suppressLaunchApply else { return }
            if Self.applyLaunchAtLogin(launchAtLogin) {
                launchAtLoginError = nil
                return
            }
            let status = SMAppService.mainApp.status
            let actual = status == .enabled || status == .requiresApproval
            suppressLaunchApply = true
            launchAtLogin = actual
            suppressLaunchApply = false
            defaults.set(actual, forKey: Key.launchAtLogin)
            launchAtLoginError = "Launch at login could not be updated. Check System Settings > General > Login Items."
        }
    }
    @Published var hotKeyKeyCode: Int { didSet { defaults.set(hotKeyKeyCode, forKey: Key.hotKeyKeyCode) } }
    @Published var hotKeyModifiers: Int { didSet { defaults.set(hotKeyModifiers, forKey: Key.hotKeyModifiers) } }
    @Published var hotKeyDisplay: String { didSet { defaults.set(hotKeyDisplay, forKey: Key.hotKeyDisplay) } }
    @Published var playPauseHotKeyKeyCode: Int { didSet { defaults.set(playPauseHotKeyKeyCode, forKey: Key.playPauseHotKeyKeyCode) } }
    @Published var playPauseHotKeyModifiers: Int { didSet { defaults.set(playPauseHotKeyModifiers, forKey: Key.playPauseHotKeyModifiers) } }
    @Published var playPauseHotKeyDisplay: String { didSet { defaults.set(playPauseHotKeyDisplay, forKey: Key.playPauseHotKeyDisplay) } }
    @Published var nextHotKeyKeyCode: Int { didSet { defaults.set(nextHotKeyKeyCode, forKey: Key.nextHotKeyKeyCode) } }
    @Published var nextHotKeyModifiers: Int { didSet { defaults.set(nextHotKeyModifiers, forKey: Key.nextHotKeyModifiers) } }
    @Published var nextHotKeyDisplay: String { didSet { defaults.set(nextHotKeyDisplay, forKey: Key.nextHotKeyDisplay) } }
    @Published var previousHotKeyKeyCode: Int { didSet { defaults.set(previousHotKeyKeyCode, forKey: Key.previousHotKeyKeyCode) } }
    @Published var previousHotKeyModifiers: Int { didSet { defaults.set(previousHotKeyModifiers, forKey: Key.previousHotKeyModifiers) } }
    @Published var previousHotKeyDisplay: String { didSet { defaults.set(previousHotKeyDisplay, forKey: Key.previousHotKeyDisplay) } }

    /// Launch at login goes through SMAppService; a failure (for example
    /// while running an unbundled debug build) leaves the toggle draft
    /// state untouched in defaults but does not crash the app.
    static func applyLaunchAtLogin(_ enabled: Bool) -> Bool {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return true
        } catch {
            NSLog("MenuBarPlayer: launch at login update failed: \(error.localizedDescription)")
            return false
        }
    }

    func refreshLaunchAtLogin() {
        let status = SMAppService.mainApp.status
        suppressLaunchApply = true
        launchAtLogin = status == .enabled || status == .requiresApproval
        suppressLaunchApply = false
    }
    @Published var spotifyEnabled: Bool { didSet { defaults.set(spotifyEnabled, forKey: Key.spotifyEnabled) } }
    @Published var musicEnabled: Bool { didSet { defaults.set(musicEnabled, forKey: Key.musicEnabled) } }
    @Published var mpdEnabled: Bool { didSet { defaults.set(mpdEnabled, forKey: Key.mpdEnabled) } }
    @Published var mpdHost: String { didSet { defaults.set(mpdHost, forKey: Key.mpdHost) } }
    @Published var mpdPort: Int { didSet { defaults.set(mpdPort, forKey: Key.mpdPort) } }
    @Published var mediaRemoteEnabled: Bool { didSet { defaults.set(mediaRemoteEnabled, forKey: Key.mediaRemoteEnabled) } }
    @Published var mpvEnabled: Bool { didSet { defaults.set(mpvEnabled, forKey: Key.mpvEnabled) } }
    @Published var mpvSocketPath: String { didSet { defaults.set(mpvSocketPath, forKey: Key.mpvSocketPath) } }
    @Published var vlcEnabled: Bool { didSet { defaults.set(vlcEnabled, forKey: Key.vlcEnabled) } }
    @Published var vlcHost: String { didSet { defaults.set(vlcHost, forKey: Key.vlcHost) } }
    @Published var vlcPort: Int { didSet { defaults.set(vlcPort, forKey: Key.vlcPort) } }
    @Published var jellyfinEnabled: Bool { didSet { defaults.set(jellyfinEnabled, forKey: Key.jellyfinEnabled) } }
    @Published var jellyfinBaseURL: String { didSet { defaults.set(jellyfinBaseURL, forKey: Key.jellyfinBaseURL) } }
    @Published var plexampEnabled: Bool { didSet { defaults.set(plexampEnabled, forKey: Key.plexampEnabled) } }
    @Published var iinaEnabled: Bool { didSet { defaults.set(iinaEnabled, forKey: Key.iinaEnabled) } }
    @Published var iinaSocketPath: String { didSet { defaults.set(iinaSocketPath, forKey: Key.iinaSocketPath) } }
    @Published var swinsianEnabled: Bool { didSet { defaults.set(swinsianEnabled, forKey: Key.swinsianEnabled) } }
    @Published var kodiEnabled: Bool { didSet { defaults.set(kodiEnabled, forKey: Key.kodiEnabled) } }
    @Published var kodiHost: String { didSet { defaults.set(kodiHost, forKey: Key.kodiHost) } }
    @Published var kodiPort: Int { didSet { defaults.set(kodiPort, forKey: Key.kodiPort) } }
    @Published var kodiUsername: String { didSet { defaults.set(kodiUsername, forKey: Key.kodiUsername) } }
    @Published var jriverEnabled: Bool { didSet { defaults.set(jriverEnabled, forKey: Key.jriverEnabled) } }
    @Published var jriverHost: String { didSet { defaults.set(jriverHost, forKey: Key.jriverHost) } }
    @Published var jriverPort: Int { didSet { defaults.set(jriverPort, forKey: Key.jriverPort) } }
    @Published var jriverUsername: String { didSet { defaults.set(jriverUsername, forKey: Key.jriverUsername) } }
    @Published var foobarEnabled: Bool { didSet { defaults.set(foobarEnabled, forKey: Key.foobarEnabled) } }
    @Published var foobarHost: String { didSet { defaults.set(foobarHost, forKey: Key.foobarHost) } }
    @Published var foobarPort: Int { didSet { defaults.set(foobarPort, forKey: Key.foobarPort) } }
    @Published var lyrionEnabled: Bool { didSet { defaults.set(lyrionEnabled, forKey: Key.lyrionEnabled) } }
    @Published var lyrionHost: String { didSet { defaults.set(lyrionHost, forKey: Key.lyrionHost) } }
    @Published var lyrionPort: Int { didSet { defaults.set(lyrionPort, forKey: Key.lyrionPort) } }
    @Published var embyEnabled: Bool { didSet { defaults.set(embyEnabled, forKey: Key.embyEnabled) } }
    @Published var embyBaseURL: String { didSet { defaults.set(embyBaseURL, forKey: Key.embyBaseURL) } }
    @Published var spotifyAppPath: String { didSet { defaults.set(spotifyAppPath, forKey: Key.spotifyAppPath) } }
    @Published var preferredSourceRaw: String { didSet { defaults.set(preferredSourceRaw, forKey: Key.preferredSource) } }
    @Published var popoverMaterial: PopoverMaterial { didSet { defaults.set(popoverMaterial.rawValue, forKey: Key.popoverMaterial) } }
    @Published var adaptiveTint: Bool { didSet { defaults.set(adaptiveTint, forKey: Key.adaptiveTint) } }
    @Published var menuBarVisualizerStyle: VisualizerStyle { didSet { defaults.set(menuBarVisualizerStyle.rawValue, forKey: Key.menuBarVisualizerStyle) } }
    @Published var popoverVisualizerStyle: VisualizerStyle { didSet { defaults.set(popoverVisualizerStyle.rawValue, forKey: Key.popoverVisualizerStyle) } }
    @Published var seekBarStyle: SeekBarStyle { didSet { defaults.set(seekBarStyle.rawValue, forKey: Key.seekBarStyle) } }
    @Published var menuBarTintMode: VisualizerTintMode { didSet { defaults.set(menuBarTintMode.rawValue, forKey: Key.menuBarTintMode) } }
    @Published var popoverTintMode: VisualizerTintMode { didSet { defaults.set(popoverTintMode.rawValue, forKey: Key.popoverTintMode) } }
    @Published var menuBarCustomHex: String { didSet { defaults.set(menuBarCustomHex, forKey: Key.menuBarCustomHex) } }
    @Published var popoverCustomHex: String { didSet { defaults.set(popoverCustomHex, forKey: Key.popoverCustomHex) } }
    /// Transient: dominant cover color for artwork-tinted visualizers, fed by AppDelegate.
    @Published var artworkTint: Color?

    var preferredSourceID: SourceID? { SourceID(rawValue: preferredSourceRaw) }

    var accentColor: Color {
        switch accentModeRaw {
        case "custom": return Self.color(fromHex: accentHex)
        case "artwork": return artworkTint ?? Color(nsColor: .controlAccentColor)
        default: return Color(nsColor: .controlAccentColor)
        }
    }

    /// Resolved visualizer color for the white-based styles (Spectrum,
    /// Mirror, Wave). Retro ignores this and keeps its segment colors.
    func tintColor(mode: VisualizerTintMode, customHex: String) -> Color {
        switch mode {
        case .primary: return .primary
        case .artwork: return artworkTint ?? .primary
        case .accent: return accentColor
        case .custom: return Self.color(fromHex: customHex)
        }
    }

    var menuBarTintColor: Color { tintColor(mode: menuBarTintMode, customHex: menuBarCustomHex) }

    var menuBarFont: Font {
        let size = CGFloat(menuBarFontSize)
        if menuBarFontName == "System" { return .system(size: size) }
        return .custom(menuBarFontName, size: size)
    }
    var popoverTintColor: Color { tintColor(mode: popoverTintMode, customHex: popoverCustomHex) }

    static func parseControls(_ raw: String?, appendMissing: Bool = false) -> [TransportControl]? {
        guard let raw else { return nil }
        if raw.isEmpty { return appendMissing ? TransportControl.allCases : [] }
        let parsed = raw.split(separator: ",").compactMap { TransportControl(rawValue: String($0)) }
        guard !parsed.isEmpty else { return nil }
        var result = parsed
        if appendMissing {
            for control in TransportControl.allCases where !result.contains(control) {
                result.append(control)
            }
        }
        return result
    }

    static func parsePriority(_ raw: String?) -> [SourceID] {
        let fallback = SourceID.defaultPriority
        guard let raw, !raw.isEmpty else { return fallback }
        var parsed = raw.split(separator: ",").compactMap { SourceID(rawValue: String($0)) }
        for id in fallback where !parsed.contains(id) { parsed.append(id) }
        return parsed.isEmpty ? fallback : parsed
    }

    nonisolated static func baseColor(fromHex hex: String) -> NSColor? {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var value: UInt64 = 0
        guard cleaned.count == 6, Scanner(string: cleaned).scanHexInt64(&value) else { return nil }
        return NSColor(srgbRed: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255, alpha: 1)
    }

    nonisolated static func color(fromHex hex: String) -> Color {
        guard let base = baseColor(fromHex: hex) else { return .primary }
        // One stored hex cannot suit both appearances; adapt lightness per
        // appearance while keeping the picked color as the base.
        return Color(nsColor: NSColor(name: nil, dynamicProvider: { appearance in
            if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
                return base.blended(withFraction: 0.18, of: .white) ?? base
            }
            return base.blended(withFraction: 0.12, of: .black) ?? base
        }))
    }

    /// Raw stored color for pickers; avoids the appearance-blended getter
    /// feeding a modified color back into the hex setter.
    nonisolated static func pickerColor(fromHex hex: String) -> Color {
        guard let base = baseColor(fromHex: hex) else { return .primary }
        return Color(nsColor: base)
    }

    nonisolated static func hexString(_ color: Color) -> String {
        guard let c = NSColor(color).usingColorSpace(.sRGB) else { return "0A84FF" }
        return String(format: "%02X%02X%02X", Int(round(c.redComponent * 255)), Int(round(c.greenComponent * 255)), Int(round(c.blueComponent * 255)))
    }

    init() {
        defaults.register(defaults: [
            Key.showArtwork: true,
            Key.showTitle: true,
            Key.titleDetail: TitleDetail.titleAndArtist.rawValue,
            Key.showSongTitle: true,
            Key.showArtist: true,
            Key.showAlbum: false,
            Key.showHoverTooltip: true,
            Key.hoverShowSongTitle: true,
            Key.hoverShowAlbum: true,
            Key.hoverShowArtist: true,
            Key.marquee: false,
            Key.showControls: false,
            Key.popoverMarquee: false,
            Key.titleWidth: 170,
            Key.menuBarFontFamily: "System",
            Key.menuBarFontSize: 13,
            Key.timeDisplayMode: TimeDisplayMode.elapsed.rawValue,
            Key.statusClickAction: StatusClickAction.popover.rawValue,
            Key.scrollWheelVolume: true,
            Key.sourcePriorityEnabled: false,
            Key.pausedMenuBarDisplay: PausedMenuBarDisplay.normal.rawValue,
            Key.notificationsEnabled: false,
            Key.autoHide: false,
            Key.spotifyEnabled: true,
            Key.musicEnabled: true,
            Key.mpdEnabled: false,
            Key.mpdHost: "127.0.0.1",
            Key.mpdPort: 6600,
            Key.mediaRemoteEnabled: true,
            Key.mpvEnabled: false,
            Key.mpvSocketPath: "/tmp/mpv-socket",
            Key.vlcEnabled: false,
            Key.vlcHost: "127.0.0.1",
            Key.vlcPort: 8080,
            Key.jellyfinEnabled: false,
            Key.jellyfinBaseURL: "http://127.0.0.1:8096",
            Key.plexampEnabled: false,
            Key.iinaEnabled: false,
            Key.iinaSocketPath: "/tmp/iina.sock",
            Key.swinsianEnabled: false,
            Key.kodiEnabled: false,
            Key.kodiHost: "127.0.0.1",
            Key.kodiPort: 8080,
            Key.kodiUsername: "kodi",
            Key.jriverEnabled: false,
            Key.jriverHost: "127.0.0.1",
            Key.jriverPort: 52199,
            Key.jriverUsername: "",
            Key.foobarEnabled: false,
            Key.foobarHost: "127.0.0.1",
            Key.foobarPort: 8880,
            Key.lyrionEnabled: false,
            Key.lyrionHost: "127.0.0.1",
            Key.lyrionPort: 9000,
            Key.embyEnabled: false,
            Key.embyBaseURL: "http://127.0.0.1:8096/emby",
            Key.seekBarStyle: SeekBarStyle.flat.rawValue,
            Key.spotifyAppPath: "",
            Key.preferredSource: "",
            Key.popoverMaterial: PopoverMaterial.glass.rawValue,
            Key.adaptiveTint: true,
            Key.accentMode: "system",
            Key.accentHex: "0A84FF",
            Key.showMenuBarItem: true,
            Key.launchAtLogin: false,
            Key.hotKeyKeyCode: 49,
            Key.hotKeyModifiers: Int(NSEvent.ModifierFlags.control.rawValue | NSEvent.ModifierFlags.option.rawValue | NSEvent.ModifierFlags.command.rawValue),
            Key.hotKeyDisplay: "⌃⌥⌘Space",
        ])

        showArtwork = defaults.bool(forKey: Key.showArtwork)
        showTitle = defaults.bool(forKey: Key.showTitle)
        let storedDetail = TitleDetail(rawValue: defaults.string(forKey: Key.titleDetail) ?? "") ?? .titleAndArtist
        titleDetail = storedDetail
        if defaults.object(forKey: Key.showSongTitle) == nil, defaults.object(forKey: Key.showArtist) == nil {
            showSongTitle = storedDetail != .artistOnly
            showArtist = storedDetail != .titleOnly
        } else {
            showSongTitle = defaults.bool(forKey: Key.showSongTitle)
            showArtist = defaults.bool(forKey: Key.showArtist)
        }
        showAlbum = defaults.bool(forKey: Key.showAlbum)
        showHoverTooltip = defaults.bool(forKey: Key.showHoverTooltip)
        hoverShowSongTitle = defaults.bool(forKey: Key.hoverShowSongTitle)
        hoverShowAlbum = defaults.bool(forKey: Key.hoverShowAlbum)
        hoverShowArtist = defaults.bool(forKey: Key.hoverShowArtist)
        marquee = defaults.bool(forKey: Key.marquee)
        showControls = defaults.bool(forKey: Key.showControls)
        showVisualizer = defaults.bool(forKey: Key.showVisualizer)
        // Per-surface keys are deliberately not registered above, so a
        // missing key means the user never stored it: fall back to the
        // legacy shared toggle, then to on for fresh installs.
        if defaults.object(forKey: Key.menuBarVisualizer) != nil {
            menuBarVisualizer = defaults.bool(forKey: Key.menuBarVisualizer)
        } else if defaults.object(forKey: Key.showVisualizer) != nil {
            menuBarVisualizer = defaults.bool(forKey: Key.showVisualizer)
        } else {
            menuBarVisualizer = true
        }
        if defaults.object(forKey: Key.popoverVisualizer) != nil {
            popoverVisualizer = defaults.bool(forKey: Key.popoverVisualizer)
        } else if defaults.object(forKey: Key.showVisualizer) != nil {
            popoverVisualizer = defaults.bool(forKey: Key.showVisualizer)
        } else {
            popoverVisualizer = true
        }
        popoverMarquee = defaults.bool(forKey: Key.popoverMarquee)
        popoverControls = Self.parseControls(defaults.string(forKey: Key.popoverControls), appendMissing: true) ?? TransportControl.allCases
        hiddenPopoverControls = Self.parseControls(defaults.string(forKey: Key.hiddenPopoverControls)) ?? [.skipBack, .skipForward, .stop]
        sourcePriority = Self.parsePriority(defaults.string(forKey: Key.sourcePriority))
        sourcePriorityEnabled = defaults.bool(forKey: Key.sourcePriorityEnabled)
        pausedMenuBarDisplay = PausedMenuBarDisplay(rawValue: defaults.string(forKey: Key.pausedMenuBarDisplay) ?? "") ?? .normal
        titleWidth = defaults.integer(forKey: Key.titleWidth)
        if let storedFontName = defaults.string(forKey: Key.menuBarFontName), !storedFontName.isEmpty {
            menuBarFontName = storedFontName
        } else {
            let legacy = defaults.string(forKey: Key.menuBarFontFamily) ?? "System"
            if legacy == "System" || legacy.isEmpty {
                menuBarFontName = "System"
            } else {
                menuBarFontName = NSFont(name: legacy, size: 13)?.fontName ?? legacy
            }
        }
        let storedMenuBarFontSize = defaults.integer(forKey: Key.menuBarFontSize)
        menuBarFontSize = storedMenuBarFontSize == 0 ? 13 : min(18, max(9, storedMenuBarFontSize))
        timeDisplayMode = TimeDisplayMode(rawValue: defaults.string(forKey: Key.timeDisplayMode) ?? "") ?? .elapsed
        statusClickAction = StatusClickAction(rawValue: defaults.string(forKey: Key.statusClickAction) ?? "") ?? .popover
        scrollWheelVolume = defaults.object(forKey: Key.scrollWheelVolume) == nil ? true : defaults.bool(forKey: Key.scrollWheelVolume)
        notificationsEnabled = defaults.bool(forKey: Key.notificationsEnabled)
        autoHide = defaults.bool(forKey: Key.autoHide)
        spotifyEnabled = defaults.bool(forKey: Key.spotifyEnabled)
        musicEnabled = defaults.bool(forKey: Key.musicEnabled)
        mpdEnabled = defaults.bool(forKey: Key.mpdEnabled)
        mpdHost = defaults.string(forKey: Key.mpdHost) ?? "127.0.0.1"
        mpdPort = defaults.integer(forKey: Key.mpdPort)
        mediaRemoteEnabled = defaults.bool(forKey: Key.mediaRemoteEnabled)
        mpvEnabled = defaults.bool(forKey: Key.mpvEnabled)
        mpvSocketPath = defaults.string(forKey: Key.mpvSocketPath) ?? "/tmp/mpv-socket"
        vlcEnabled = defaults.bool(forKey: Key.vlcEnabled)
        vlcHost = defaults.string(forKey: Key.vlcHost) ?? "127.0.0.1"
        vlcPort = defaults.integer(forKey: Key.vlcPort)
        jellyfinEnabled = defaults.bool(forKey: Key.jellyfinEnabled)
        jellyfinBaseURL = defaults.string(forKey: Key.jellyfinBaseURL) ?? "http://127.0.0.1:8096"
        plexampEnabled = defaults.bool(forKey: Key.plexampEnabled)
        iinaEnabled = defaults.bool(forKey: Key.iinaEnabled)
        iinaSocketPath = defaults.string(forKey: Key.iinaSocketPath) ?? "/tmp/iina.sock"
        swinsianEnabled = defaults.bool(forKey: Key.swinsianEnabled)
        kodiEnabled = defaults.bool(forKey: Key.kodiEnabled)
        kodiHost = defaults.string(forKey: Key.kodiHost) ?? "127.0.0.1"
        kodiPort = defaults.integer(forKey: Key.kodiPort)
        kodiUsername = defaults.string(forKey: Key.kodiUsername) ?? "kodi"
        jriverEnabled = defaults.bool(forKey: Key.jriverEnabled)
        jriverHost = defaults.string(forKey: Key.jriverHost) ?? "127.0.0.1"
        jriverPort = defaults.integer(forKey: Key.jriverPort)
        jriverUsername = defaults.string(forKey: Key.jriverUsername) ?? ""
        foobarEnabled = defaults.bool(forKey: Key.foobarEnabled)
        foobarHost = defaults.string(forKey: Key.foobarHost) ?? "127.0.0.1"
        foobarPort = defaults.integer(forKey: Key.foobarPort)
        lyrionEnabled = defaults.bool(forKey: Key.lyrionEnabled)
        lyrionHost = defaults.string(forKey: Key.lyrionHost) ?? "127.0.0.1"
        lyrionPort = defaults.integer(forKey: Key.lyrionPort)
        embyEnabled = defaults.bool(forKey: Key.embyEnabled)
        embyBaseURL = defaults.string(forKey: Key.embyBaseURL) ?? "http://127.0.0.1:8096/emby"
        spotifyAppPath = defaults.string(forKey: Key.spotifyAppPath) ?? ""
        preferredSourceRaw = defaults.string(forKey: Key.preferredSource) ?? ""
        popoverMaterial = PopoverMaterial(rawValue: defaults.string(forKey: Key.popoverMaterial) ?? "") ?? .glass
        adaptiveTint = defaults.bool(forKey: Key.adaptiveTint)
        // Per-surface visualizer settings; fall back to the legacy shared
        // keys so existing choices carry over. New keys intentionally not
        // in register(defaults:) so the legacy fallback can see absence.
        let parseStyle: (String?) -> VisualizerStyle = { raw in
            let parsed = raw.flatMap(VisualizerStyle.init) ?? .spectrum
            return parsed == .pulsar ? .spectrum : parsed
        }
        menuBarVisualizerStyle = parseStyle(defaults.string(forKey: Key.menuBarVisualizerStyle) ?? defaults.string(forKey: Key.visualizerStyle))
        popoverVisualizerStyle = parseStyle(defaults.string(forKey: Key.popoverVisualizerStyle) ?? defaults.string(forKey: Key.visualizerStyle))
        seekBarStyle = SeekBarStyle(rawValue: defaults.string(forKey: Key.seekBarStyle) ?? "") ?? .flat
        menuBarTintMode = VisualizerTintMode(rawValue: defaults.string(forKey: Key.menuBarTintMode) ?? defaults.string(forKey: Key.visualizerTintMode) ?? "") ?? .primary
        popoverTintMode = VisualizerTintMode(rawValue: defaults.string(forKey: Key.popoverTintMode) ?? defaults.string(forKey: Key.visualizerTintMode) ?? "") ?? .primary
        menuBarCustomHex = defaults.string(forKey: Key.menuBarCustomHex) ?? defaults.string(forKey: Key.visualizerCustomHex) ?? "FFFFFF"
        popoverCustomHex = defaults.string(forKey: Key.popoverCustomHex) ?? defaults.string(forKey: Key.visualizerCustomHex) ?? "FFFFFF"
        showMenuBarItem = defaults.object(forKey: Key.showMenuBarItem) == nil
            ? true
            : defaults.bool(forKey: Key.showMenuBarItem)
        // Reflect the real login-item state, not our last toggle: the user
        // can change it in System Settings behind our back.
        launchAtLogin = SMAppService.mainApp.status == .enabled || SMAppService.mainApp.status == .requiresApproval
        hotKeyKeyCode = defaults.integer(forKey: Key.hotKeyKeyCode)
        hotKeyModifiers = defaults.integer(forKey: Key.hotKeyModifiers)
        hotKeyDisplay = defaults.string(forKey: Key.hotKeyDisplay) ?? ""
        playPauseHotKeyKeyCode = defaults.object(forKey: Key.playPauseHotKeyKeyCode) == nil ? -1 : defaults.integer(forKey: Key.playPauseHotKeyKeyCode)
        playPauseHotKeyModifiers = defaults.integer(forKey: Key.playPauseHotKeyModifiers)
        playPauseHotKeyDisplay = defaults.string(forKey: Key.playPauseHotKeyDisplay) ?? ""
        nextHotKeyKeyCode = defaults.object(forKey: Key.nextHotKeyKeyCode) == nil ? -1 : defaults.integer(forKey: Key.nextHotKeyKeyCode)
        nextHotKeyModifiers = defaults.integer(forKey: Key.nextHotKeyModifiers)
        nextHotKeyDisplay = defaults.string(forKey: Key.nextHotKeyDisplay) ?? ""
        previousHotKeyKeyCode = defaults.object(forKey: Key.previousHotKeyKeyCode) == nil ? -1 : defaults.integer(forKey: Key.previousHotKeyKeyCode)
        previousHotKeyModifiers = defaults.integer(forKey: Key.previousHotKeyModifiers)
        previousHotKeyDisplay = defaults.string(forKey: Key.previousHotKeyDisplay) ?? ""
        accentModeRaw = defaults.string(forKey: Key.accentMode) ?? "system"
        accentHex = defaults.string(forKey: Key.accentHex) ?? "0A84FF"
    }
    @Published var accentModeRaw: String { didSet { defaults.set(accentModeRaw, forKey: Key.accentMode) } }
    @Published var accentHex: String { didSet { defaults.set(accentHex, forKey: Key.accentHex) } }

    func isSourceEnabled(_ id: SourceID) -> Bool {
        switch id {
        case .mediaRemote: mediaRemoteEnabled
        case .spotify: spotifyEnabled
        case .appleMusic: musicEnabled
        case .mpd: mpdEnabled
        case .mpv: mpvEnabled
        case .vlc: vlcEnabled
        case .jellyfin: jellyfinEnabled
        case .plexamp: plexampEnabled
        case .iina: iinaEnabled
        case .swinsian: swinsianEnabled
        case .kodi: kodiEnabled
        case .jriver: jriverEnabled
        case .foobar: foobarEnabled
        case .lyrion: lyrionEnabled
        case .emby: embyEnabled
        }
    }
}
