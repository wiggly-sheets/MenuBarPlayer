import AppKit
import Foundation
import UniformTypeIdentifiers

/// Reads and drives Spotify or Apple Music through AppleScript.
///
/// The app is located natively, in order: the path the user picked once in
/// the Finder picker (Spotify only), LaunchServices by bundle identifier,
/// then the known install paths. Only when every native route fails does a
/// native `NSOpenPanel` ask the user to pick the `.app` bundle; the choice
/// persists, so the picker appears at most once. Looking the app up by
/// name alone is avoided because macOS answers a miss with its own
/// "Where is Spotify?" dialog.
///
/// The first poll asks macOS for permission to control the app, which the
/// user grants once in the automation prompt.
@MainActor
final class AppleScriptSource: PlaybackSource {
    let id: SourceID
    var onUpdate: ((PlaybackState?) -> Void)?

    private let queue = DispatchQueue(label: "com.zm.menubarplayer.applescript")
    private var timer: Timer?
    private var polling = false
    private var panelAttempted = false
    private var lastState = PlaybackState.idle

    private var bundleID: String {
        switch id {
        case .spotify: "com.spotify.client"
        case .appleMusic: "com.apple.Music"
        default: ""
        }
    }

    private var knownPaths: [String] {
        switch id {
        case .spotify: ["/Applications/Spotify.app", "\(NSHomeDirectory())/Applications/Spotify.app"]
        case .appleMusic: ["/System/Applications/Music.app", "/Applications/Music.app"]
        default: []
        }
    }

    /// Only Spotify gets the picker fallback: Music ships with macOS, so
    /// the native routes cannot miss it.
    private var allowsPanel: Bool { id == .spotify }
    private var storedPathKey: String? { id == .spotify ? "spotifyAppPath" : nil }

    init(id: SourceID) {
        self.id = id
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
        guard let target = resolveTarget(allowPrompt: false) else { return }
        let script: String
        switch command {
        case .playPause:
            script = "tell application \(target) to playpause"
        case .play:
            script = "tell application \(target) to play"
        case .pause:
            script = "tell application \(target) to pause"
        case .next:
            script = "tell application \(target) to next track"
        case .previous:
            script = "tell application \(target) to previous track"
        case .seek(let seconds):
            script = "tell application \(target) to set player position to \(max(0, seconds))"
        }
        run(script) { _ in }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            self.poll()
        }
    }

    // MARK: - Locating the app

    /// The AppleScript fragment that names the app bundle, or nil when no
    /// native route (and, if allowed, the picker) found it.
    private func resolveTarget(allowPrompt: Bool) -> String? {
        let files = FileManager.default
        if let key = storedPathKey,
           let stored = UserDefaults.standard.string(forKey: key),
           files.fileExists(atPath: stored) {
            return Self.targetExpression(forPath: stored)
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return Self.targetExpression(forPath: url.path)
        }
        for path in knownPaths where files.fileExists(atPath: path) {
            return Self.targetExpression(forPath: path)
        }
        if allowPrompt, allowsPanel, !panelAttempted {
            panelAttempted = true
            if let chosen = Self.chooseSpotifyApp(), let key = storedPathKey {
                UserDefaults.standard.set(chosen, forKey: key)
                return Self.targetExpression(forPath: chosen)
            }
        }
        return nil
    }

    nonisolated static func targetExpression(forPath path: String) -> String {
        let escaped = path
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "POSIX file \"\(escaped)\""
    }

    /// The native Finder picker, shown only as the last resort (and from
    /// Settings). Returns the chosen `.app` path.
    static func chooseSpotifyApp() -> String? {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = "Where is Spotify?"
        panel.message = "MenuBarPlayer could not find Spotify by itself. Select Spotify.app."
        panel.prompt = "Select"
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.applicationBundle]
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return url.path
    }

    // MARK: - Reading

    private func poll() {
        guard !polling else { return }
        guard let target = resolveTarget(allowPrompt: true) else {
            publish(nil)
            return
        }
        polling = true
        let script = readScript(for: target)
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

    private func readScript(for target: String) -> String {
        switch id {
        case .spotify:
            return """
            if application \(target) is running then
                tell application \(target)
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
            if application \(target) is running then
                tell application \(target)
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