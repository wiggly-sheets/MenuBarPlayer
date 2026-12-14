import AppKit
import Foundation
import SwiftUI

@MainActor
final class AppSettings: ObservableObject {
    private enum Key {
        static let showArtwork = "showArtwork"
        static let showTitle = "showTitle"
        static let titleDetail = "titleDetail"
        static let marquee = "marquee"
        static let showControls = "showControls"
        static let showVisualizer = "showVisualizer"
    static let menuBarVisualizer = "menuBarVisualizer"
    static let popoverVisualizer = "popoverVisualizer"
        static let autoHide = "autoHideWhenIdle"
        static let spotifyEnabled = "spotifyEnabled"
        static let musicEnabled = "musicEnabled"
        static let mpdEnabled = "mpdEnabled"
        static let mpdHost = "mpdHost"
        static let mpdPort = "mpdPort"
        static let mediaRemoteEnabled = "mediaRemoteEnabled"
        static let spotifyAppPath = "spotifyAppPath"
        static let preferredSource = "preferredSource"
        static let popoverMaterial = "popoverMaterial"
        static let adaptiveTint = "adaptiveTint"
        static let visualizerStyle = "visualizerStyle"
        static let accentMode = "accentMode"
        static let accentHex = "accentHex"
    }

    private let defaults = UserDefaults.standard

    @Published var showArtwork: Bool { didSet { defaults.set(showArtwork, forKey: Key.showArtwork) } }
    @Published var showTitle: Bool { didSet { defaults.set(showTitle, forKey: Key.showTitle) } }
    @Published var titleDetail: TitleDetail { didSet { defaults.set(titleDetail.rawValue, forKey: Key.titleDetail) } }
    @Published var marquee: Bool { didSet { defaults.set(marquee, forKey: Key.marquee) } }
    @Published var showControls: Bool { didSet { defaults.set(showControls, forKey: Key.showControls) } }
    @Published var showVisualizer: Bool { didSet { defaults.set(showVisualizer, forKey: Key.showVisualizer) } }
    @Published var menuBarVisualizer: Bool { didSet { defaults.set(menuBarVisualizer, forKey: Key.menuBarVisualizer) } }
    @Published var popoverVisualizer: Bool { didSet { defaults.set(popoverVisualizer, forKey: Key.popoverVisualizer) } }
    @Published var autoHide: Bool { didSet { defaults.set(autoHide, forKey: Key.autoHide) } }
    @Published var spotifyEnabled: Bool { didSet { defaults.set(spotifyEnabled, forKey: Key.spotifyEnabled) } }
    @Published var musicEnabled: Bool { didSet { defaults.set(musicEnabled, forKey: Key.musicEnabled) } }
    @Published var mpdEnabled: Bool { didSet { defaults.set(mpdEnabled, forKey: Key.mpdEnabled) } }
    @Published var mpdHost: String { didSet { defaults.set(mpdHost, forKey: Key.mpdHost) } }
    @Published var mpdPort: Int { didSet { defaults.set(mpdPort, forKey: Key.mpdPort) } }
    @Published var mediaRemoteEnabled: Bool { didSet { defaults.set(mediaRemoteEnabled, forKey: Key.mediaRemoteEnabled) } }
    @Published var spotifyAppPath: String { didSet { defaults.set(spotifyAppPath, forKey: Key.spotifyAppPath) } }
    @Published var preferredSourceRaw: String { didSet { defaults.set(preferredSourceRaw, forKey: Key.preferredSource) } }
    @Published var popoverMaterial: PopoverMaterial { didSet { defaults.set(popoverMaterial.rawValue, forKey: Key.popoverMaterial) } }
    @Published var adaptiveTint: Bool { didSet { defaults.set(adaptiveTint, forKey: Key.adaptiveTint) } }
    @Published var visualizerStyle: VisualizerStyle { didSet { defaults.set(visualizerStyle.rawValue, forKey: Key.visualizerStyle) } }

