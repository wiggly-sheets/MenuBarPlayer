import AppKit
import SwiftUI

@MainActor
final class MenuBarFontPanel: NSObject {
    static let shared = MenuBarFontPanel()
    private var onChange: ((String, Int) -> Void)?

    func present(fontName: String, size: Int, onChange: @escaping (String, Int) -> Void) {
        self.onChange = onChange
        let font = MenuBarTypography.font(fontName: fontName, size: size)
        let manager = NSFontManager.shared
        manager.target = self
        manager.setSelectedFont(font, isMultiple: false)
        NSFontPanel.shared.setPanelFont(font, isMultiple: false)
        NSFontPanel.shared.orderFront(nil)
    }

    @objc private func changeFont(_ sender: NSFontManager) {
        guard let font = sender.selectedFont else { return }
        onChange?(font.fontName, Int(font.pointSize.rounded()))
    }
}

/// Settings window: tabbed pages for behavior, menu bar composition,
/// popover and playback sources. Tabs keep each page short and let
/// every Form scroll on its own instead of one long screen.
struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var coordinator: Coordinator

    @State private var recordingTarget: String?
    @State private var shortcutMonitor: Any?

    private var recordingShortcut: Bool { recordingTarget != nil }
    @State private var mpdPasswordDraft = ""
    @State private var vlcPasswordDraft = ""
    @State private var jellyfinTokenDraft = ""
    @State private var plexampTokenDraft = ""
    @State private var embyTokenDraft = ""
    @State private var kodiPasswordDraft = ""
    @State private var beefwebInstallMessage: String?
    @State private var jriverPasswordDraft = ""

    var body: some View {
        TabView {
            behaviorTab
                .tabItem { Label("Behavior", systemImage: "gearshape") }
            menuBarTab
                .tabItem { Label("Menu Bar", systemImage: "menubar.rectangle") }
            popoverTab
                .tabItem { Label("Popover", systemImage: "macwindow") }
            hotkeysTab
                .tabItem { Label("Hotkeys", systemImage: "keyboard") }
            sourcesTab
                .tabItem { Label("Sources", systemImage: "music.note.list") }
        }
        .frame(width: 520)
        .onDisappear { stopShortcutRecording() }
        .onAppear { mpdPasswordDraft = MPDKeychain.password() ?? ""; vlcPasswordDraft = VLCKeychain.password() ?? ""; jellyfinTokenDraft = JellyfinKeychain.token() ?? ""; kodiPasswordDraft = KodiKeychain.password() ?? ""; jriverPasswordDraft = JRiverKeychain.password() ?? ""; embyTokenDraft = EmbyKeychain.token() ?? ""; plexampTokenDraft = PlexampKeychain.token() ?? "" }
    }


    private func toggleHiddenControl(_ control: TransportControl) {
        if settings.hiddenPopoverControls.contains(control) {
            settings.hiddenPopoverControls.removeAll { $0 == control }
        } else {
            settings.hiddenPopoverControls.append(control)
        }
    }

    private func popoverControlButton(_ control: TransportControl) -> some View {
        let hidden = settings.hiddenPopoverControls.contains(control)
        let index = settings.popoverControls.firstIndex(of: control) ?? 0
        return Button {
            toggleHiddenControl(control)
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(.secondary.opacity(0.15))
                    .frame(width: 44, height: 36)
                Image(systemName: control.symbolName)
                    .font(.system(size: 16, weight: .medium))
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(hidden ? Color.secondary : Color.primary)
        .opacity(hidden ? 0.35 : 1)
        .grayscale(hidden ? 1 : 0)
        .draggable(control.rawValue)
        .dropDestination(for: String.self) { items, _ in
            guard let raw = items.first else { return false }
            return dropControl(raw, onto: control)
        }
        .focusable()
        .focusEffectDisabled()
        .onMoveCommand { direction in
            switch direction {
            case .left: moveControl(control, by: -1)
            case .right: moveControl(control, by: 1)
            default: break
            }
        }
        .contextMenu {
            Button("Move Left") { moveControl(control, by: -1) }
                .disabled(index == 0)
            Button("Move Right") { moveControl(control, by: 1) }
                .disabled(index >= settings.popoverControls.count - 1)
        }
        .help(control.displayName + (hidden ? " (hidden — click to show)" : " (click to hide)"))
        .accessibilityLabel(control.displayName)
        .accessibilityValue(hidden ? "Hidden" : "Shown")
        .accessibilityAction(named: "Move Left") { moveControl(control, by: -1) }
        .accessibilityAction(named: "Move Right") { moveControl(control, by: 1) }
    }

    private func dropControl(_ raw: String, onto control: TransportControl) -> Bool {
        guard let dropped = TransportControl(rawValue: raw), dropped != control,
              let from = settings.popoverControls.firstIndex(of: dropped),
              let to = settings.popoverControls.firstIndex(of: control) else { return false }
        var controls = settings.popoverControls
        controls.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        settings.popoverControls = controls
        return true
    }

    private func moveControl(_ control: TransportControl, by offset: Int) {
        guard let from = settings.popoverControls.firstIndex(of: control) else { return }
        let to = from + offset
        guard settings.popoverControls.indices.contains(to) else { return }
        var controls = settings.popoverControls
        controls.swapAt(from, to)
        settings.popoverControls = controls
    }

    private var behaviorTab: some View {
        Form {
            Toggle("Launch at login", isOn: $settings.launchAtLogin)
                .help("Opens MenuBarPlayer automatically when you log in, so the menu bar item (or your shortcut) is ready without launching it by hand.")
            if let launchAtLoginError = settings.launchAtLoginError {
                Label(launchAtLoginError, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.primary)
            }
            Toggle("Show menu bar item", isOn: $settings.showMenuBarItem)
                .help("Turn off to remove the item from the menu bar entirely. Open the popover with your shortcut in Settings > Hotkeys instead.")
            Toggle("Hide menu bar item when no track is loaded", isOn: $settings.autoHide)
                .help("Reopen MenuBarPlayer from Finder or Launchpad to reach Settings while the item is hidden.")
            Picker("Menu bar click action", selection: $settings.statusClickAction) {
                ForEach(StatusClickAction.allCases) { action in
                    Text(action.displayName).tag(action)
                }
            }
            .help("What clicking the menu bar item does. Play / pause and Open source app fall back to opening the popover when nothing is playing.")
            Toggle("Scroll on menu bar item changes volume", isOn: $settings.scrollWheelVolume)
                .help("Scroll while hovering the menu bar item to change system volume.")
            Toggle("Notify on track change", isOn: $settings.notificationsEnabled)
                .help("Posts a notification with the song and album cover when the track changes.")
        }
        .formStyle(.grouped)
    }

    private var menuBarTab: some View {
        Form {
            Section("Elements") {
                Toggle("Cover art", isOn: $settings.showArtwork)
                    .help("Every element can be combined freely with the others. With everything off, the item shows a waveform symbol.")
                Toggle("Title text", isOn: $settings.showTitle)
                Toggle("Song title", isOn: $settings.showSongTitle)
                    .disabled(!settings.showTitle)
                Toggle("Artist", isOn: $settings.showArtist)
                    .disabled(!settings.showTitle)
                Toggle("Album", isOn: $settings.showAlbum)
                    .disabled(!settings.showTitle)
                Toggle("Transport controls", isOn: $settings.showControls)
            }
            Section("Hover tooltip") {
                Toggle("Show tooltip on hover", isOn: $settings.showHoverTooltip)
                Toggle("Song title", isOn: $settings.hoverShowSongTitle)
                    .disabled(!settings.showHoverTooltip)
                Toggle("Album", isOn: $settings.hoverShowAlbum)
                    .disabled(!settings.showHoverTooltip)
                Toggle("Artist", isOn: $settings.hoverShowArtist)
                    .disabled(!settings.showHoverTooltip)
            }
            Section("Title") {
                Toggle("Scroll long titles", isOn: $settings.marquee)
                    .disabled(!settings.showTitle)
                HStack {
                    Text("Title width")
                    Slider(value: Binding(get: { Double(settings.titleWidth) }, set: { settings.titleWidth = Int($0) }), in: 90...280, step: 10)
                    Text("\(settings.titleWidth) pt")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .disabled(!settings.showTitle)
                .help("Maximum width the track title in the menu bar can grow to. Short titles shrink to fit.")
                HStack {
                    Text("Font")
                    Spacer()
                    Button(MenuBarTypography.displayName(settings.menuBarFontName)) {
                        MenuBarFontPanel.shared.present(
                            fontName: settings.menuBarFontName,
                            size: settings.menuBarFontSize
                        ) { name, size in
                            settings.menuBarFontName = name
                            settings.menuBarFontSize = min(18, max(9, size))
                        }
                    }
                    .disabled(!settings.showTitle)
                    .help("Pick any installed font with the macOS Fonts panel. Only applies while Title text is on.")
                }
                HStack {
                    Text("Font size")
                    Slider(value: Binding(get: { Double(settings.menuBarFontSize) }, set: { settings.menuBarFontSize = Int($0) }), in: 9...18, step: 1)
                    Text("\(settings.menuBarFontSize) pt")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .disabled(!settings.showTitle)
                .help("Size of the track title in the menu bar, 9 to 18 pt. Larger sizes take more of the 22 pt menu bar height. Only applies while Title text is on.")
            }
            Section("Visualizer") {
                Toggle("Menu bar visualizer", isOn: $settings.menuBarVisualizer)
                Picker("Style", selection: $settings.menuBarVisualizerStyle) {
                    ForEach(VisualizerStyle.allCases.filter { $0 != .pulsar }) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                .disabled(!settings.menuBarVisualizer)
                .help("Capsule bars, retro LED columns, a wave, or mirrored bars. Uses the live spectrum, synthesized motion when the audio tap is idle.")
                Picker("Color", selection: $settings.menuBarTintMode) {
                    ForEach(VisualizerTintMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .disabled(!settings.menuBarVisualizer || !settings.menuBarVisualizerStyle.usesTint)
                .help("Color for Spectrum, Mirror, Wave, Orbit, Scope, Vinyl, Helix, Shell and Pulsar. Retro keeps its green, yellow and red segments; Aurora, Lava Lamp, Fireflies and Orb keep their own colors. Cover art uses the album's dominant color. Accent follows the popover accent color.")
                if settings.menuBarTintMode == .custom, settings.menuBarVisualizerStyle.usesTint {
                    ColorPicker("Custom color", selection: Binding(
                        get: { AppSettings.pickerColor(fromHex: settings.menuBarCustomHex) },
                        set: { settings.menuBarCustomHex = AppSettings.hexString($0) }
                    ))
                    .disabled(!settings.menuBarVisualizer)
                }
            }
            Section("When Paused") {
                Picker("Show", selection: $settings.pausedMenuBarDisplay) {
                    ForEach(PausedMenuBarDisplay.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .help("What the menu bar item shows while paused or nothing is playing. Hide item still leaves the popover shortcut and Dock reopen working.")
            }
        }
        .formStyle(.grouped)
    }

    private var popoverTab: some View {
        Form {
            Picker("Material", selection: $settings.popoverMaterial) {
                ForEach(PopoverMaterial.allCases) { material in
                    Text(material.displayName).tag(material)
                }
            }
            .pickerStyle(.segmented)
            .help("Glass is the macOS 26 default. Translucent is the older frosted material. Solid is an opaque window-colored background.")
            Toggle("Tint from artwork", isOn: $settings.adaptiveTint)
                .help("Tints the popover surface from the album cover. Works with every material; grey covers tint only faintly.")
            Toggle("Scroll long song title", isOn: $settings.popoverMarquee)
                .help("Scrolls a song title that is too wide for the popover instead of truncating it at the end.")
            Picker("Time display", selection: $settings.timeDisplayMode) {
                ForEach(TimeDisplayMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .help("Elapsed counts up from zero. Remaining counts down from the track length. Tap to toggle starts elapsed and flips when you click the time.")
            Text("Popover controls")
                .help("Drag controls, or use Move Left and Move Right, to change their order. Click a control to show or hide it; greyed controls will not appear.")
            HStack(spacing: 8) {
                ForEach(settings.popoverControls, id: \.self) { control in
                    popoverControlButton(control)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Section("Visualizer") {
                Toggle("Popover visualizer", isOn: $settings.popoverVisualizer)
                Picker("Style", selection: $settings.popoverVisualizerStyle) {
                    ForEach(VisualizerStyle.allCases.filter { $0 != .pulsar }) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                .disabled(!settings.popoverVisualizer)
                .help("Style for the visualizer inside the popover, independent of the menu bar visualizer.")
                Picker("Color", selection: $settings.popoverTintMode) {
                    ForEach(VisualizerTintMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .disabled(!settings.popoverVisualizer || !settings.popoverVisualizerStyle.usesTint)
                .help("Color for Spectrum, Mirror, Wave, Orbit, Scope, Vinyl, Helix, Shell and Pulsar in the popover. Retro keeps its green, yellow and red segments; Aurora, Lava Lamp, Fireflies and Orb keep their own colors.")
                if settings.popoverTintMode == .custom, settings.popoverVisualizerStyle.usesTint {
                    ColorPicker("Custom color", selection: Binding(
                        get: { AppSettings.pickerColor(fromHex: settings.popoverCustomHex) },
                        set: { settings.popoverCustomHex = AppSettings.hexString($0) }
                    ))
                    .disabled(!settings.popoverVisualizer)
                }
            }
            Section("Seek Bar") {
                Picker("Seek bar style", selection: $settings.seekBarStyle) {
                    ForEach(SeekBarStyle.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                .help("Flat is a plain slider. Waveform and Blocks draw peaks decoded from the local file when the source provides a path (mpv, IINA, VLC, Kodi and MPD on this Mac, Music, Swinsian, Beefweb); otherwise peaks recorded during playback in this session. Sections never played stay flat for recorded peaks.")
            }
            Section("Accent") {
                Picker("Accent", selection: $settings.accentModeRaw) {
                    Text("System").tag("system")
                    Text("Album art").tag("artwork")
                    Text("Custom").tag("custom")
                }
                .pickerStyle(.segmented)
                .help("Color for popover controls and accent-based visualizer tints. System follows your macOS accent color; Album art uses the cover's dominant color.")
                if settings.accentModeRaw == "custom" {
                    ColorPicker("Custom accent", selection: Binding(
                        get: { AppSettings.pickerColor(fromHex: settings.accentHex) },
                        set: { settings.accentHex = AppSettings.hexString($0) }
                    ))
                }
            }
        }
        .formStyle(.grouped)
    }

    private var hotkeysTab: some View {
        Form {
            shortcutRow(title: "Popover shortcut", target: "popover", keyCode: settings.hotKeyKeyCode, display: settings.hotKeyDisplay, help: "Global shortcut that shows or hides the popover, even when the menu bar item is hidden. Needs a modifier key (Command, Control or Option).")
            if let hotKeyError = settings.hotKeyError {
                Label(hotKeyError, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.primary)
            }
            if let transportHotKeyError = settings.transportHotKeyError {
                Label(transportHotKeyError, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.primary)
            }
            shortcutRow(title: "Play / pause shortcut", target: "playPause", keyCode: settings.playPauseHotKeyKeyCode, display: settings.playPauseHotKeyDisplay, help: "Global shortcut. Needs a modifier key (Command, Control or Option).")
            shortcutRow(title: "Next track shortcut", target: "next", keyCode: settings.nextHotKeyKeyCode, display: settings.nextHotKeyDisplay, help: "Global shortcut. Needs a modifier key (Command, Control or Option).")
            shortcutRow(title: "Previous track shortcut", target: "previous", keyCode: settings.previousHotKeyKeyCode, display: settings.previousHotKeyDisplay, help: "Global shortcut. Needs a modifier key (Command, Control or Option).")
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private func shortcutRow(title: String, target: String, keyCode: Int, display: String, help: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            if recordingTarget == target {
                Text("Press a key combination…")
                    .foregroundStyle(.secondary)
                Button("Cancel") { stopShortcutRecording() }
            } else if keyCode >= 0 {
                Text(display.isEmpty ? "Set" : display)
                    .foregroundStyle(.secondary)
                Button("Record") { startShortcutRecording(target: target) }
                Button("Clear") { clearShortcut(target: target) }
            } else {
                Button("Record…") { startShortcutRecording(target: target) }
            }
        }
        .help(help)
    }

    private var sourcesTab: some View {
        Form {
            Section(header: Text("Priority")) {
            Toggle("Use this priority order", isOn: $settings.sourcePriorityEnabled)
            Text("Auto priority")
                .foregroundStyle(settings.sourcePriorityEnabled ? .primary : .secondary)
                .help("Off by default: automatic mode picks the playing source (Now Playing first for Spotify/Apple Music). Turn on to make the first source here with a session win, playing or paused. Pinning a source in the popover overrides this.")
            List {
                ForEach(Array(settings.sourcePriority.enumerated()), id: \.offset) { _, source in
                    HStack {
                        Image(systemName: source.symbolName)
                        Text(source.displayName)
                    }
                    .foregroundStyle(settings.sourcePriorityEnabled ? .primary : .secondary)
                }
                .onMove { from, to in settings.sourcePriority.move(fromOffsets: from, toOffset: to) }
            }
            .frame(height: CGFloat(settings.sourcePriority.count) * 30 + 12)
            .opacity(settings.sourcePriorityEnabled ? 1 : 0.45)
            .disabled(!settings.sourcePriorityEnabled)
            }
            SourceSection(title: "Now Playing", isOn: $settings.mediaRemoteEnabled, error: coordinator.sourceErrors[.mediaRemote])
            SourceSection(
                title: "Spotify",
                isOn: $settings.spotifyEnabled,
                toggleAccessory: AnyView(Group {
                    if !AppleScriptSource.isSpotifyLocated {
                        Button("Choose location…") {
                            AppleScriptSource.chooseSpotifyApp { path in
                                if let path { settings.spotifyAppPath = path }
                            }
                        }
                        .help("Spotify was not found automatically. Choose Spotify.app to connect it.")
                    }
                }),
                error: coordinator.sourceErrors[.spotify]
            )
            SourceSection(title: "Apple Music", isOn: $settings.musicEnabled, error: coordinator.sourceErrors[.appleMusic])
            SourceSection(
                title: "MPD",
                isOn: $settings.mpdEnabled,
                help: "Host and port are edited below when enabled.",
                rows: [
                    [
                        .text("Host", $settings.mpdHost, width: 160),
                        .port("Port", $settings.mpdPort, grouping: true, width: 70),
                    ],
                    [
                        .secure("Password (blank for none)", $mpdPasswordDraft, help: "Stored in Keychain. Leave blank and save to remove. Applies on next reconnect.", save: { _ = MPDKeychain.save(mpdPasswordDraft) }),
                    ],
                ],
                error: coordinator.sourceErrors[.mpd],
                extra: Group {
                    if mpdConfigProblem {
                        Label(mpdConfigProblemText, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.primary)
                    }
                }
            )
            SourceSection(
                title: "mpv",
                isOn: $settings.mpvEnabled,
                help: "Connect to a running mpv over its IPC socket. Start mpv with --input-ipc-server=<path>.",
                rows: [
                    [.text("Socket path", $settings.mpvSocketPath)],
                ],
                error: coordinator.sourceErrors[.mpv]
            )
            SourceSection(
                title: "VLC",
                isOn: $settings.vlcEnabled,
                help: "Connect to VLC over its HTTP web interface. Enable the web interface in VLC and set its password here.",
                rows: [
                    [
                        .text("Host", $settings.vlcHost, width: 160),
                        .port("Port", $settings.vlcPort, grouping: true, width: 70),
                    ],
                    [
                        .secure("Password (blank for none)", $vlcPasswordDraft, help: "Stored in Keychain. Leave blank and save to remove.", save: { _ = VLCKeychain.save(vlcPasswordDraft) }),
                    ],
                ],
                error: coordinator.sourceErrors[.vlc]
            )
            SourceSection(
                title: "Jellyfin",
                isOn: $settings.jellyfinEnabled,
                help: "Connect to a Jellyfin server. Create an access token in Jellyfin and paste it here.",
                rows: [
                    [.text("Server URL", $settings.jellyfinBaseURL)],
                    [
                        .secure("Access token", $jellyfinTokenDraft, help: "Stored in Keychain. Leave blank and save to remove.", save: { _ = JellyfinKeychain.save(jellyfinTokenDraft) }),
                    ],
                ],
                error: coordinator.sourceErrors[.jellyfin]
            )
            SourceSection(
                title: "Plexamp",
                isOn: $settings.plexampEnabled,
                help: "Talk to the running Plexamp app on this Mac (127.0.0.1:32500). Queue details are read from its local PlayQueue file.",
                rows: [
                    [
                        .secure("Plex token (cover art)", $plexampTokenDraft, help: "Stored in Keychain. Your Plex server token, needed to fetch cover art. Leave blank and save to remove.", save: { _ = PlexampKeychain.save(plexampTokenDraft) }),
                    ],
                ],
                error: coordinator.sourceErrors[.plexamp]
            )
            SourceSection(
                title: "IINA",
                isOn: $settings.iinaEnabled,
                help: "Talk to IINA over the mpv IPC socket. In IINA, open Preferences > Advanced and add the mpv option --input-ipc-server with the socket path below.",
                rows: [
                    [.text("Socket path", $settings.iinaSocketPath)],
                ],
                error: coordinator.sourceErrors[.iina]
            )
            SourceSection(
                title: "Swinsian",
                isOn: $settings.swinsianEnabled,
                help: "Control Swinsian over AppleScript, including its playback queue (display-only).",
                error: coordinator.sourceErrors[.swinsian]
            )
            SourceSection(
                title: "Kodi",
                isOn: $settings.kodiEnabled,
                help: "Control Kodi over its JSON-RPC HTTP interface. Enable remote control over HTTP in Kodi settings; set a username/password there if required.",
                rows: [
                    [
                        .text("Host", $settings.kodiHost, width: 160),
                        .port("Port", $settings.kodiPort, width: 70),
                        .text("Username", $settings.kodiUsername, width: 110),
                    ],
                    [
                        .secure("Password (blank for none)", $kodiPasswordDraft, help: "Stored in Keychain. Leave blank and save to remove.", save: { _ = KodiKeychain.save(kodiPasswordDraft) }),
                    ],
                ],
                error: coordinator.sourceErrors[.kodi]
            )
            SourceSection(
                title: "JRiver",
                isOn: $settings.jriverEnabled,
                help: "Control JRiver Media Center over its web interface (MCWS). Enable Media Network in JRiver; credentials are only needed if you set them there.",
                rows: [
                    [
                        .text("Host", $settings.jriverHost, width: 160),
                        .port("Port", $settings.jriverPort, width: 70),
                        .text("Username", $settings.jriverUsername, width: 110),
                    ],
                    [
                        .secure("Password (blank for none)", $jriverPasswordDraft, help: "Stored in Keychain. Leave blank and save to remove.", save: { _ = JRiverKeychain.save(jriverPasswordDraft) }),
                    ],
                ],
                error: coordinator.sourceErrors[.jriver]
            )
            SourceSection(
                title: "Beefweb",
                toggleLabel: "Beefweb (foobar2000/DeaDBeeF)",
                isOn: $settings.foobarEnabled,
                help: "Control foobar2000 or DeaDBeeF over the Beefweb plugin's HTTP API. Install Beefweb in your player, or use the button below to install the bundled foobar2000 build (built from upstream master; restart foobar2000 after installing).",
                rows: [
                    [
                        .text("Host", $settings.foobarHost, width: 160),
                        .port("Port", $settings.foobarPort, width: 70),
                    ],
                ],
                error: coordinator.sourceErrors[.foobar],
                extra: Group {
                    Button("Install Beefweb into foobar2000") {
                        beefwebInstallMessage = FoobarSource.installBundledComponent() ?? "Installed. Restart foobar2000 to load Beefweb."
                    }
                    if let beefwebInstallMessage {
                        Text(beefwebInstallMessage).font(.caption).foregroundStyle(.secondary)
                    }
                }
            )
            SourceSection(
                title: "Lyrion",
                isOn: $settings.lyrionEnabled,
                help: "Control players on a Lyrion Media Server (formerly Logitech Media Server) over its JSON-RPC API.",
                rows: [
                    [
                        .text("Host", $settings.lyrionHost, width: 160),
                        .port("Port", $settings.lyrionPort, width: 70),
                    ],
                ],
                error: coordinator.sourceErrors[.lyrion]
            )
            SourceSection(
                title: "Emby",
                isOn: $settings.embyEnabled,
                help: "Control playback on Emby clients over the Emby server API. Paste an API key from Dashboard > Advanced > Security.",
                rows: [
                    [
                        .text("Server URL", $settings.embyBaseURL, help: "Enter the full Emby server URL, for example http://host:8096 (the default port gets /emby added) or the full path shown behind your reverse proxy."),
                    ],
                    [
                        .secure("API key", $embyTokenDraft, save: { _ = EmbyKeychain.save(embyTokenDraft) }),
                    ],
                ],
                error: coordinator.sourceErrors[.emby],
                extra: Text("API URL: \(EmbySource.normalizedBaseURL(settings.embyBaseURL))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled),
                extraAfterRow: 1
            )
            Section(header: Text("Diagnostics")) {
            Button("Copy diagnostics") { copyDiagnostics() }
                .help("Copies app version, source states and toggles — paste into a bug report.")
            }
        }
        .formStyle(.grouped)
    }

    private func startShortcutRecording(target: String) {
        stopShortcutRecording()
        recordingTarget = target
        shortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { // Escape cancels
                Task { @MainActor in stopShortcutRecording() }
                return nil
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            // Plain keys and Shift-only combos would hijack typing everywhere.
            guard flags.contains(.command) || flags.contains(.control) || flags.contains(.option) else {
                return event
            }
            if flags == .command && [12, 13, 43].contains(event.keyCode) { return event }
            let display = shortcutDisplay(flags: flags, event: event)
            Task { @MainActor in
                switch target {
                case "playPause":
                    settings.playPauseHotKeyModifiers = Int(flags.rawValue)
                    settings.playPauseHotKeyDisplay = display
                    settings.playPauseHotKeyKeyCode = Int(event.keyCode)
                case "next":
                    settings.nextHotKeyModifiers = Int(flags.rawValue)
                    settings.nextHotKeyDisplay = display
                    settings.nextHotKeyKeyCode = Int(event.keyCode)
                case "previous":
                    settings.previousHotKeyModifiers = Int(flags.rawValue)
                    settings.previousHotKeyDisplay = display
                    settings.previousHotKeyKeyCode = Int(event.keyCode)
                default:
                    settings.hotKeyModifiers = Int(flags.rawValue)
                    settings.hotKeyDisplay = display
                    settings.hotKeyKeyCode = Int(event.keyCode)
                }
                stopShortcutRecording()
            }
            return nil
        }
    }

    private func stopShortcutRecording() {
        if let shortcutMonitor {
            NSEvent.removeMonitor(shortcutMonitor)
            self.shortcutMonitor = nil
        }
        recordingTarget = nil
    }

    private func clearShortcut(target: String) {
        switch target {
        case "playPause":
            settings.playPauseHotKeyDisplay = ""
            settings.playPauseHotKeyKeyCode = -1
        case "next":
            settings.nextHotKeyDisplay = ""
            settings.nextHotKeyKeyCode = -1
        case "previous":
            settings.previousHotKeyDisplay = ""
            settings.previousHotKeyKeyCode = -1
        default:
            settings.hotKeyDisplay = ""
            settings.hotKeyKeyCode = -1
        }
    }

    private func shortcutDisplay(flags: NSEvent.ModifierFlags, event: NSEvent) -> String {
        var text = ""
        if flags.contains(.control) { text += "⌃" }
        if flags.contains(.option) { text += "⌥" }
        if flags.contains(.shift) { text += "⇧" }
        if flags.contains(.command) { text += "⌘" }
        let special: [UInt16: String] = [
            49: "Space", 36: "Return", 76: "Return", 48: "Tab", 51: "Delete",
            53: "Escape", 123: "←", 124: "→", 125: "↓", 126: "↑",
            122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
            98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
        ]
        if let name = special[event.keyCode] {
            return text + name
        }
        let chars = event.charactersIgnoringModifiers ?? ""
        return text + chars.uppercased()
    }

    private func copyDiagnostics() {
        var lines = [
            "MenuBarPlayer \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?")",
            ProcessInfo.processInfo.operatingSystemVersionString,
            "Now Playing: \(settings.mediaRemoteEnabled), Spotify: \(settings.spotifyEnabled), Apple Music: \(settings.musicEnabled), MPD: \(settings.mpdEnabled), mpv: \(settings.mpvEnabled), VLC: \(settings.vlcEnabled), Jellyfin: \(settings.jellyfinEnabled), Plexamp: \(settings.plexampEnabled), IINA: \(settings.iinaEnabled), Swinsian: \(settings.swinsianEnabled), Kodi: \(settings.kodiEnabled), JRiver: \(settings.jriverEnabled), Beefweb: \(settings.foobarEnabled), Lyrion: \(settings.lyrionEnabled), Emby: \(settings.embyEnabled)",
            "Launch at login: \(settings.launchAtLogin)",
            "Popover shortcut: \(settings.hotKeyDisplay.isEmpty ? "none" : settings.hotKeyDisplay)",
            "Play/pause shortcut: \(settings.playPauseHotKeyDisplay.isEmpty ? "none" : settings.playPauseHotKeyDisplay)",
            "Next shortcut: \(settings.nextHotKeyDisplay.isEmpty ? "none" : settings.nextHotKeyDisplay)",
            "Previous shortcut: \(settings.previousHotKeyDisplay.isEmpty ? "none" : settings.previousHotKeyDisplay)",
        ]
        if let launchAtLoginError = settings.launchAtLoginError {
            lines.append("Launch at login error: \(launchAtLoginError)")
        }
        if let hotKeyError = settings.hotKeyError {
            lines.append("Shortcut error: \(hotKeyError)")
        }
        for id in SourceID.allCases {
            lines.append("\(id.displayName): \(coordinator.sourceErrors[id] ?? "ok")")
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
    }

    private var mpdConfigProblem: Bool {
        settings.mpdHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !(1...65535).contains(settings.mpdPort)
    }

    private var mpdConfigProblemText: String {
        if settings.mpdHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Host is empty: the MPD source stays idle until a host is set."
        }
        return "Port must be between 1 and 65535."
    }
}

private enum SourceField {
    case text(_ label: String, _ binding: Binding<String>, width: CGFloat? = nil, help: String? = nil)
    case port(_ label: String, _ binding: Binding<Int>, grouping: Bool = false, width: CGFloat)
    case secure(_ label: String, _ binding: Binding<String>, help: String? = nil, save: () -> Void)
}

private struct SourceSection<Extra: View>: View {
    let title: String
    var toggleLabel: String? = nil
    let isOn: Binding<Bool>
    var help: String? = nil
    var toggleAccessory: AnyView? = nil
    var rows: [[SourceField]] = []
    var error: String? = nil
    let extra: Extra
    var extraAfterRow: Int? = nil

    var body: some View {
        Section(header: Text(title)) {
            if let toggleAccessory {
                HStack {
                    Text(toggleLabel ?? title)
                    toggleAccessory
                    Spacer()
                    Toggle("", isOn: isOn)
                        .labelsHidden()
                        .accessibilityLabel(toggleLabel ?? title)
                }
            } else {
                Toggle(toggleLabel ?? title, isOn: isOn)
                    .helpIfPresent(help)
            }
            if isOn.wrappedValue {
                let cut = extraAfterRow ?? rows.count
                ForEach(Array(rows.prefix(cut).enumerated()), id: \.offset) { _, row in
                    rowView(row)
                }
                extra
                ForEach(Array(rows.dropFirst(cut).enumerated()), id: \.offset) { _, row in
                    rowView(row)
                }
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func rowView(_ row: [SourceField]) -> some View {
        if row.count == 1 {
            fieldView(row[0])
        } else {
            HStack {
                ForEach(Array(row.enumerated()), id: \.offset) { _, field in
                    fieldView(field)
                }
            }
        }
    }

    @ViewBuilder
    private func fieldView(_ field: SourceField) -> some View {
        switch field {
        case .text(let label, let binding, let width, let help):
            TextField(label, text: binding)
                .widthIfPresent(width)
                .helpIfPresent(help)
        case .port(let label, let binding, let grouping, let width):
            if grouping {
                TextField(label, value: binding, format: .number.grouping(.never))
                    .frame(width: width)
            } else {
                TextField(label, value: binding, format: .number)
                    .frame(width: width)
            }
        case .secure(let label, let binding, let help, let save):
            HStack {
                SecureField(label, text: binding)
                Button("Save") { save() }
                    .helpIfPresent(help)
            }
        }
    }
}

private extension SourceSection where Extra == EmptyView {
    init(
        title: String,
        toggleLabel: String? = nil,
        isOn: Binding<Bool>,
        help: String? = nil,
        toggleAccessory: AnyView? = nil,
        rows: [[SourceField]] = [],
        error: String? = nil
    ) {
        self.init(title: title, toggleLabel: toggleLabel, isOn: isOn, help: help, toggleAccessory: toggleAccessory, rows: rows, error: error, extra: EmptyView())
    }
}

private extension View {
    @ViewBuilder
    func widthIfPresent(_ width: CGFloat?) -> some View {
        if let width {
            self.frame(width: width)
        } else {
            self
        }
    }

    @ViewBuilder
    func helpIfPresent(_ help: String?) -> some View {
        if let help {
            self.help(help)
        } else {
            self
        }
    }
}