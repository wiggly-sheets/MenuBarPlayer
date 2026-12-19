import AppKit
import Foundation
import os
import UniformTypeIdentifiers

/// Reads and drives Spotify or Apple Music through AppleScript.
///
/// The app is located natively, in order: the path the user picked once in
/// the Finder picker (Spotify only, and only when its bundle identifier is
/// verified), LaunchServices by bundle identifier, then the known install
/// paths. Choosing the .app bundle happens only from the Settings button,
/// never from the background poll. The picker uses beginModal, never
/// runModal. Looking the app up by name alone is avoided because macOS
/// answers a miss with its own "Where is Spotify?" dialog.
///
/// The first poll asks macOS for permission to control the app, which the
/// user grants once in the automation prompt. Denial is reported through
/// onError instead of failing silently.
@MainActor
final class AppleScriptSource: PollingSource {
    override var supportsQueue: Bool { id == .swinsian }
    override var usesRepeatingPollTimer: Bool { false }

    private let queue = DispatchQueue(label: "com.zm.menubarplayer.applescript")
    private var watchdog: Timer?
    private var retryTimer: Timer?
    private var pollGeneration = 0
    /// Script executions still running or queued on the serial queue.
    private let scriptRuns = OSAllocatedUnfairLock(initialState: 0)

    private var bundleID: String {
        switch id {
        case .spotify: "com.spotify.client"
        case .appleMusic: "com.apple.Music"
        case .swinsian: "com.swinsian.Swinsian"
        default: ""
        }
    }

