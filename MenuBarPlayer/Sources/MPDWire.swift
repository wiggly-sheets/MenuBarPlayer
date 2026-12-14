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

    /// Parses a `playlistinfo` reply into ordered queue items.
    /// Groups are delimited by `pos:` lines; a new group starts there.
    static func queueItems(from lines: [String], currentPosition: Int?) -> [QueueItem] {
        var items: [QueueItem] = []
        var pos: Int?
        var title: String?
        var file: String?
        var artist: String?
        func flush() {
            guard let pos else { return }
            let name = title ?? file.map { ($0 as NSString).lastPathComponent } ?? "Unknown title"
            items.append(QueueItem(position: pos, title: name, artist: artist ?? "", isCurrent: pos == currentPosition))
        }
        for line in lines {
            guard let sep = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<sep])
            let value = String(line[line.index(after: sep)...]).trimmingCharacters(in: .whitespaces)
            switch key {
            case "pos":
                flush()
                pos = Int(value); title = nil; file = nil; artist = nil
            case "Title", "Name":
                if title == nil { title = value }
            case "file":
                file = value
            case "Artist", "AlbumArtist":
                if artist == nil { artist = value }
            default:
                break
            }
        }
        flush()
        return items
    }
}
