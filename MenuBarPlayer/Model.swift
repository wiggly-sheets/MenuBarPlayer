import Foundation

enum PlaybackCommand: Equatable, Sendable {
    case playPause
    case play
    case pause
    case stop
    case next
    case previous
    case seek(TimeInterval)
    case seekRelative(TimeInterval)
    case setShuffle(Bool)
    case setRepeat(RepeatMode)
    case playAtPosition(Int)
}

struct Track: Equatable, Sendable {
    var title: String
    var artist: String
    var album: String = ""
    var duration: TimeInterval?
    var artworkURL: URL?
    /// Local file path when the source knows one; enables the
    /// precomputed waveform seek bar. Nil for streamed/remote playback.
    var localPath: String? = nil
}

struct QueueItem: Identifiable, Hashable, Sendable {
    let position: Int
    let title: String
    let artist: String
    let isCurrent: Bool
    /// MediaRemote content item identifier, for queue jumps.
    /// Nil for sources that address items by position alone.
    var identifier: String? = nil
    var id: Int { position }
}

enum PlaybackStatus: String, Sendable {
    case stopped
    case paused
    case playing
}

struct PlaybackState: Equatable, Sendable {
    var track: Track?
    var status: PlaybackStatus = .stopped
    var position: TimeInterval = 0
    var updatedAt: Date = .distantPast
    /// Bundle id of the app producing the audio, when the source knows it.
    /// Clicking cover art opens that app.
    var sourceBundleIdentifier: String?
    var shuffle: Bool?
    var repeatMode: RepeatMode?
    /// False when the player cannot scrub (e.g. Now Playing without command 24); nil = unknown.
    var supportsSeek: Bool? = nil
    /// Transport capabilities when the source can report them (Now Playing);
    /// nil = unknown or not reported by this source.
    var supportsPlayPause: Bool? = nil
    var supportsPlay: Bool? = nil
    var supportsPause: Bool? = nil
    var supportsStop: Bool? = nil
    var supportsNext: Bool? = nil
    var supportsPrevious: Bool? = nil

    var isPlaying: Bool { status == .playing }
    var hasSession: Bool { track != nil }

    static let idle = PlaybackState()
}

enum RepeatMode: String, CaseIterable, Identifiable, Sendable {
    case off, all, one
    var id: String { rawValue }
}

enum TimeDisplayMode: String, CaseIterable, Identifiable, Sendable {
    case elapsed, remaining, toggle
    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .elapsed: return "Elapsed"
        case .remaining: return "Remaining"
        case .toggle: return "Tap to toggle"
        }
    }
}

enum StatusClickAction: String, CaseIterable, Identifiable, Sendable {
    case popover, playPause, openApp
    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .popover: return "Open popover"
        case .playPause: return "Play / pause"
        case .openApp: return "Open source app"
        }
    }
}

enum PausedMenuBarDisplay: String, CaseIterable, Identifiable, Sendable {
    case normal, dim, appIcon, hide

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .normal: return "Default"
        case .dim: return "Greyed out"
        case .appIcon: return "App icon"
        case .hide: return "Hide item"
        }
    }
}

enum TransportControl: String, CaseIterable, Identifiable, Sendable {
    case previous, playPause, next, stop, skipBack, skipForward, shuffle, toggleRepeat, queue
    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .previous: return "Previous track"
        case .playPause: return "Play / pause"
        case .next: return "Next track"
        case .stop: return "Stop"
        case .skipBack: return "Skip back 10 seconds"
        case .skipForward: return "Skip forward 10 seconds"
        case .shuffle: return "Shuffle"
        case .toggleRepeat: return "Repeat"
        case .queue: return "Up next"
        }
    }
    var symbolName: String {
        switch self {
        case .previous: return "backward.fill"
        case .playPause: return "playpause.fill"
        case .next: return "forward.fill"
        case .stop: return "stop.fill"
        case .skipBack: return "gobackward.10"
        case .skipForward: return "goforward.10"
        case .shuffle: return "shuffle"
        case .toggleRepeat: return "repeat"
        case .queue: return "list.bullet"
        }
    }
}

enum SourceID: String, CaseIterable, Identifiable, Sendable {
    case mpd
    case spotify
    case appleMusic
    case mediaRemote
    case mpv
    case vlc
    case jellyfin
    case plexamp
    case iina
    case swinsian
    case kodi
    case jriver
    case foobar
    case lyrion
    case emby

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .mpd: "MPD"
        case .spotify: "Spotify"
        case .appleMusic: "Apple Music"
        case .mediaRemote: "Now Playing"
        case .mpv: "mpv"
        case .vlc: "VLC"
        case .jellyfin: "Jellyfin"
        case .plexamp: "Plexamp"
        case .iina: "IINA"
        case .swinsian: "Swinsian"
        case .kodi: "Kodi"
        case .jriver: "JRiver"
        case .foobar: "Beefweb"
        case .lyrion: "Lyrion"
        case .emby: "Emby"
        }
    }

    var symbolName: String {
        switch self {
        case .mpd: "server.rack"
        case .spotify: "music.note"
        case .appleMusic: "music.quarternote.3"
        case .mediaRemote: "waveform"
        case .mpv: "play.rectangle.on.rectangle"
        case .vlc: "cone"
        case .jellyfin: "tv"
        case .plexamp: "play.circle.fill"
        case .iina: "play.tv"
        case .swinsian: "music.note.list"
        case .kodi: "tv.badge.play"
        case .jriver: "music.note.tv"
        case .foobar: "globe"
        case .lyrion: "radio"
        case .emby: "hifispeaker.fill"
        }
    }

    /// Fixed bundle id for sources that are one app; nil when the app is
    /// discovered from Now Playing or the source has no app.
    var bundleIdentifier: String? {
        switch self {
        case .spotify: "com.spotify.client"
        case .appleMusic: "com.apple.Music"
        case .swinsian: "com.swinsian.Swinsian"
        case .iina: "com.colliderli.iina"
        case .vlc: "org.videolan.vlc"
        case .plexamp: "tv.plex.plexamp"
        default: nil
        }
    }

    var isAppSource: Bool { bundleIdentifier != nil }

    /// Order sources win in automatic mode when strict priority is on.
    static let defaultPriority: [SourceID] = [
        .mediaRemote, .spotify, .appleMusic, .mpd, .mpv, .vlc,
        .jellyfin, .plexamp, .iina, .swinsian, .kodi, .jriver,
        .foobar, .lyrion, .emby,
    ]
}

