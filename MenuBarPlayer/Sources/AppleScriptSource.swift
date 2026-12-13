import AppKit
import Foundation

/// Reads and drives Spotify or Apple Music through AppleScript.
///
/// The first poll asks macOS for permission to control the app, which the
/// user grants once in the automation prompt.
@MainActor
final class AppleScriptSource: PlaybackSource {
    let id: SourceID
    var onUpdate: ((PlaybackState?) -> Void)?

    private let appName: String
    private let queue = DispatchQueue(label: "com.zm.menubarplayer.applescript")
    private var timer: Timer?
    private var polling = false
    private var lastState = PlaybackState.idle

    init(id: SourceID, appName: String) {
        self.id = id
        self.appName = appName
    }

    func start() {
        poll()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func send(_ command: PlaybackCommand) {
        let script: String
        switch command {
        case .playPause:
            script = "tell application \"\(appName)\" to playpause"
        case .play:
            script = "tell application \"\(appName)\" to play"
        case .pause:
            script = "tell application \"\(appName)\" to pause"
        case .next:
            script = "tell application \"\(appName)\" to next track"
        case .previous:
            script = "tell application \"\(appName)\" to previous track"
        case .seek(let seconds):
            script = "tell application \"\(appName)\" to set player position to \(max(0, seconds))"
        }
        run(script) { _ in }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            self.poll()
        }
    }

    // MARK: - Reading

    private func poll() {
        guard !polling else { return }
        polling = true
        let script = readScript
        queue.async { [weak self] in
            let output = AppleScriptSource.execute(script)
            Task { @MainActor in
                guard let self else { return }
                self.polling = false
                self.consume(output)
            }
        }
    }

    private func run(_ script: String, then completion: @escaping (String?) -> Void) {
        queue.async {
            let output = AppleScriptSource.execute(script)
            Task { @MainActor in completion(output) }
        }
    }

    private nonisolated static func execute(_ source: String) -> String? {
        guard let script = NSAppleScript(source: source) else { return nil }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        if error != nil { return nil }
        return result.stringValue
    }

    private var readScript: String {
        switch id {
        case .spotify:
            return """
            if application "Spotify" is running then
                tell application "Spotify"
                    set s to (player state as text)
                    if s is "stopped" then return "state:stopped"
                    set t to current track
                    return "state:" & s & linefeed & "title:" & (name of t) & linefeed & "artist:" & (artist of t) & linefeed & "album:" & (album of t) & linefeed & "duration:" & ((duration of t) / 1000 as text) & linefeed & "position:" & (player position as text) & linefeed & "artwork:" & (artwork url of t)
                end tell
            end if
            return ""
            """
        case .appleMusic:
            return """
            if application "Music" is running then
                tell application "Music"
                    set s to (player state as text)
                    if s is "stopped" then return "state:stopped"
                    set t to current track
                    return "state:" & s & linefeed & "title:" & (name of t) & linefeed & "artist:" & (artist of t) & linefeed & "album:" & (album of t) & linefeed & "duration:" & ((duration of t) as text) & linefeed & "position:" & (player position as text)
                end tell
            end if
            return ""
            """
        case .mpd, .mediaRemote:
            return ""
        }
    }

    private func consume(_ output: String?) {
        guard let output, !output.isEmpty else {
            publish(nil)
            return
        }

        var fields: [String: String] = [:]
        for line in output.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[line.startIndex..<colon])
            let value = String(line[line.index(after: colon)...])
            fields[key] = value
        }

        let statusWord = fields["state"] ?? "stopped"
        let status: PlaybackStatus
        switch statusWord {
        case "playing": status = .playing
        case "paused": status = .paused
        default: status = .stopped
        }

        guard status != .stopped, let title = fields["title"], !title.isEmpty else {
            publish(nil)
            return
        }

        let artwork = fields["artwork"].flatMap { $0.isEmpty ? nil : URL(string: $0) }
        let track = Track(
            title: title,
            artist: fields["artist"] ?? "",
            album: fields["album"] ?? "",
            duration: fields["duration"].flatMap(Double.init),
            artworkURL: artwork
        )
        var state = PlaybackState(
            track: track,
            status: status,
            position: fields["position"].flatMap(Double.init) ?? 0,
            updatedAt: Date()
        )
        if state.track == lastState.track, state.status == lastState.status {
            state.updatedAt = lastState.updatedAt
        }
        publish(state)
    }

    private func publish(_ state: PlaybackState?) {
        guard let state else {
            if lastState != .idle {
                lastState = .idle
                onUpdate?(nil)
            }
            return
        }
        let changed = state != lastState
        lastState = state
        if changed { onUpdate?(state) }
    }
}
