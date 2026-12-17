import AppKit
import Foundation
import SwiftUI

/// Merges the state of every attached source into one active session.
///
/// In automatic mode the first source in `sourcePriority` that has a
/// session wins, playing or paused. Pinning a source (popover source
/// switch) overrides the priority list entirely: while pinned, only
/// that source is ever shown. The active source is the only one that
/// receives transport commands.
@MainActor
final class Coordinator: ObservableObject {
    @Published private(set) var state: PlaybackState = .idle
    @Published private(set) var activeSource: SourceID?
    @Published private(set) var sourceErrors: [SourceID: String] = [:]
    @Published private(set) var preferredSource: SourceID?
    @Published private(set) var activeQueueAvailable = false
    private var npQueueCapable = false
    private var lastNPProbeIdentity: String?
    private var npProbeGeneration = 0

    private var sources: [SourceID: any PlaybackSource] = [:]
    private var sourceGenerations: [SourceID: Int] = [:]
    private var latest: [SourceID: PlaybackState] = [:]

    func attach(_ source: any PlaybackSource) {
        let id = source.id
        if let old = sources[id] {
            old.stop()
            old.onUpdate = nil
            old.onError = nil
        }
        let generation = (sourceGenerations[id] ?? 0) + 1
        sourceGenerations[id] = generation
        // Guard callbacks so a replaced or detached source cannot publish.
        source.onUpdate = { [weak self, id, generation] state in
            guard let self,
                  self.sources[id] != nil,
                  self.sourceGenerations[id] == generation else { return }
            self.ingest(state, from: id)
        }
        source.onError = { [weak self, id, generation] message in
            guard let self,
                  self.sources[id] != nil,
                  self.sourceGenerations[id] == generation else { return }
            if self.sourceErrors[id] != message {
                self.sourceErrors[id] = message
            }
        }
        sources[id] = source
        source.start()
    }

    func detach(_ id: SourceID) {
        if let source = sources[id] {
            source.stop()
            source.onUpdate = nil
            source.onError = nil
        }
        sources[id] = nil
        sourceGenerations[id] = (sourceGenerations[id] ?? 0) + 1
        latest[id] = nil
        sourceErrors[id] = nil
        if preferredSource == id { preferredSource = nil }
        recompute()
    }

    func isAttached(_ id: SourceID) -> Bool {
        sources[id] != nil
    }

    func ingest(_ incoming: PlaybackState?, from id: SourceID) {
        // A detached source can still be briefly retained by an in-flight
        // callback; never resurrect its track.
        guard sources[id] != nil else { return }
        latest[id] = incoming.flatMap { $0.hasSession ? $0 : nil }
        recompute()
    }

    /// Pins the active session to one source (popover source switch).
    /// While pinned, only that source is ever shown: when it is idle the
    /// item shows nothing instead of falling back to another source.
    func setPreferredSource(_ id: SourceID?) {
        if preferredSource != id {
            preferredSource = id
        }
        recompute()
    }

    /// Order sources win in automatic mode (first with a session wins).
    var sourcePriority: [SourceID] = [.mediaRemote, .spotify, .appleMusic, .mpd, .mpv, .vlc, .jellyfin, .plexamp, .iina, .swinsian, .kodi, .jriver, .foobar, .lyrion, .emby]

    func setSourcePriority(_ priority: [SourceID]) {
        sourcePriority = priority
        recompute()
    }

    /// Strict priority order only applies when enabled in Settings;
    /// otherwise automatic mode keeps the older playing-state ranking.
    var sourcePriorityEnabled = false

    func setSourcePriorityEnabled(_ enabled: Bool) {
        sourcePriorityEnabled = enabled
        recompute()
    }

    func canSend(_ command: PlaybackCommand) -> Bool {
        switch command {
        case .playPause:
            let toggle = state.supportsPlayPause != false
            let direct = state.isPlaying ? state.supportsPause != false : state.supportsPlay != false
            return toggle || direct
        case .play:
            return state.supportsPlay != false
        case .pause:
            return state.supportsPause != false
        case .stop:
            return state.supportsStop != false
        case .next:
            return state.supportsNext != false
        case .previous:
            return state.supportsPrevious != false
        default:
            return true
        }
    }

    func canUse(_ control: TransportControl) -> Bool {
        guard activeSource != nil else { return false }
        switch control {
        case .previous: return canSend(.previous)
        case .playPause: return canSend(.playPause)
        case .next: return canSend(.next)
        case .stop: return canSend(.stop)
        case .skipBack, .skipForward: return canSeek
        case .shuffle: return state.shuffle != nil
        case .toggleRepeat: return state.repeatMode != nil
        case .queue: return activeQueueAvailable
        }
    }