enum PopoverMaterial: String, CaseIterable, Identifiable {
    case glass
    case translucent
    case solid

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .glass: return "Glass"
        case .translucent: return "Translucent"
        case .solid: return "Solid"
        }
    }
}

enum VisualizerStyle: String, CaseIterable, Identifiable, Sendable {
    case spectrum, retro, wave, mirror, orbit, scope, aurora, lava, fireflies, vinyl, pulsar, helix, orb // pulsar unfinished: hidden from pickers until it matches the reference
    case shell = "ouroboros"
    var id: String { rawValue }
    /// Whether this style paints with the selected tint color.
    var usesTint: Bool {
        switch self {
        case .retro, .aurora, .lava, .fireflies, .orb: return false
        default: return true
        }
    }
    var displayName: String {
        switch self {
        case .spectrum: "Spectrum"
        case .retro: "Retro"
        case .wave: "Wave"
        case .mirror: "Mirror"
        case .orbit: "Orbit"
        case .scope: "Scope"
        case .aurora: "Aurora"
        case .lava: "Lava Lamp"
        case .fireflies: "Fireflies"
        case .vinyl: "Vinyl"
        case .pulsar: "Pulsar"
        case .helix: "Helix"
        case .shell: "Shell"
        case .orb: "Orb"
        }
    }
}

enum VisualizerTintMode: String, CaseIterable, Identifiable, Sendable {
    case primary, artwork, accent, custom
    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .primary: "White"
        case .artwork: "Cover art"
        case .accent: "Accent"
        case .custom: "Custom"
        }
    }
}


enum SeekBarStyle: String, CaseIterable, Identifiable, Sendable {
    case flat, waveform, blocks
    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .flat: "Flat"
        case .waveform: "Waveform"
        case .blocks: "Blocks"
        }
    }
}

enum TitleDetail: String, CaseIterable, Identifiable, Sendable {
    case titleAndArtist
    case artistAndTitle
    case titleOnly
    case artistOnly

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .titleAndArtist: "Title — Artist"
        case .artistAndTitle: "Artist — Title"
        case .titleOnly: "Title"
        case .artistOnly: "Artist"
        }
    }
}

extension Track {
    /// Any combination of song title, artist and album joined with em dashes.
    func menuBarText(songTitle: Bool, artist: Bool, album: Bool) -> String {
        let parts: [(Bool, String)] = [
            (songTitle, self.title),
            (artist, self.artist),
            (album, self.album),
        ]
        return parts
            .filter { $0.0 }
            .map { $0.1.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " — ")
    }

    /// The single line the menu bar shows for the configured detail level.
    func menuBarText(_ detail: TitleDetail) -> String {
        let title = self.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let artist = self.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        switch detail {
        case .titleAndArtist:
            return artist.isEmpty ? title : "\(title) — \(artist)"
        case .artistAndTitle:
            return artist.isEmpty ? title : title.isEmpty ? artist : "\(artist) — \(title)"
        case .titleOnly:
            return title
        case .artistOnly:
            return artist
        }
    }
}

extension URL {
    /// Same host and effective port as a server, so artwork URLs from
    /// player metadata cannot point the app at arbitrary services.
    func isSameOrigin(host: String, port: Int) -> Bool {
        guard let urlHost = self.host?.lowercased(), urlHost == host.lowercased() else { return false }
        let urlPort = self.port ?? (scheme?.lowercased() == "https" ? 443 : 80)
        return urlPort == port
    }
}

extension PlaybackState {
    /// Position extrapolated to a date while playing, else the last known one.
    func predictedPosition(at date: Date = Date()) -> TimeInterval {
        status == .playing ? position + date.timeIntervalSince(updatedAt) : position
    }
}

/// A position sampled at a moment, extrapolated while playback runs.
/// The popover anchors to its own clock so display updates stay smooth
/// between source polls.
struct PositionAnchor: Equatable, Sendable {
    var position: Double = 0
    var date: Date = .now

    func predicted(isPlaying: Bool, at date: Date = Date()) -> Double {
        position + (isPlaying ? date.timeIntervalSince(self.date) : 0)
    }
}
