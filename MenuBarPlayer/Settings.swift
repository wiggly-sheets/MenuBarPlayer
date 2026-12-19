import AppKit
import Combine
import Foundation
import ServiceManagement
import SwiftUI

@MainActor
protocol UserDefaultsContainer: AnyObject {
    var defaults: UserDefaults { get }
}

/// Persists a value in UserDefaults and publishes changes like @Published.
@MainActor
@propertyWrapper
struct UserDefault<Value> {
    private final class PublisherBox {
        var subject: CurrentValueSubject<Value, Never>?
    }

    private let key: String
    private let read: (UserDefaults, String) -> Value
    private let write: (UserDefaults, String, Value) -> Void
    private let box = PublisherBox()

    init(_ key: String, default defaultValue: Bool) where Value == Bool {
        self.init(key, default: defaultValue, read: { d, k in d.object(forKey: k) == nil ? nil : d.bool(forKey: k) }, write: { d, k, v in d.set(v, forKey: k) })
    }

    init(_ key: String, default defaultValue: Int) where Value == Int {
        self.init(key, default: defaultValue, read: { d, k in d.object(forKey: k) == nil ? nil : d.integer(forKey: k) }, write: { d, k, v in d.set(v, forKey: k) })
    }

    init(_ key: String, default defaultValue: String) where Value == String {
        self.init(key, default: defaultValue, read: { d, k in d.string(forKey: k) }, write: { d, k, v in d.set(v, forKey: k) })
    }

    init(_ key: String, default defaultValue: Value) where Value: RawRepresentable, Value.RawValue == String {
        self.init(key, default: defaultValue, read: { d, k in Value(rawValue: d.string(forKey: k) ?? "") }, write: { d, k, v in d.set(v.rawValue, forKey: k) })
    }

    init(_ key: String, default defaultValue: Value, read: @escaping (UserDefaults, String) -> Value?, write: @escaping (UserDefaults, String, Value) -> Void) {
        self.init(key, read: { d, k in read(d, k) ?? defaultValue }, write: write)
    }

    private init(_ key: String, read: @escaping (UserDefaults, String) -> Value, write: @escaping (UserDefaults, String, Value) -> Void) {
        self.key = key
        self.read = read
        self.write = write
    }

    var wrappedValue: Value { get { fatalError() } set { fatalError() } }
    var projectedValue: AnyPublisher<Value, Never> { fatalError() }

    static subscript<Enclosing: ObservableObject & UserDefaultsContainer>(
        _enclosingInstance instance: Enclosing,
        wrapped wrappedKeyPath: ReferenceWritableKeyPath<Enclosing, Value>,
        storage storageKeyPath: ReferenceWritableKeyPath<Enclosing, UserDefault<Value>>
    ) -> Value where Enclosing.ObjectWillChangePublisher == ObservableObjectPublisher {
        get {
            let wrapper = instance[keyPath: storageKeyPath]
            return wrapper.read(instance.defaults, wrapper.key)
        }
        set {
            let wrapper = instance[keyPath: storageKeyPath]
            instance.objectWillChange.send()
            wrapper.write(instance.defaults, wrapper.key, newValue)
            wrapper.box.subject?.send(newValue)
        }
    }

    static subscript<Enclosing: ObservableObject & UserDefaultsContainer>(
        _enclosingInstance instance: Enclosing,
        projected projectedKeyPath: KeyPath<Enclosing, AnyPublisher<Value, Never>>,
        storage storageKeyPath: ReferenceWritableKeyPath<Enclosing, UserDefault<Value>>
    ) -> AnyPublisher<Value, Never> where Enclosing.ObjectWillChangePublisher == ObservableObjectPublisher {
        let wrapper = instance[keyPath: storageKeyPath]
        if let subject = wrapper.box.subject { return subject.eraseToAnyPublisher() }
        let subject = CurrentValueSubject<Value, Never>(wrapper.read(instance.defaults, wrapper.key))
        wrapper.box.subject = subject
        return subject.eraseToAnyPublisher()
    }
}

