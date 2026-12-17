import Foundation

/// Parses the line protocol MPD speaks: one `key: value` pair per line until
/// the server answers `OK`.
enum MPDWire {
    /// Commands that return song artwork; readpicture reads embedded
    /// pictures, albumart searches the song directory for cover files.
    enum ArtworkCommand: String {
        case readPicture = "readpicture"
        case albumArt = "albumart"

        var fallback: ArtworkCommand? {
            self == .readPicture ? .albumArt : nil
        }
    }

    enum ArtworkAction: Equatable {
        case request(ArtworkCommand, offset: Int, collected: Data)
        case complete(Data)
        case failed
    }

    static func artworkCommand(_ command: ArtworkCommand, file: String, offset: Int) -> String {
        let escaped = file
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\(command.rawValue) \"\(escaped)\" \(offset)"
    }

    static func artworkAction(
        command: ArtworkCommand,
        responseLines: [String],
        binary: Data?,
        collected: Data,
        maxBytes: Int
    ) -> ArtworkAction {
        let values = parse(responseLines)
        guard let total = values["size"].flatMap(Int.init), let chunk = binary, !chunk.isEmpty else {
            if let fallback = command.fallback {
                return .request(fallback, offset: 0, collected: Data())
            }
            return .failed
        }
        var data = collected
        data.append(chunk)
        if data.count < total, data.count <= maxBytes {
            return .request(command, offset: data.count, collected: data)
        }
        return data.count == total ? .complete(data) : .failed
    }

    /// Whether a poll should start an artwork lookup: skip files already
    /// cached or whose lookup failed earlier this session.
    static func shouldFetchArtwork(file: String, cached: Bool, failedFiles: Set<String>) -> Bool {
        !cached && !failedFiles.contains(file)
    }

    static func artworkExtension(for data: Data) -> String? {
        guard let first = data.first else { return nil }
        switch first {
        case 0xFF: return "jpg"
        case 0x89: return "png"
        case 0x47: return "gif"
        case 0x52:
            guard data.count >= 12,
                  data.prefix(4).elementsEqual("RIFF".utf8),
                  data.dropFirst(8).prefix(4).elementsEqual("WEBP".utf8) else { return nil }
            return "webp"
        default: return nil
        }
    }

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
    ///
    /// `saved` is the consume value to bring back when looping ends;
    /// the caller persists it so an app restart mid-loop can still
    /// restore it. `suspendedConfirmed` means the server reported
    /// consume 0 after we sent the suspension, so a non-zero value
    /// after that is a manual re-enable to adopt, not a fight. A
    /// non-zero value before confirmation means our send was dropped;
    /// send consume 0 again instead.
    struct ConsumeState: Equatable {
        var saved: String?
        var suspendedConfirmed = false
        var adopted = false
    }

    enum ConsumeReconcile: Equatable {
        case none
        case suspend(String)
        case restore(String)
        case adopt(String)
    }

    static func consumeReconcile(single: String?, consume: String?, state: ConsumeState) -> (state: ConsumeState, action: ConsumeReconcile) {
        var state = state
        guard single == "1" else {
            state.suspendedConfirmed = false
            state.adopted = false
            guard let saved = state.saved else { return (state, .none) }
            state.saved = nil
            return (state, .restore(saved))
        }
        if state.adopted {
            // Manual re-enable adopted: leave the server value alone
            // until single cycles off and on again.
            if let consume {
                if consume == "0" {
                    state.saved = nil
                    state.adopted = false
                } else {
                    state.saved = consume
                }
            }
            return (state, .none)
        }
        if consume == "0" {
            if state.saved != nil { state.suspendedConfirmed = true }
            return (state, .none)
        }
        guard let consume else { return (state, .none) }
        if let saved = state.saved {
            if state.suspendedConfirmed {
                state.saved = consume
                state.suspendedConfirmed = false
                state.adopted = true
                return (state, .adopt(consume))
            }
            return (state, .suspend(saved))
        }
        state.saved = consume
        return (state, .suspend(consume))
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
            artworkURL: artworkURL,
            localPath: song["file"].flatMap { $0.hasPrefix("/") ? $0 : nil }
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

    /// Returns the state to publish for a fresh poll, or nil when
    /// nothing changed. A changed position gets a fresh timestamp so
    /// consumers do not add elapsed time twice.
    static func publishedState(previous: PlaybackState, candidate: PlaybackState, now: Date = Date()) -> PlaybackState? {
        var comparable = candidate
        comparable.updatedAt = previous.updatedAt
        guard comparable != previous else { return nil }
        var published = candidate
        published.updatedAt = now
        return published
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
