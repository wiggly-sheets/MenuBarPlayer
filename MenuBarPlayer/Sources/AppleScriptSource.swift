import AppKit
import Foundation
import UniformTypeIdentifiers

/// Reads and drives Spotify or Apple Music through AppleScript.
///
/// The app is located natively, in order: the path the user picked once in
/// the Finder picker (Spotify only, and only when its bundle identifier is
/// verified), LaunchServices by bundle identifier, then the known install
/// paths. Only when every native route fails does a native NSOpenPanel ask
/// the user to pick the .app bundle; cancelling it once dismisses the
/// automatic prompt for good (the Settings button always works). The panel
/// is shown with beginModal, never runModal, so polling never blocks the
/// main actor. Looking the app up by name alone is avoided because macOS
/// answers a miss with its own "Where is Spotify?" dialog.
///
/// The first poll asks macOS for permission to control the app, which the
/// user grants once in the automation prompt. Denial is reported through
/// onError instead of failing silently.
@MainActor
final class AppleScriptSource: PlaybackSource {
    let id: SourceID
    var onUpdate: ((PlaybackState?) -> Void)?
    var onError: ((String?) -> Void)?
    var supportsQueue: Bool { id == .swinsian }

    private let queue = DispatchQueue(label: "com.zm.menubarplayer.applescript")
    private var timer: Timer?
    private var watchdog: Timer?
    private var polling = false
    private var running = false
    private var panelShowing = false
    private var generation = 0
    private var lifecycle = 0
    private var lastState = PlaybackState.idle
    private var pollInterval: TimeInterval = 2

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

    /// Only Spotify gets the picker fallback: Music ships with macOS, so
    /// the native routes cannot miss it.
    private var allowsPanel: Bool { id == .spotify }
    private var storedPathKey: String? { id == .spotify ? "spotifyAppPath" : nil }
    private var pickerDismissedKey: String? { id == .spotify ? "spotifyPickerDismissed" : nil }

    init(id: SourceID) {
        self.id = id
    }

    func start() {
        guard !running else { return }
        running = true
        lifecycle += 1
        schedulePoll(after: 0)
    }

    private func schedulePoll(after delay: TimeInterval? = nil) {
        timer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: delay ?? pollInterval, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.running else { return }
                self.poll()
                self.schedulePoll()
            }
        }
        timer.tolerance = 0.3
        self.timer = timer
    }

    func stop() {
        running = false
        lifecycle += 1
        generation += 1
        timer?.invalidate()
        timer = nil
        watchdog?.invalidate()
        watchdog = nil
        polling = false
    }

    func send(_ command: PlaybackCommand) {
        guard running, isAppRunning, let target = resolveTarget(allowPrompt: false) else { return }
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
        let gen = generation
        run(script) { [weak self] output, errorCode in
            guard let self, self.running, self.generation == gen else { return }
            self.report(errorCode: errorCode)
            _ = output
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            guard running, generation == gen else { return }
            poll()
        }
    }

    // MARK: - Locating the app

    /// The AppleScript fragment that names the app bundle, or nil when no
    /// native route found it. Never prompts by itself beyond the one-shot
    /// automatic picker described above.
    private func resolveTarget(allowPrompt: Bool) -> String? {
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
        if allowPrompt, allowsPanel, !panelShowing, !pickerDismissed {
            showPicker(auto: true)
        }
        return nil
    }

    private var pickerDismissed: Bool {
        guard let key = pickerDismissedKey else { return true }
        return UserDefaults.standard.bool(forKey: key)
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
    /// Reads UserDefaults directly because the auto picker writes there
    /// behind Settings' back.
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

    private func showPicker(auto: Bool) {
        panelShowing = true
        let panelGeneration = generation
        Self.presentSpotifyPanel { [weak self] path in
            Task { @MainActor in
                guard let self else { return }
                self.panelShowing = false
                guard self.generation == panelGeneration else { return }
                if let path, let key = self.storedPathKey {
                    UserDefaults.standard.set(path, forKey: key)
                    if let dismissed = self.pickerDismissedKey {
                        UserDefaults.standard.set(false, forKey: dismissed)
                    }
                    self.poll()
                } else if auto, let dismissed = self.pickerDismissedKey {
                    // Cancelled (or wrong app picked): never nag again;
                    // the Settings button stays available.
                    UserDefaults.standard.set(true, forKey: dismissed)
                }
            }
        }
    }

    // MARK: - Reading

    private func poll() {
        guard running, !polling else { return }
        guard let target = resolveTarget(allowPrompt: true) else {
            publish(nil)
            return
        }
        guard isAppRunning else {
            publish(nil)
            return
        }
        polling = true
        generation += 1
        let gen = generation
        let script = readScript(for: target)
        queue.async { [weak self] in
            let (output, errorCode) = AppleScriptSource.executeDetailed(script)
            Task { @MainActor in
                guard let self, self.running, self.generation == gen else { return }
                self.polling = false
                self.watchdog?.invalidate()
                self.watchdog = nil
                self.report(errorCode: errorCode)
                if errorCode == nil {
                    self.consume(output)
                }
            }
        }
        // A hung target app must not wedge polling forever: after 8s
        // publish idle but hold single-flight, so polls cannot pile up
        // behind the blocked script on the serial queue.
        watchdog?.invalidate()
        watchdog = Timer.scheduledTimer(withTimeInterval: 8, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.generation == gen else { return }
                self.publish(nil)
                self.onError?("\(self.id.displayName) is not responding.")
            }
        }
    }

    private func run(_ script: String, then completion: @escaping (String?, Int?) -> Void) {
        queue.async {
            let (output, errorCode) = AppleScriptSource.executeDetailed(script)
            Task { @MainActor in completion(output, errorCode) }
        }
    }

    private func report(errorCode: Int?) {
        guard let errorCode else {
            onError?(nil)
            return
        }
        if errorCode == -1743 {
            onError?("Automation permission denied. Allow MenuBarPlayer in System Settings > Privacy & Security > Automation.")
        } else {
            onError?("\(displayNameForError) isn't responding (error \(errorCode)).")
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
        guard id == .swinsian, running, isAppRunning, let target = resolveTarget(allowPrompt: false) else {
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

    nonisolated private static let musicArtworkDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent("MenuBarPlayerMusicArtwork", isDirectory: true)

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
        if id == .appleMusic {
            try? FileManager.default.createDirectory(at: Self.musicArtworkDirectory, withIntermediateDirectories: true)
        }
        return Self.readScript(id: id, target: target)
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
                    set loc to (path of t as text)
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

    private func publish(_ state: PlaybackState?) {
        guard let state else {
            pollInterval = 5
            if lastState != .idle {
                lastState = .idle
                onUpdate?(nil)
            }
            return
        }
        pollInterval = state.track == nil ? 5 : 2
        let changed = state != lastState
        lastState = state
        if changed { onUpdate?(state) }
    }
}