@MainActor
final class AppSettings: ObservableObject, UserDefaultsContainer {
    let defaults: UserDefaults

    @UserDefault("showArtwork", default: true) var showArtwork: Bool
    @UserDefault("showTitle", default: true) var showTitle: Bool
    @UserDefault("showSongTitle", default: true) var showSongTitle: Bool
    @UserDefault("showArtist", default: true) var showArtist: Bool
    @UserDefault("showAlbum", default: false) var showAlbum: Bool
    @UserDefault("showHoverTooltip", default: true) var showHoverTooltip: Bool
    @UserDefault("hoverShowSongTitle", default: true) var hoverShowSongTitle: Bool
    @UserDefault("hoverShowAlbum", default: true) var hoverShowAlbum: Bool
    @UserDefault("hoverShowArtist", default: true) var hoverShowArtist: Bool
    @UserDefault("marquee", default: false) var marquee: Bool
    @UserDefault("showControls", default: false) var showControls: Bool
    @UserDefault("showVisualizer", default: false) var showVisualizer: Bool
    @UserDefault("menuBarVisualizer", default: true, read: { d, k in d.object(forKey: k) != nil ? d.bool(forKey: k) : (d.object(forKey: "showVisualizer") != nil ? d.bool(forKey: "showVisualizer") : nil) }, write: { d, k, v in d.set(v, forKey: k) }) var menuBarVisualizer: Bool
    @UserDefault("popoverVisualizer", default: true, read: { d, k in d.object(forKey: k) != nil ? d.bool(forKey: k) : (d.object(forKey: "showVisualizer") != nil ? d.bool(forKey: "showVisualizer") : nil) }, write: { d, k, v in d.set(v, forKey: k) }) var popoverVisualizer: Bool
    @UserDefault("popoverMarquee", default: false) var popoverMarquee: Bool
    @UserDefault("popoverControls", default: TransportControl.allCases, read: { d, k in AppSettings.parseControls(d.string(forKey: k), appendMissing: true) }, write: { d, k, v in d.set(v.map(\.rawValue).joined(separator: ","), forKey: k) }) var popoverControls: [TransportControl]
    @UserDefault("hiddenPopoverControls", default: [.skipBack, .skipForward, .stop], read: { d, k in AppSettings.parseControls(d.string(forKey: k)) }, write: { d, k, v in d.set(v.map(\.rawValue).joined(separator: ","), forKey: k) }) var hiddenPopoverControls: [TransportControl]
    @UserDefault("sourcePriority", default: SourceID.defaultPriority, read: { d, k in AppSettings.parsePriority(d.string(forKey: k)) }, write: { d, k, v in d.set(v.map(\.rawValue).joined(separator: ","), forKey: k) }) var sourcePriority: [SourceID]
    @UserDefault("sourcePriorityEnabled", default: false) var sourcePriorityEnabled: Bool
    @UserDefault("pausedMenuBarDisplay", default: .normal) var pausedMenuBarDisplay: PausedMenuBarDisplay
    @UserDefault("titleWidth", default: 170) var titleWidth: Int
    @UserDefault("menuBarFontName", default: "System", read: { d, k in
        if let stored = d.string(forKey: k), !stored.isEmpty { return stored }
        let legacy = d.string(forKey: "menuBarFontFamily") ?? "System"
        if legacy == "System" || legacy.isEmpty { return "System" }
        return NSFont(name: legacy, size: 13)?.fontName ?? legacy
    }, write: { d, k, v in d.set(v, forKey: k) }) var menuBarFontName: String
    @UserDefault("menuBarFontSize", default: 13, read: { d, k in d.integer(forKey: k) == 0 ? nil : min(18, max(9, d.integer(forKey: k))) }, write: { d, k, v in d.set(v, forKey: k) }) var menuBarFontSize: Int
    @UserDefault("timeDisplayMode", default: .elapsed) var timeDisplayMode: TimeDisplayMode
    @UserDefault("statusClickAction", default: .popover) var statusClickAction: StatusClickAction
    @UserDefault("scrollWheelVolume", default: true) var scrollWheelVolume: Bool
    @UserDefault("notificationsEnabled", default: false) var notificationsEnabled: Bool
    /// Transient: user tapped the time labels in toggle mode.
    @Published var timeDisplayFlipped = false
    @Published var popoverQueuePage = false
    @UserDefault("autoHideWhenIdle", default: false) var autoHide: Bool
    @UserDefault("showMenuBarItem", default: true) var showMenuBarItem: Bool
    private var suppressLaunchApply = false
    @Published var launchAtLoginError: String?
    @Published var hotKeyError: String?
    @Published var transportHotKeyError: String?
    @Published var launchAtLogin: Bool {
        didSet {
            defaults.set(launchAtLogin, forKey: "launchAtLogin")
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
            defaults.set(actual, forKey: "launchAtLogin")
            launchAtLoginError = "Launch at login could not be updated. Check System Settings > General > Login Items."
        }
    }
    @UserDefault("popoverHotKeyKeyCode", default: 49) var hotKeyKeyCode: Int
    @UserDefault("popoverHotKeyModifiers", default: Int(NSEvent.ModifierFlags.control.rawValue | NSEvent.ModifierFlags.option.rawValue | NSEvent.ModifierFlags.command.rawValue)) var hotKeyModifiers: Int
    @UserDefault("popoverHotKeyDisplay", default: "⌃⌥⌘Space") var hotKeyDisplay: String
    @UserDefault("playPauseHotKeyKeyCode", default: -1) var playPauseHotKeyKeyCode: Int
    @UserDefault("playPauseHotKeyModifiers", default: 0) var playPauseHotKeyModifiers: Int
    @UserDefault("playPauseHotKeyDisplay", default: "") var playPauseHotKeyDisplay: String
    @UserDefault("nextHotKeyKeyCode", default: -1) var nextHotKeyKeyCode: Int
    @UserDefault("nextHotKeyModifiers", default: 0) var nextHotKeyModifiers: Int
    @UserDefault("nextHotKeyDisplay", default: "") var nextHotKeyDisplay: String
    @UserDefault("previousHotKeyKeyCode", default: -1) var previousHotKeyKeyCode: Int
    @UserDefault("previousHotKeyModifiers", default: 0) var previousHotKeyModifiers: Int
    @UserDefault("previousHotKeyDisplay", default: "") var previousHotKeyDisplay: String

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
    @UserDefault("spotifyEnabled", default: true) var spotifyEnabled: Bool
    @UserDefault("musicEnabled", default: true) var musicEnabled: Bool
    @UserDefault("mpdEnabled", default: false) var mpdEnabled: Bool
    @UserDefault("mpdHost", default: "127.0.0.1") var mpdHost: String
    @UserDefault("mpdPort", default: 6600) var mpdPort: Int
    @UserDefault("mediaRemoteEnabled", default: true) var mediaRemoteEnabled: Bool
    @UserDefault("mpvEnabled", default: false) var mpvEnabled: Bool
    @UserDefault("mpvSocketPath", default: "/tmp/mpv-socket") var mpvSocketPath: String
    @UserDefault("vlcEnabled", default: false) var vlcEnabled: Bool
    @UserDefault("vlcHost", default: "127.0.0.1") var vlcHost: String
    @UserDefault("vlcPort", default: 8080) var vlcPort: Int
    @UserDefault("jellyfinEnabled", default: false) var jellyfinEnabled: Bool
    @UserDefault("jellyfinBaseURL", default: "http://127.0.0.1:8096") var jellyfinBaseURL: String
    @UserDefault("plexampEnabled", default: false) var plexampEnabled: Bool
    @UserDefault("iinaEnabled", default: false) var iinaEnabled: Bool
    @UserDefault("iinaSocketPath", default: "/tmp/iina.sock") var iinaSocketPath: String
    @UserDefault("swinsianEnabled", default: false) var swinsianEnabled: Bool
    @UserDefault("kodiEnabled", default: false) var kodiEnabled: Bool
    @UserDefault("kodiHost", default: "127.0.0.1") var kodiHost: String
    @UserDefault("kodiPort", default: 8080) var kodiPort: Int
    @UserDefault("kodiUsername", default: "kodi") var kodiUsername: String
    @UserDefault("jriverEnabled", default: false) var jriverEnabled: Bool
    @UserDefault("jriverHost", default: "127.0.0.1") var jriverHost: String
    @UserDefault("jriverPort", default: 52199) var jriverPort: Int
    @UserDefault("jriverUsername", default: "") var jriverUsername: String
    @UserDefault("foobarEnabled", default: false) var foobarEnabled: Bool
    @UserDefault("foobarHost", default: "127.0.0.1") var foobarHost: String
    @UserDefault("foobarPort", default: 8880) var foobarPort: Int
    @UserDefault("lyrionEnabled", default: false) var lyrionEnabled: Bool
    @UserDefault("lyrionHost", default: "127.0.0.1") var lyrionHost: String
    @UserDefault("lyrionPort", default: 9000) var lyrionPort: Int
    @UserDefault("embyEnabled", default: false) var embyEnabled: Bool
    @UserDefault("embyBaseURL", default: "http://127.0.0.1:8096/emby") var embyBaseURL: String
    @UserDefault("spotifyAppPath", default: "") var spotifyAppPath: String
    @UserDefault("preferredSource", default: "") var preferredSourceRaw: String
    @UserDefault("popoverMaterial", default: .glass) var popoverMaterial: PopoverMaterial
    @UserDefault("adaptiveTint", default: true) var adaptiveTint: Bool
    @UserDefault("menuBarVisualizerStyle", default: .spectrum, read: { d, k in
        let parsed = (d.string(forKey: k) ?? d.string(forKey: "visualizerStyle")).flatMap(VisualizerStyle.init) ?? .spectrum
        return parsed == .pulsar ? .spectrum : parsed
    }, write: { d, k, v in d.set(v.rawValue, forKey: k) }) var menuBarVisualizerStyle: VisualizerStyle
    @UserDefault("popoverVisualizerStyle", default: .spectrum, read: { d, k in
        let parsed = (d.string(forKey: k) ?? d.string(forKey: "visualizerStyle")).flatMap(VisualizerStyle.init) ?? .spectrum
        return parsed == .pulsar ? .spectrum : parsed
    }, write: { d, k, v in d.set(v.rawValue, forKey: k) }) var popoverVisualizerStyle: VisualizerStyle
    @UserDefault("seekBarStyle", default: .flat) var seekBarStyle: SeekBarStyle
    @UserDefault("menuBarTintMode", default: .primary, read: { d, k in VisualizerTintMode(rawValue: d.string(forKey: k) ?? d.string(forKey: "visualizerTintMode") ?? "") }, write: { d, k, v in d.set(v.rawValue, forKey: k) }) var menuBarTintMode: VisualizerTintMode
    @UserDefault("popoverTintMode", default: .primary, read: { d, k in VisualizerTintMode(rawValue: d.string(forKey: k) ?? d.string(forKey: "visualizerTintMode") ?? "") }, write: { d, k, v in d.set(v.rawValue, forKey: k) }) var popoverTintMode: VisualizerTintMode
    @UserDefault("menuBarCustomHex", default: "FFFFFF", read: { d, k in d.string(forKey: k) ?? d.string(forKey: "visualizerCustomHex") }, write: { d, k, v in d.set(v, forKey: k) }) var menuBarCustomHex: String
    @UserDefault("popoverCustomHex", default: "FFFFFF", read: { d, k in d.string(forKey: k) ?? d.string(forKey: "visualizerCustomHex") }, write: { d, k, v in d.set(v, forKey: k) }) var popoverCustomHex: String
    /// Transient: dominant cover color for artwork-tinted visualizers, fed by AppDelegate.
    @Published var artworkTint: Color?
    @UserDefault("accentMode", default: "system") var accentModeRaw: String
    @UserDefault("accentHex", default: "0A84FF") var accentHex: String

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

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        launchAtLogin = SMAppService.mainApp.status == .enabled || SMAppService.mainApp.status == .requiresApproval
    }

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
