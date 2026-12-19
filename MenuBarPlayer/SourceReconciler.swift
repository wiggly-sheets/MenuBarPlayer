import Foundation
import Combine

/// Attaches and detaches playback sources to match Settings.
@MainActor
final class SourceReconciler {
    private let coordinator: Coordinator
    private let settings: AppSettings
    private var cancellables: Set<AnyCancellable> = []
    private var currentMPDConfig = ""
    private var currentMPVConfig = ""
    private var currentVLCConfig = ""
    private var currentJellyfinConfig = ""
    private var currentPlexampConfig = ""
    private var currentIINAConfig = ""
    private var currentKodiConfig = ""
    private var currentJRiverConfig = ""
    private var currentFoobarConfig = ""
    private var currentLyrionConfig = ""
    private var currentEmbyConfig = ""

    init(coordinator: Coordinator, settings: AppSettings) {
        self.coordinator = coordinator
        self.settings = settings
    }

    func observeSettings() {
        Publishers.CombineLatest3(settings.$spotifyEnabled, settings.$musicEnabled, settings.$mpdEnabled)
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcile() }
            }
            .store(in: &cancellables)

        settings.$mediaRemoteEnabled
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcile() }
            }
            .store(in: &cancellables)

        settings.$mpdHost.combineLatest(settings.$mpdPort)
            .dropFirst()
            .debounce(for: .milliseconds(800), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcile() }
            }
            .store(in: &cancellables)

        settings.$mpvEnabled.merge(with: settings.$vlcEnabled)
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcile() }
            }
            .store(in: &cancellables)

        settings.$mpvSocketPath
            .dropFirst()
            .debounce(for: .milliseconds(800), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcile() }
            }
            .store(in: &cancellables)

        settings.$vlcHost.combineLatest(settings.$vlcPort)
            .dropFirst()
            .debounce(for: .milliseconds(800), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcile() }
            }
            .store(in: &cancellables)

        settings.$jellyfinEnabled
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcile() }
            }
            .store(in: &cancellables)

        settings.$jellyfinBaseURL
            .dropFirst()
            .debounce(for: .milliseconds(800), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcile() }
            }
            .store(in: &cancellables)

        settings.$plexampEnabled
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcile() }
            }
            .store(in: &cancellables)

        settings.$iinaEnabled
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcile() }
            }
            .store(in: &cancellables)

        settings.$iinaSocketPath
            .dropFirst()
            .debounce(for: .milliseconds(800), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcile() }
            }
            .store(in: &cancellables)

        settings.$swinsianEnabled
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcile() }
            }
            .store(in: &cancellables)

        settings.$kodiEnabled
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcile() }
            }
            .store(in: &cancellables)

        settings.$kodiUsername
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcile() }
            }
            .store(in: &cancellables)

        settings.$kodiHost.combineLatest(settings.$kodiPort)
            .dropFirst()
            .debounce(for: .milliseconds(800), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcile() }
            }
            .store(in: &cancellables)

        settings.$jriverEnabled
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcile() }
            }
            .store(in: &cancellables)

        settings.$jriverUsername
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcile() }
            }
            .store(in: &cancellables)

        settings.$jriverHost.combineLatest(settings.$jriverPort)
            .dropFirst()
            .debounce(for: .milliseconds(800), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcile() }
            }
            .store(in: &cancellables)

        settings.$foobarEnabled
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcile() }
            }
            .store(in: &cancellables)

        settings.$foobarHost.combineLatest(settings.$foobarPort)
            .dropFirst()
            .debounce(for: .milliseconds(800), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcile() }
            }
            .store(in: &cancellables)

        settings.$lyrionEnabled
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcile() }
            }
            .store(in: &cancellables)

        settings.$lyrionHost.combineLatest(settings.$lyrionPort)
            .dropFirst()
            .debounce(for: .milliseconds(800), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcile() }
            }
            .store(in: &cancellables)

        settings.$embyEnabled
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcile() }
            }
            .store(in: &cancellables)

        settings.$embyBaseURL
            .dropFirst()
            .debounce(for: .milliseconds(800), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcile() }
            }
            .store(in: &cancellables)

        settings.$preferredSourceRaw
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.applyPreferredSource() }
            }
            .store(in: &cancellables)

        settings.$sourcePriority
            .dropFirst()
            .sink { [weak self] priority in
                Task { @MainActor in self?.coordinator.setSourcePriority(priority) }
            }
            .store(in: &cancellables)
        settings.$sourcePriorityEnabled
            .dropFirst()
            .sink { [weak self] enabled in
                Task { @MainActor in self?.coordinator.setSourcePriorityEnabled(enabled) }
            }
            .store(in: &cancellables)

        coordinator.$preferredSource
            .dropFirst()
            .sink { [weak self] pinned in
                guard let self, pinned == nil, !self.settings.preferredSourceRaw.isEmpty else { return }
                Task { @MainActor in
                    // reconcileSources detaches and reattaches a pinned source;
                    // it restores the pin before this task runs, so only clear
                    // the saved preference when the coordinator stays unpinned.
                    guard self.coordinator.preferredSource == nil else { return }
                    self.settings.preferredSourceRaw = ""
                }
            }
            .store(in: &cancellables)
    }

    func applyPreferredSource() {
        guard let preferred = settings.preferredSourceID,
              settings.isSourceEnabled(preferred),
              coordinator.isAttached(preferred) else {
            if !settings.preferredSourceRaw.isEmpty {
                settings.preferredSourceRaw = ""
            }
            coordinator.setPreferredSource(nil)
            return
        }
        coordinator.setPreferredSource(preferred)
    }

    func reconcile() {
        setMediaRemoteSource()
        setAppleSource(.spotify, enabled: settings.spotifyEnabled)
        setAppleSource(.appleMusic, enabled: settings.musicEnabled)
        setAppleSource(.swinsian, enabled: settings.swinsianEnabled)

        let desiredConfig = "\(settings.mpdHost):\(settings.mpdPort)"
        if settings.mpdEnabled {
            if coordinator.isAttached(.mpd) && currentMPDConfig != desiredConfig {
                coordinator.detach(.mpd)
            }
            if !coordinator.isAttached(.mpd) {
                let port = UInt16(clamping: settings.mpdPort)
                coordinator.attach(MPDSource(host: settings.mpdHost, port: port == 0 ? 6600 : port))
                currentMPDConfig = desiredConfig
            }
        } else if coordinator.isAttached(.mpd) {
            coordinator.detach(.mpd)
            currentMPDConfig = ""
        }

        let desiredMPVConfig = settings.mpvSocketPath
        if settings.mpvEnabled {
            if coordinator.isAttached(.mpv) && currentMPVConfig != desiredMPVConfig {
                coordinator.detach(.mpv)
            }
            if !coordinator.isAttached(.mpv) {
                coordinator.attach(MPVSource(socketPath: settings.mpvSocketPath))
                currentMPVConfig = desiredMPVConfig
            }
        } else if coordinator.isAttached(.mpv) {
            coordinator.detach(.mpv)
            currentMPVConfig = ""
        }

        let vlcPort = settings.vlcPort == 0 ? 8080 : settings.vlcPort
        let desiredVLCConfig = "\(settings.vlcHost):\(vlcPort)"
        if settings.vlcEnabled {
            if coordinator.isAttached(.vlc) && currentVLCConfig != desiredVLCConfig {
                coordinator.detach(.vlc)
            }
            if !coordinator.isAttached(.vlc) {
                coordinator.attach(VLCSource(host: settings.vlcHost, port: vlcPort))
                currentVLCConfig = desiredVLCConfig
            }
        } else if coordinator.isAttached(.vlc) {
            coordinator.detach(.vlc)
            currentVLCConfig = ""
        }
        if settings.jellyfinEnabled {
            let desiredJellyfinConfig = settings.jellyfinBaseURL
            if coordinator.isAttached(.jellyfin) && currentJellyfinConfig != desiredJellyfinConfig {
                coordinator.detach(.jellyfin)
            }
            if !coordinator.isAttached(.jellyfin) {
                coordinator.attach(JellyfinSource(baseURL: settings.jellyfinBaseURL))
                currentJellyfinConfig = desiredJellyfinConfig
            }
        } else if coordinator.isAttached(.jellyfin) {
            coordinator.detach(.jellyfin)
            currentJellyfinConfig = ""
        }
        if settings.plexampEnabled {
            if !coordinator.isAttached(.plexamp) {
                coordinator.attach(PlexampSource())
                currentPlexampConfig = "local"
            }
        } else if coordinator.isAttached(.plexamp) {
            coordinator.detach(.plexamp)
            currentPlexampConfig = ""
        }
        if settings.iinaEnabled {
            let desiredIINAConfig = settings.iinaSocketPath
            if coordinator.isAttached(.iina) && currentIINAConfig != desiredIINAConfig {
                coordinator.detach(.iina)
            }
            if !coordinator.isAttached(.iina) {
                coordinator.attach(MPVSource(socketPath: settings.iinaSocketPath, id: .iina, displayName: "IINA"))
                currentIINAConfig = desiredIINAConfig
            }
        } else if coordinator.isAttached(.iina) {
            coordinator.detach(.iina)
            currentIINAConfig = ""
        }
        let kodiPort = settings.kodiPort == 0 ? 8080 : settings.kodiPort
        let desiredKodiConfig = "\(settings.kodiHost):\(kodiPort):\(settings.kodiUsername)"
        if settings.kodiEnabled {
            if coordinator.isAttached(.kodi) && currentKodiConfig != desiredKodiConfig {
                coordinator.detach(.kodi)
            }
            if !coordinator.isAttached(.kodi) {
                coordinator.attach(KodiSource(host: settings.kodiHost, port: kodiPort, username: settings.kodiUsername))
                currentKodiConfig = desiredKodiConfig
            }
        } else if coordinator.isAttached(.kodi) {
            coordinator.detach(.kodi)
            currentKodiConfig = ""
        }
        let jriverPort = settings.jriverPort == 0 ? 52199 : settings.jriverPort
        let desiredJRiverConfig = "\(settings.jriverHost):\(jriverPort):\(settings.jriverUsername)"
        if settings.jriverEnabled {
            if coordinator.isAttached(.jriver) && currentJRiverConfig != desiredJRiverConfig {
                coordinator.detach(.jriver)
            }
            if !coordinator.isAttached(.jriver) {
                coordinator.attach(JRiverSource(host: settings.jriverHost, port: jriverPort, username: settings.jriverUsername))
                currentJRiverConfig = desiredJRiverConfig
            }
        } else if coordinator.isAttached(.jriver) {
            coordinator.detach(.jriver)
            currentJRiverConfig = ""
        }
        let foobarPort = settings.foobarPort == 0 ? 8880 : settings.foobarPort
        let desiredFoobarConfig = "\(settings.foobarHost):\(foobarPort)"
        if settings.foobarEnabled {
            if coordinator.isAttached(.foobar) && currentFoobarConfig != desiredFoobarConfig {
                coordinator.detach(.foobar)
            }
            if !coordinator.isAttached(.foobar) {
                coordinator.attach(FoobarSource(host: settings.foobarHost, port: foobarPort))
                currentFoobarConfig = desiredFoobarConfig
            }
        } else if coordinator.isAttached(.foobar) {
            coordinator.detach(.foobar)
            currentFoobarConfig = ""
        }
        let lyrionPort = settings.lyrionPort == 0 ? 9000 : settings.lyrionPort
        let desiredLyrionConfig = "\(settings.lyrionHost):\(lyrionPort)"
        if settings.lyrionEnabled {
            if coordinator.isAttached(.lyrion) && currentLyrionConfig != desiredLyrionConfig {
                coordinator.detach(.lyrion)
            }
            if !coordinator.isAttached(.lyrion) {
                coordinator.attach(LyrionSource(host: settings.lyrionHost, port: lyrionPort))
                currentLyrionConfig = desiredLyrionConfig
            }
        } else if coordinator.isAttached(.lyrion) {
            coordinator.detach(.lyrion)
            currentLyrionConfig = ""
        }
        if settings.embyEnabled {
            let desiredEmbyConfig = settings.embyBaseURL
            if coordinator.isAttached(.emby) && currentEmbyConfig != desiredEmbyConfig {
                coordinator.detach(.emby)
            }
            if !coordinator.isAttached(.emby) {
                coordinator.attach(EmbySource(baseURL: settings.embyBaseURL))
                currentEmbyConfig = desiredEmbyConfig
            }
        } else if coordinator.isAttached(.emby) {
            coordinator.detach(.emby)
            currentEmbyConfig = ""
        }

        applyPreferredSource()
    }

    private func setMediaRemoteSource() {
        if settings.mediaRemoteEnabled && !coordinator.isAttached(.mediaRemote) {
            coordinator.attach(MediaRemoteSource())
        } else if !settings.mediaRemoteEnabled && coordinator.isAttached(.mediaRemote) {
            coordinator.detach(.mediaRemote)
        }
    }

    private func setAppleSource(_ id: SourceID, enabled: Bool) {
        if enabled && !coordinator.isAttached(id) {
            coordinator.attach(AppleScriptSource(id: id))
        } else if !enabled && coordinator.isAttached(id) {
            coordinator.detach(id)
        }
    }
}
