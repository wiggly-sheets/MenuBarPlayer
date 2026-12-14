import Foundation

enum PlaybackCommand: Equatable, Sendable {
    case playPause
    case play
    case pause
    case next
    case previous
    case seek(TimeInterval)
}

struct Track: Equatable, Sendable {
    var title: String
    var artist: String
    var album: String = ""
    var duration: TimeInterval?
    var artworkURL: URL?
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

    var isPlaying: Bool { status == .playing }
    var hasSession: Bool { track != nil }

    static let idle = PlaybackState()
}

enum SourceID: String, CaseIterable, Identifiable, Sendable {
    case mpd
    case spotify
    case appleMusic
    case mediaRemote

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .mpd: "MPD"
        case .spotify: "Spotify"
        case .appleMusic: "Apple Music"
        case .mediaRemote: "Now Playing"
        }
    }

    var symbolName: String {
        switch self {
        case .mpd: "server.rack"
        case .spotify: "music.note"
        case .appleMusic: "music.quarternote.3"
        case .mediaRemote: "waveform"
        }
    }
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
    case spectrum, retro, wave, mirror
    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .spectrum: "Spectrum"
        case .retro: "Retro"
        case .wave: "Wave"
        case .mirror: "Mirror"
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