    /// In-process running check, so an idle app costs no AppleScript at
    /// all and can never surface as a spurious error.
    private var isAppRunning: Bool {
        NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == bundleID }
    }

    private var knownPaths: [String] {
        switch id {
        case .spotify: ["/Applications/Spotify.app", "\(NSHomeDirectory())/Applications/Spotify.app"]
        case .appleMusic: ["/System/Applications/Music.app", "/Applications/Music.app"]
        case .swinsian: ["/Applications/Swinsian.app", "\(NSHomeDirectory())/Applications/Swinsian.app"]
        default: []
        }
    }

    /// Only Spotify stores a user-picked app path; Music ships with macOS,
    /// so the native routes cannot miss it.
    private var storedPathKey: String? { id == .spotify ? "spotifyAppPath" : nil }

    override init(id: SourceID) {
        super.init(id: id)
    }

    override func didStop() {
        watchdog?.invalidate()
        watchdog = nil
        retryTimer?.invalidate()
        retryTimer = nil
    }

    override func send(_ command: PlaybackCommand) {
        guard running, isAppRunning, let target = resolveTarget() else { return }
        var script: String
        switch command {
        case .playPause:
            script = "tell application \(target) to playpause"
        case .play:
            script = "tell application \(target) to play"
        case .pause:
            script = "tell application \(target) to pause"
        case .stop:
            script = id == .spotify ? "tell application \(target) to pause" : "tell application \(target) to stop"
        case .next:
            script = "tell application \(target) to next track"
        case .previous:
            script = "tell application \(target) to previous track"
        case .seek(let seconds):
            let clamped = min(max(0, seconds), 86_400_000)
            script = "tell application \(target) to set player position to \(clamped)"
        case .seekRelative, .playAtPosition:
            return
        case .setShuffle(let on):
            if id == .spotify {
                script = "tell application \(target) to set shuffling to \(on)"
            } else if id == .swinsian {
                script = "tell application \(target) to set shuffle to \(on ? "track shuffle" : "none")"
            } else {
                script = "tell application \(target) to set shuffle enabled to \(on)"
            }
        case .setRepeat(let mode):
            script = Self.repeatScript(mode: mode, id: id, target: target)
        }
        script = "with timeout of 5 seconds\n" + script + "\nend timeout"
        let token = lifecycle
        run(script) { [weak self] output, errorCode in
            guard let self, self.isActive(token) else { return }
            self.report(errorCode: errorCode)
            _ = output
        }
        pollSoon(after: .milliseconds(400), token: token)
    }

    // MARK: - Locating the app

    /// The AppleScript fragment that names the app bundle, or nil when no
    /// native route found it. Never prompts.
    private func resolveTarget() -> String? {
        if let key = storedPathKey,
           let stored = UserDefaults.standard.string(forKey: key),
           Self.isVerifiedSpotifyPath(stored) {
            return Self.applicationExpression(forBundleID: bundleID)
        }
        if NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil {
            return Self.applicationExpression(forBundleID: bundleID)
        }
        let files = FileManager.default
        for path in knownPaths where files.fileExists(atPath: path) {
            return Self.applicationExpression(forBundleID: bundleID)
        }
        return nil
    }

    /// A stored/picked path counts only when it really is Spotify: wrong
    /// bundle, missing file, or control characters in the path all fall
    /// through to the native routes instead of shadowing them forever.
    nonisolated static func isVerifiedSpotifyPath(_ path: String) -> Bool {
        guard !path.contains("\n"), !path.contains("\r") else { return false }
        guard FileManager.default.fileExists(atPath: path) else { return false }
        return Bundle(url: URL(fileURLWithPath: path))?.bundleIdentifier == "com.spotify.client"
    }

    /// Mirrors resolveTarget's spotify routes without prompting: stored
    /// verified path, LaunchServices lookup, then the known locations.
    /// Reads UserDefaults directly so Settings edits are seen immediately.
    static var isSpotifyLocated: Bool {
        if let stored = UserDefaults.standard.string(forKey: "spotifyAppPath"),
           isVerifiedSpotifyPath(stored) {
            return true
        }
        if NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.spotify.client") != nil {
            return true
        }
        let files = FileManager.default
        return ["/Applications/Spotify.app", "\(NSHomeDirectory())/Applications/Spotify.app"]
            .contains { files.fileExists(atPath: $0) }
    }

    /// Bundle-id references neither launch the app nor fail while it is
    /// idle. POSIX-file references do the opposite: they throw -1728
    /// ("Can't get application") until the app is already running,
    /// verified live against Music on macOS 27.2.
    nonisolated static func applicationExpression(forBundleID bundleID: String) -> String {
        "application id \"\(bundleID)\""
    }

    nonisolated static func repeatScript(mode: RepeatMode, id: SourceID, target: String) -> String {
        switch id {
        case .swinsian:
            let single = mode == .one
            let queue = mode == .all
            return "tell application \(target)\nset repeat single to \(single)\nset repeat queue to \(queue)\nend tell"
        case .spotify:
            // Spotify's repeating property is boolean: it cannot distinguish
            // repeat-one from repeat-all, so .all and .one both set true.
            // nextRepeatMode treats either on state as toggling off, and
            // repeatMode reads true back as .all.
            let on = mode != .off
            return "tell application \(target) to set repeating to \(on)"
        default:
            let word = mode == .one ? "one" : mode == .all ? "all" : "off"
            return "tell application \(target) to set song repeat to \(word)"
        }
    }

    /// Spotify only reports and sets boolean repeat, so its cycle is
    /// off <-> all instead of off -> all -> one -> off.
    nonisolated static func nextRepeatMode(_ current: RepeatMode, id: SourceID?) -> RepeatMode {
        if id == .spotify {
            return current == .off ? .all : .off
        }
        return current == .off ? .all : current == .all ? .one : .off
    }

    nonisolated static func repeatMode(id: SourceID, fields: [String: String]) -> RepeatMode? {
        if id == .swinsian {
            let single = fields["repeatsingle"]
            let queue = fields["repeatqueue"]
            if single == "true" { return .one }
            if queue == "true" { return .all }
            if single != nil || queue != nil { return .off }
            return nil
        }
        guard let rep = fields["repeat"] else { return nil }
        switch rep {
        case "track", "one": return .one
        case "context", "all", "true": return .all
        case "off", "false": return .off
        default: return nil
        }
    }

    /// The native Finder picker via beginModal: the run loop keeps running,
    /// so at launch it never freezes the menu bar item. The completion
    /// receives the chosen path only when its bundle identifier really
    /// is Spotify. panel.begin runs the panel modally without blocking the
    /// run loop the way runModal does.
    static func chooseSpotifyApp(completion: @escaping (String?) -> Void) {
        presentSpotifyPanel { path in completion(path) }
    }

    private static func presentSpotifyPanel(completion: @escaping (String?) -> Void) {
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
        panel.begin { response in
            guard response == .OK, let url = panel.url else {
                completion(nil)
                return
            }
            completion(isVerifiedSpotifyPath(url.path) ? url.path : nil)
        }
    }

    // MARK: - Reading

    override func pollOnce(token: Int) async {
        guard let target = resolveTarget() else {
            publish(nil)
            return
        }
        guard isAppRunning else {
            publish(nil)
            return
        }
        let script = readScript(for: target)
        // A hung target app must not wedge polling forever: after 8s
        // publish idle and release single-flight, then retry once shortly
        // after so a finished hung script does not leave the source stuck.
        pollGeneration += 1
        let generation = pollGeneration
        watchdog?.invalidate()
        retryTimer?.invalidate()
        retryTimer = nil
        let watchdog = Timer(timeInterval: 8, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isActive(token), self.pollGeneration == generation else { return }
                self.watchdog = nil
                self.publish(nil)
                self.reportError("\(self.id.displayName) is not responding.")
                self.releaseInFlightPoll(token: token)
                self.scheduleRetry(token: token)
            }
        }
        RunLoop.main.add(watchdog, forMode: .common)
        self.watchdog = watchdog
        scriptRuns.withLock { $0 += 1 }
        let runs = scriptRuns
        let (output, errorCode) = await withCheckedContinuation { continuation in
            queue.async {
                let result = AppleScriptSource.executeDetailed(script)
                runs.withLock { $0 -= 1 }
                continuation.resume(returning: result)
            }
        }
        guard isActive(token), pollGeneration == generation else { return }
        watchdog.invalidate()
        self.watchdog = nil
        retryTimer?.invalidate()
        retryTimer = nil
        report(errorCode: errorCode)
        if errorCode == nil {
            consume(output)
        } else {
            publish(nil)
        }
    }

    private func scheduleRetry(token: Int) {
        retryTimer?.invalidate()
        let timer = Timer(timeInterval: 2, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isActive(token) else { return }
                // Never queue a retry behind two scripts that may still be
                // hung; check again instead of piling up on the serial queue.
                guard self.scriptRuns.withLock({ $0 }) < 2 else {
                    self.scheduleRetry(token: token)
                    return
                }
                self.retryTimer = nil
                self.poll()
            }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        retryTimer = timer
    }

    private func run(_ script: String, then completion: @escaping (String?, Int?) -> Void) {
        queue.async {
            let (output, errorCode) = AppleScriptSource.executeDetailed(script)
            Task { @MainActor in completion(output, errorCode) }
        }
    }

    private func report(errorCode: Int?) {
        guard let errorCode else {
            reportError(nil)
            return
        }
        if errorCode == -1743 {
            reportError("Automation permission denied. Allow MenuBarPlayer in System Settings > Privacy & Security > Automation.")
        } else {
            reportError("\(displayNameForError) isn't responding (error \(errorCode)).")
        }
    }

    private var displayNameForError: String {
        switch id {
        case .spotify: "Spotify"
        case .swinsian: "Swinsian"
        default: "Apple Music"
        }
    }

    /// Swinsian exposes its playback queue ("tracks of playback queue"),
    /// but no clean jump command, so rows are display-only. Fetched on
    /// demand only; the queue can be huge and must not slow the poll.
    func fetchQueue(completion: @escaping ([QueueItem]) -> Void) {
        guard id == .swinsian, running, isAppRunning, let target = resolveTarget() else {
            completion([])
            return
        }
        var script = "tell application \(target)\nwith timeout of 10 seconds\n"
        script += "set qs to tracks of playback queue\nset n to count of qs\nif n > 200 then set n to 200\nset out to \"\"\n"
        script += "repeat with i from 1 to n\nset t to item i of qs\nset out to out & \"q:\" & my cleanText(name of t) & tab & my cleanText(artist of t) & linefeed\nend repeat\nreturn out\nend timeout\nend tell\n" + Self.cleanTextHandler
        let token = lifecycle
        run(script) { [weak self] output, _ in
            guard let self, self.running, self.lifecycle == token, let output else {
                completion([])
                return
            }
            completion(Self.parseSwinsianQueue(
                output,
                currentTitle: lastState.track?.title,
                currentArtist: lastState.track?.artist
            ))
        }
    }

    nonisolated static func parseSwinsianQueue(
        _ output: String,
        currentTitle: String?,
        currentArtist: String?
    ) -> [QueueItem] {
        var currentMarked = false
        var items: [QueueItem] = []
        for line in output.split(separator: "\n", omittingEmptySubsequences: true) {
            guard line.hasPrefix("q:") else { continue }
            let rest = line.dropFirst(2)
            let parts = rest.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            let title = parts.first.map(String.init) ?? ""
            let artist = parts.count > 1 ? String(parts[1]) : ""
            let isCurrent = !currentMarked && title == currentTitle && artist == currentArtist
            if isCurrent { currentMarked = true }
            items.append(QueueItem(position: items.count, title: title, artist: artist, isCurrent: isCurrent))
        }
        return items
    }

    // Wiped once per launch: Music writes one artwork file per track and
    // never removes them, so a persistent directory grows without bound.
    nonisolated private static let musicArtworkDirectory: URL = {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MenuBarPlayerMusicArtwork", isDirectory: true)
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }()

    nonisolated static func appleScriptLiteral(_ value: String) -> String {
        "\"" + value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            + "\""
    }

    private nonisolated static func executeDetailed(_ source: String) -> (String?, Int?) {
        guard let script = NSAppleScript(source: source) else { return (nil, -1) }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        if let errorCode = error?[NSAppleScript.errorNumber] as? Int {
            return (nil, errorCode)
        }
        return (result.stringValue, nil)
    }

    private func readScript(for target: String) -> String {
        Self.readScript(id: id, target: target)
    }

    nonisolated static let cleanTextHandler = """
    on cleanText(txt)
        set txt to txt as text
        set savedDelims to AppleScript's text item delimiters
        set AppleScript's text item delimiters to {return, linefeed}
        set pieces to text items of txt
        set AppleScript's text item delimiters to " "
        set txt to pieces as text
        set AppleScript's text item delimiters to savedDelims
        return txt
    end cleanText
    """

    nonisolated static func readScript(id: SourceID, target: String) -> String {
        switch id {
        case .spotify:
            return """
            tell application \(target)
                with timeout of 5 seconds
                set s to (player state as text)
                if s is "stopped" then return "state:stopped"
                try
                    set t to current track
                on error
                    return "state:stopped"
                end try
                set shuf to ""
                try
                    set shuf to (shuffling as text)
                end try
                set rep to ""
                try
                    set rep to (repeating as text)
                end try
                return "state:" & s & linefeed & "title:" & my cleanText(name of t) & linefeed & "artist:" & my cleanText(artist of t) & linefeed & "album:" & my cleanText(album of t) & linefeed & "duration:" & ((duration of t) / 1000 as text) & linefeed & "position:" & (player position as text) & linefeed & "artwork:" & my cleanText(artwork url of t) & linefeed & "shuffle:" & shuf & linefeed & "repeat:" & rep
                end timeout
            end tell
            """ + "\n" + cleanTextHandler
        case .appleMusic:
            let artworkPrefix = Self.appleScriptLiteral(Self.musicArtworkDirectory.path + "/")
            return """
            tell application \(target)
                with timeout of 5 seconds
                set s to (player state as text)
                if s is "stopped" then return "state:stopped"
                try
                    set t to current track
                on error
                    return "state:stopped"
                end try
                set shuf to ""
                try
                    set shuf to (shuffle enabled as text)
                end try
                set rep to ""
                try
                    set rep to (song repeat as text)
                end try
                set loc to ""
                try
                    set loc to POSIX path of (location of t)
                end try
                set artfile to ""
                try
                    if (count of artworks of t) > 0 then
                        set artExt to ".png"
                        if (format of artwork 1 of t) is JPEG picture then set artExt to ".jpg"
                        set artPath to \(artworkPrefix) & (persistent ID of t) & artExt
                        set f to open for access POSIX file artPath with write permission
                        if (get eof f) is 0 then
                            write (get raw data of artwork 1 of t) to f
                        end if
                        close access f
                        set artfile to artPath
                    end if
                on error
                    try
                        close access f
                    end try
                end try
                return "state:" & s & linefeed & "title:" & my cleanText(name of t) & linefeed & "artist:" & my cleanText(artist of t) & linefeed & "album:" & my cleanText(album of t) & linefeed & "duration:" & ((duration of t) as text) & linefeed & "position:" & (player position as text) & linefeed & "shuffle:" & shuf & linefeed & "repeat:" & rep & linefeed & "path:" & my cleanText(loc) & linefeed & "artworkfile:" & my cleanText(artfile)
                end timeout
            end tell
            """ + "\n" + cleanTextHandler
        case .swinsian:
            return """
            tell application \(target)
                with timeout of 5 seconds
                set s to (player state as text)
                if s is "stopped" then return "state:stopped"
                try
                    set t to current track
                on error
                    return "state:stopped"
                end try
                set shuf to ""
                try
                    set shuf to (shuffle as text)
                end try
                set rq to ""
                try
                    set rq to (repeat queue as text)
                end try
                set rs to ""
                try
                    set rs to (repeat single as text)
                end try
                set loc to ""
                try
                    set loc to POSIX path of (location of t)
                end try
                return "state:" & s & linefeed & "title:" & my cleanText(name of t) & linefeed & "artist:" & my cleanText(artist of t) & linefeed & "album:" & my cleanText(album of t) & linefeed & "duration:" & ((duration of t) as text) & linefeed & "position:" & (player position as text) & linefeed & "shuffle:" & shuf & linefeed & "repeatqueue:" & rq & linefeed & "repeatsingle:" & rs & linefeed & "path:" & my cleanText(loc)
                end timeout
            end tell
            """ + "\n" + cleanTextHandler
        case .mpd, .mediaRemote, .mpv, .vlc, .jellyfin, .plexamp, .iina, .kodi, .jriver, .foobar, .lyrion, .emby:
            return ""
        }
    }

    private func consume(_ output: String?) {
        guard let output,
              let state = Self.parseState(
                  output,
                  id: id,
                  bundleID: bundleID,
                  now: Date(),
                  previous: lastState
              ) else {
            publish(nil)
            return
        }
        publish(state)
    }

    nonisolated static func parseState(
        _ output: String,
        id: SourceID,
        bundleID: String,
        now: Date,
        previous: PlaybackState
    ) -> PlaybackState? {
        guard !output.isEmpty else { return nil }

        // First occurrence wins: a newline inside track metadata cannot
        // forge later fields such as a fake "state:playing" line. readScript
        // also replaces newlines in every emitted metadata field.
        var fields: [String: String] = [:]
        for line in output.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[line.startIndex..<colon])
            if fields[key] == nil {
                fields[key] = String(line[line.index(after: colon)...])
            }
        }

        let statusWord = fields["state"] ?? "stopped"
        let status: PlaybackStatus
        switch statusWord {
        case "playing": status = .playing
        case "paused": status = .paused
        default: status = .stopped
        }

        guard status != .stopped, let title = fields["title"], !title.isEmpty else {
            return nil
        }

        let artwork = fields["artwork"].flatMap { $0.isEmpty ? nil : URL(string: $0) }
            ?? fields["artworkfile"].flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : nil }
        let track = Track(
            title: title,
            artist: fields["artist"] ?? "",
            album: fields["album"] ?? "",
            duration: fields["duration"].flatMap(Double.init),
            artworkURL: artwork,
            localPath: fields["path"].flatMap { $0.hasPrefix("/") ? $0 : nil }
        )
        var state = PlaybackState(
            track: track,
            status: status,
            position: fields["position"].flatMap(Double.init) ?? 0,
            updatedAt: now,
            sourceBundleIdentifier: bundleID
        )
        if let shuf = fields["shuffle"] {
            if shuf == "true" || shuf == "track shuffle" || shuf == "album shuffle" { state.shuffle = true }
            else if shuf == "false" || shuf == "none" { state.shuffle = false }
        }
        if let mode = repeatMode(id: id, fields: fields) {
            state.repeatMode = mode
        }
        // A playing position is fresh at poll time and must carry a fresh
        // timestamp so relative seeks extrapolate from now. A paused
        // position does not advance, so keep its original timestamp.
        if state.track == previous.track, state.status == previous.status, state.status != .playing {
            state.updatedAt = previous.updatedAt
        }
        return state
    }

    override func stateForPublication(_ state: PlaybackState?) -> PlaybackState? {
        guard let state else {
            pollInterval = 5
            return nil
        }
        pollInterval = state.track == nil ? 5 : 2
        return state
    }
}