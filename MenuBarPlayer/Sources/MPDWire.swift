import Foundation

/// Parses the line protocol MPD speaks: one `key: value` pair per line until
/// the server answers `OK`.
enum MPDWire {
    static func parse(_ lines: [String]) -> [String: String] {
        var values: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[line.startIndex..<colon])
            let value = String(line[line.index(after: colon)...])
                .trimmingCharacters(in: .whitespaces)
            values[key] = value
        }
        return values
    }

    /// Builds the player state from a `status` answer and a `currentsong` answer.
    static func state(status: [String: String], song: [String: String], artworkURL: URL? = nil, now: Date = Date()) -> PlaybackState {
        let statusWord = status["state"] ?? "stop"
        let playbackStatus: PlaybackStatus
        switch statusWord {
        case "play": playbackStatus = .playing
        case "pause": playbackStatus = .paused
        default: playbackStatus = .stopped
        }

        let title = song["Title"] ?? song["Name"] ?? song["file"]?.split(separator: "/").last.map(String.init)
        let shuffle: Bool? = status["random"].map { $0 == "1" }
        let repeatMode: RepeatMode?
        if status["single"] != nil {
            repeatMode = status["single"] == "1" ? .one : (status["repeat"] == "1" ? .all : .off)
        } else if status["repeat"] != nil {
            repeatMode = status["repeat"] == "1" ? .all : .off
        } else {
            repeatMode = nil
        }

        guard let title, !title.isEmpty else {
            return PlaybackState(track: nil, status: playbackStatus, updatedAt: now, shuffle: shuffle, repeatMode: repeatMode)
        }

        let duration = status["duration"].flatMap(Double.init) ?? song["duration"].flatMap(Double.init)
        let track = Track(
            title: title,
            artist: song["Artist"] ?? song["AlbumArtist"] ?? "",
            album: song["Album"] ?? "",
            duration: duration,
            artworkURL: artworkURL
        )
        return PlaybackState(
            track: track,
            status: playbackStatus,
            position: status["elapsed"].flatMap(Double.init) ?? 0,
            updatedAt: now,
            shuffle: shuffle,
            repeatMode: repeatMode
        )
    }
}