    func send(_ command: PlaybackCommand) {
        guard canSend(command), let activeSource, let source = sources[activeSource] else { return }
        if case .seekRelative(let delta) = command {
            var position = state.position
            if state.status == .playing {
                position += Date().timeIntervalSince(state.updatedAt)
            }
            let target = position + delta
            let clamped = state.track?.duration.map { min(max(target, 0), $0) } ?? max(target, 0)
            source.send(.seek(clamped))
            return
        }
        if case .playAtPosition = command, !source.supportsQueueJump { return }
        source.send(command)
    }

    /// Up-next queue items for the active source, via the source itself.
    /// Sources without a queue API answer empty.
    var hasMPDSource: Bool { sources[.mpd] != nil }

    /// Whether the active source can actually scrub right now. Now
    /// Playing must say so explicitly (command 24); other sources seek
    /// unless they say otherwise. A duration is always required.
    var canSeek: Bool {
        guard activeSource != nil, (state.track?.duration ?? 0) > 0 else { return false }
        if activeSource == .mediaRemote { return state.supportsSeek == true }
        return state.supportsSeek != false
    }

    /// Whether clicking a queue row jumps playback (the source honors
    /// playAtPosition). List-only sources must not look clickable.
    var activeQueueJumpAvailable: Bool {
        guard let activeSource, let source = sources[activeSource] else { return false }
        return source.supportsQueueJump
    }

    func queueItems(completion: @escaping ([QueueItem]) -> Void) {
        guard let activeSource, let source = sources[activeSource] else {
            completion([])
            return
        }
        source.fetchQueue(completion: completion)
    }

    /// Forces a fresh Now Playing queue probe (used when the popover
    /// opens, so availability does not depend on the last track change).
    func refreshQueueProbe() {
        guard activeSource == .mediaRemote else { return }
        lastNPProbeIdentity = nil
        updateQueueAvailability(nextSource: activeSource, state: state)
    }

    /// Bundle id of the app behind the active session, when known.
    /// Now Playing states carry the publishing app; Spotify and Music are
    /// fixed; MPD has no app.
    var activeSourceBundleID: String? {
        guard let activeSource else { return nil }
        return sourceBundleID(for: activeSource, state: state)
    }

    /// Bundle id reported by a state, falling back to the known app for
    /// sources that do not include it. nil when the app is not identifiable.
    private func sourceBundleID(for id: SourceID, state: PlaybackState) -> String? {
        if let bundleID = state.sourceBundleIdentifier, !bundleID.isEmpty { return bundleID }
        switch id {
        case .spotify: return "com.spotify.client"
        case .appleMusic: return "com.apple.Music"
        case .swinsian: return "com.swinsian.Swinsian"
        case .iina: return "com.colliderli.iina"
        case .vlc: return "org.videolan.vlc"
        case .plexamp: return "tv.plex.plexamp"
        case .mpd, .mediaRemote, .mpv, .jellyfin, .kodi, .jriver, .foobar, .lyrion, .emby: return nil
        }
    }

    private func isKnownAppSource(_ id: SourceID) -> Bool {
        switch id {
        case .spotify, .appleMusic, .swinsian, .iina, .vlc, .plexamp: return true
        case .mpd, .mediaRemote, .mpv, .jellyfin, .kodi, .jriver, .foobar, .lyrion, .emby: return false
        }
    }

    /// Cross-source borrowing only across the same app identity. An
    /// unknown Now Playing bundle may still pair with a known app source.
    private func canBorrow(from candidateID: SourceID, state candidateState: PlaybackState,
                          to targetID: SourceID?, state targetState: PlaybackState) -> Bool {
        let targetBundle = targetID.flatMap { sourceBundleID(for: $0, state: targetState) }
        let candidateBundle = sourceBundleID(for: candidateID, state: candidateState)
        if let targetBundle, let candidateBundle { return targetBundle == candidateBundle }
        if targetID == .mediaRemote, targetBundle == nil, candidateBundle != nil,
           isKnownAppSource(candidateID) {
            return true
        }
        if candidateID == .mediaRemote, candidateBundle == nil, targetBundle != nil,
           let targetID, isKnownAppSource(targetID) {
            return true
        }
        return false
    }

    /// Opens the app the active audio comes from (cover-art click).
    func openActiveSourceApp() {
        guard let bundleID = activeSourceBundleID,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
    }