    var preferredSourceID: SourceID? { SourceID(rawValue: preferredSourceRaw) }

    var accentColor: Color {
        accentModeRaw == "custom" ? Self.color(fromHex: accentHex) : Color(nsColor: .controlAccentColor)
    }

    nonisolated static func color(fromHex hex: String) -> Color {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var value: UInt64 = 0
        guard cleaned.count == 6, Scanner(string: cleaned).scanHexInt64(&value) else { return .blue }
        return Color(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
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
            Key.marquee: false,
            Key.showControls: false,
            Key.showVisualizer: true,
            Key.menuBarVisualizer: true,
            Key.popoverVisualizer: true,
            Key.autoHide: false,
            Key.spotifyEnabled: true,
            Key.musicEnabled: true,
            Key.mpdEnabled: false,
            Key.mpdHost: "127.0.0.1",
            Key.mpdPort: 6600,
            Key.mediaRemoteEnabled: true,
            Key.spotifyAppPath: "",
            Key.preferredSource: "",
            Key.popoverMaterial: PopoverMaterial.glass.rawValue,
            Key.adaptiveTint: true,
            Key.visualizerStyle: VisualizerStyle.spectrum.rawValue,
            Key.accentMode: "system",
            Key.accentHex: "0A84FF",
        ])

        showArtwork = defaults.bool(forKey: Key.showArtwork)
        showTitle = defaults.bool(forKey: Key.showTitle)
        titleDetail = TitleDetail(rawValue: defaults.string(forKey: Key.titleDetail) ?? "") ?? .titleAndArtist
        marquee = defaults.bool(forKey: Key.marquee)
        showControls = defaults.bool(forKey: Key.showControls)
        showVisualizer = defaults.bool(forKey: Key.showVisualizer)
        if defaults.object(forKey: Key.menuBarVisualizer) == nil, defaults.object(forKey: Key.showVisualizer) != nil {
            menuBarVisualizer = defaults.bool(forKey: Key.showVisualizer)
        } else {
            menuBarVisualizer = defaults.bool(forKey: Key.menuBarVisualizer)
        }
        if defaults.object(forKey: Key.popoverVisualizer) == nil, defaults.object(forKey: Key.showVisualizer) != nil {
            popoverVisualizer = defaults.bool(forKey: Key.showVisualizer)
        } else {
            popoverVisualizer = defaults.bool(forKey: Key.popoverVisualizer)
        }
        autoHide = defaults.bool(forKey: Key.autoHide)
        spotifyEnabled = defaults.bool(forKey: Key.spotifyEnabled)
        musicEnabled = defaults.bool(forKey: Key.musicEnabled)
        mpdEnabled = defaults.bool(forKey: Key.mpdEnabled)
        mpdHost = defaults.string(forKey: Key.mpdHost) ?? "127.0.0.1"
        mpdPort = defaults.integer(forKey: Key.mpdPort)
        mediaRemoteEnabled = defaults.bool(forKey: Key.mediaRemoteEnabled)
        spotifyAppPath = defaults.string(forKey: Key.spotifyAppPath) ?? ""
        preferredSourceRaw = defaults.string(forKey: Key.preferredSource) ?? ""
        popoverMaterial = PopoverMaterial(rawValue: defaults.string(forKey: Key.popoverMaterial) ?? "") ?? .glass
        adaptiveTint = defaults.bool(forKey: Key.adaptiveTint)
        visualizerStyle = VisualizerStyle(rawValue: defaults.string(forKey: Key.visualizerStyle) ?? "") ?? .spectrum
        accentModeRaw = defaults.string(forKey: Key.accentMode) ?? "system"
        accentHex = defaults.string(forKey: Key.accentHex) ?? "0A84FF"
    }
    @Published var accentModeRaw: String { didSet { defaults.set(accentModeRaw, forKey: Key.accentMode) } }
    @Published var accentHex: String { didSet { defaults.set(accentHex, forKey: Key.accentHex) } }
}
