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

    /// What consume mode needs while repeat-single is (or is not) on.
    /// `single == "1"` is repeat-single; "oneshot" plays once and stops,
    /// so it counts as not looping here even though state() maps both
    /// to RepeatMode.one for display.
    enum ConsumeReconcile: Equatable {
        case none
        case suspend(String)
        case restore
    }

    static func consumeReconcile(single: String?, consume: String?, suspended: Bool) -> ConsumeReconcile {
        if single == "1" {
            guard !suspended, let consume, consume != "0" else { return .none }
            return .suspend(consume)
        }
        return suspended ? .restore : .none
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
        if status["single"] == "1" || status["single"] == "oneshot" {
            repeatMode = .one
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
        // playlistinfo groups start at file: and Pos arrives near the
        // END of each group, so flush on the next file line, not on Pos.
        func flush() {
            guard file != nil || pos != nil || title != nil else { return }
            let position = pos ?? items.count
            let name = title ?? file.map { ($0 as NSString).lastPathComponent } ?? "Unknown title"
            items.append(QueueItem(position: position, title: name, artist: artist ?? "", isCurrent: position == currentPosition))
        }
        for line in lines {
            guard let sep = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<sep]).lowercased()
            let value = String(line[line.index(after: sep)...]).trimmingCharacters(in: .whitespaces)
            switch key {
            case "file":
                flush()
                pos = nil; title = nil; artist = nil
                file = value
            case "pos":
                pos = Int(value)
            case "title", "name":
                if title == nil { title = value }
            case "artist", "albumartist":
                if artist == nil { artist = value }
            default:
                break
            }
        }
        flush()
        return items
    }
}