    private func recompute() {
        var candidates: [(id: SourceID, state: PlaybackState)] = []
        for id in SourceID.allCases {
            if let candidate = latest[id] {
                candidates.append((id, candidate))
            }
        }

        var winner: (id: SourceID, state: PlaybackState)?
        if let preferredSource {
            winner = candidates.first { $0.id == preferredSource }
        } else if !candidates.isEmpty {
            if sourcePriorityEnabled {
                for id in sourcePriority {
                    if let candidate = candidates.first(where: { $0.id == id }) {
                        winner = candidate
                        break
                    }
                }
                if winner == nil { winner = candidates.first }
            } else {
                // Now Playing is primary: a per-app Spotify/Music session only
                // surfaces when Now Playing has no session for that app.
                let nowPlayingBundles = Set(candidates.filter { $0.id == .mediaRemote }
                    .compactMap { $0.state.sourceBundleIdentifier })
                let visible = candidates.filter { candidate in
                    switch candidate.id {
                    case .spotify: return !nowPlayingBundles.contains("com.spotify.client")
                    case .appleMusic: return !nowPlayingBundles.contains("com.apple.Music")
                    case .mpd, .mediaRemote, .mpv, .vlc, .jellyfin, .plexamp, .iina, .swinsian, .kodi, .jriver, .foobar, .lyrion, .emby: return true
                    }
                }
                let bestRank = visible.map { rank($0.state) }.max() ?? 0
                let contenders = visible.filter { rank($0.state) == bestRank }
                if let activeSource, let incumbent = contenders.first(where: { $0.id == activeSource }) {
                    winner = incumbent
                } else {
                    winner = contenders.max { $0.state.updatedAt < $1.state.updatedAt }
                }
            }
        }

        var nextState = winner?.state ?? .idle
        let nextSource = winner?.id
        // Borrow cover art from another source reporting the same track
        // (e.g. Apple Music via AppleScript has no art URL, while Now
        // Playing carries the real cover for the same playback).
        if nextState.track?.artworkURL == nil, let track = nextState.track {
            for candidate in candidates where candidate.id != nextSource {
                guard let other = candidate.state.track, other.artworkURL != nil,
                      matches(track, other),
                      canBorrow(from: candidate.id, state: candidate.state, to: nextSource, state: nextState)
                else { continue }
                nextState.track?.artworkURL = other.artworkURL
                break
            }
        }
        // Borrow the local file/stream path the same way, so waveform
        // pre-population works when the winning source (e.g. Now
        // Playing) exposes no path but another source reporting the
        // same track (e.g. Plexamp) does.
        if nextState.track?.localPath == nil, let track = nextState.track {
            for candidate in candidates where candidate.id != nextSource {
                guard let other = candidate.state.track, let otherPath = other.localPath, !otherPath.isEmpty,
                      matches(track, other),
                      canBorrow(from: candidate.id, state: candidate.state, to: nextSource, state: nextState)
                else { continue }
                nextState.track?.localPath = otherPath
                break
            }
        }
        if state != nextState { state = nextState }
        if activeSource != nextSource { activeSource = nextSource }
        updateQueueAvailability(nextSource: nextSource, state: nextState)
    }

    /// Same track for cross-source borrowing: title and artist must match.
    /// Album and duration must also match when both sources report them.
    private func matches(_ a: Track, _ b: Track) -> Bool {
        guard a.title == b.title, a.artist == b.artist else { return false }
        let albumA = a.album.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let albumB = b.album.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !albumA.isEmpty, !albumB.isEmpty, albumA != albumB { return false }
        if let da = a.duration, let db = b.duration, da > 0, db > 0, abs(da - db) > 1.0 { return false }
        return true
    }

    private func updateQueueAvailability(nextSource: SourceID?, state: PlaybackState) {
        if nextSource != .mediaRemote {
            npQueueCapable = false
            lastNPProbeIdentity = nil
            npProbeGeneration += 1
        }
        if nextSource == .mediaRemote, let track = state.track {
            let identity = track.title + "|" + track.artist + "|" + track.album
            if identity != lastNPProbeIdentity {
                lastNPProbeIdentity = identity
                npQueueCapable = false
                npProbeGeneration += 1
                let generation = npProbeGeneration
                if let mr = sources[.mediaRemote] {
                    mr.fetchQueue { [weak self] items in
                        guard let self,
                              self.lastNPProbeIdentity == identity,
                              self.npProbeGeneration == generation
                        else { return }
                        self.npQueueCapable = items.count > 1
                        self.refreshQueueAvailability()
                    }
                }
            }
        }
        // Only the current player governs: an attached-but-inactive MPD
        // must not enable the queue button under Plexamp playback.
        let available = nextSource == .mediaRemote
            ? npQueueCapable
            : (nextSource.flatMap { sources[$0]?.supportsQueue } ?? false)
        if activeQueueAvailable != available { activeQueueAvailable = available }
    }

    private func refreshQueueAvailability() {
        let available = activeSource == .mediaRemote
            ? npQueueCapable
            : (activeSource.flatMap { sources[$0]?.supportsQueue } ?? false)
        if activeQueueAvailable != available { activeQueueAvailable = available }
    }

    private func rank(_ state: PlaybackState) -> Int {
        switch state.status {
        case .playing: return 2
        case .paused: return 1
        case .stopped: return 0
        }
    }
}
