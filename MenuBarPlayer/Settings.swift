import Foundation

@MainActor
final class AppSettings: ObservableObject {
    private enum Key {
        static let showArtwork = "showArtwork"
        static let showTitle = "showTitle"
        static let titleDetail = "titleDetail"
        static let marquee = "marquee"
        static let showControls = "showControls"
        static let showVisualizer = "showVisualizer"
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
    }

    private let defaults = UserDefaults.standard

    @Published var showArtwork: Bool { didSet { defaults.set(showArtwork, forKey: Key.showArtwork) } }
    @Published var showTitle: Bool { didSet { defaults.set(showTitle, forKey: Key.showTitle) } }
    @Published var titleDetail: TitleDetail { didSet { defaults.set(titleDetail.rawValue, forKey: Key.titleDetail) } }
    @Published var marquee: Bool { didSet { defaults.set(marquee, forKey: Key.marquee) } }
    @Published var showControls: Bool { didSet { defaults.set(showControls, forKey: Key.showControls) } }
    @Published var showVisualizer: Bool { didSet { defaults.set(showVisualizer, forKey: Key.showVisualizer) } }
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

    init() {
        defaults.register(defaults: [
            Key.showArtwork: true,
            Key.showTitle: true,
            Key.titleDetail: TitleDetail.titleAndArtist.rawValue,
            Key.marquee: false,
            Key.showControls: false,
            Key.showVisualizer: true,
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
        ])

        showArtwork = defaults.bool(forKey: Key.showArtwork)
        showTitle = defaults.bool(forKey: Key.showTitle)
        titleDetail = TitleDetail(rawValue: defaults.string(forKey: Key.titleDetail) ?? "") ?? .titleAndArtist
        marquee = defaults.bool(forKey: Key.marquee)
        showControls = defaults.bool(forKey: Key.showControls)
        showVisualizer = defaults.bool(forKey: Key.showVisualizer)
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
    }
}
