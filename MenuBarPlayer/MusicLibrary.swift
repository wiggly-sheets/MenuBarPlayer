import Foundation

/// Locates the local music library. One parser for mpd.conf and one
/// root list, shared by MPD path resolution and waveform file lookup.
enum MusicLibrary {
    /// music_directory from the standard mpd.conf locations, with ~
    /// expanded. nil when no config sets an absolute path.
    static func mpdMusicDirectory() -> String? {
        let home = NSHomeDirectory()
        let locations = [
            home + "/.mpdconf",
            home + "/.config/mpd/mpd.conf",
            "/opt/homebrew/etc/mpd.conf",
            "/usr/local/etc/mpd.conf",
            "/etc/mpd.conf",
        ]
        for location in locations {
            guard let text = try? String(contentsOfFile: location, encoding: .utf8) else { continue }
            for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
                let trimmed = String(rawLine).trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("music_directory") else { continue }
                var value = trimmed.dropFirst("music_directory".count).trimmingCharacters(in: .whitespaces)
                if value.hasPrefix("\"") { value = String(value.dropFirst()) }
                if value.hasSuffix("\"") { value = String(value.dropLast()) }
                if value.hasPrefix("'") { value = String(value.dropFirst()) }
                if value.hasSuffix("'") { value = String(value.dropLast()) }
                if value == "~" { return home }
                if value.hasPrefix("~/") { return home + String(value.dropFirst()) }
                return value.hasPrefix("/") ? String(value) : nil
            }
        }
        return nil
    }

    /// Configured music directory first, then mounted volumes (root and
    /// /Music), then ~/Music.
    static func baseSearchRoots() -> [String] {
        var roots: [String] = []
        if let configured = mpdMusicDirectory() { roots.append(configured) }
        if let volumes = try? FileManager.default.contentsOfDirectory(atPath: "/Volumes") {
            for volume in volumes.sorted() where !volume.hasPrefix(".") {
                roots.append("/Volumes/" + volume)
                roots.append("/Volumes/" + volume + "/Music")
            }
        }
        roots.append(NSHomeDirectory() + "/Music")
        return roots
    }
}
