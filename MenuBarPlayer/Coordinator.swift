import AppKit
import Foundation
import SwiftUI

/// Merges the state of every attached source into one active session.
///
/// A playing source wins over a paused one, a paused source wins over a
/// stopped one. Within one rank the incumbent active source keeps control
/// until it drops out or a rival outranks it; timestamps only break ties
/// when there is no incumbent. The active source is the only one that
/// receives transport commands.
@MainActor
final class Coordinator: ObservableObject {
    @Published private(set) var state: PlaybackState = .idle
    @Published private(set) var activeSource: SourceID?
    @Published private(set) var sourceErrors: [SourceID: String] = [:]
    @Published private(set) var preferredSource: SourceID?

    private var sources: [SourceID: any PlaybackSource] = [:]
    private var latest: [SourceID: PlaybackState] = [:]

    func attach(_ source: any PlaybackSource) {
        sources[source.id]?.stop()
        source.onUpdate = { [weak self, id = source.id] state in
            self?.ingest(state, from: id)
        }
        source.onError = { [weak self, id = source.id] message in
            guard let self, self.sources[id] != nil else { return }
            if self.sourceErrors[id] != message {
                self.sourceErrors[id] = message
            }
        }
        sources[source.id] = source
        source.start()
    }

    func detach(_ id: SourceID) {
        sources[id]?.stop()
        sources[id] = nil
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

    func send(_ command: PlaybackCommand) {
        guard let activeSource, let source = sources[activeSource] else { return }
        if case .seekRelative(let delta) = command {
            let target = state.position + delta
            let clamped = state.track?.duration.map { min(max(target, 0), $0) } ?? max(target, 0)
            source.send(.seek(clamped))
            return
        }
        source.send(command)
    }

    /// Bundle id of the app behind the active session, when known.
    /// Now Playing states carry the publishing app; Spotify and Music are
    /// fixed; MPD has no app.
    var activeSourceBundleID: String? {
        guard let activeSource else { return nil }
        if let bundleID = state.sourceBundleIdentifier { return bundleID }
        switch activeSource {
        case .spotify: return "com.spotify.client"
        case .appleMusic: return "com.apple.Music"
        case .mpd, .mediaRemote: return nil
        }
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
            // Now Playing is primary: a per-app Spotify/Music session only
            // surfaces when Now Playing has no session for that app.
            let nowPlayingBundles = Set(candidates.filter { $0.id == .mediaRemote }
                .compactMap { $0.state.sourceBundleIdentifier })
            let visible = candidates.filter { candidate in
                switch candidate.id {
                case .spotify: return !nowPlayingBundles.contains("com.spotify.client")
                case .appleMusic: return !nowPlayingBundles.contains("com.apple.Music")
                case .mpd, .mediaRemote: return true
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

        let nextState = winner?.state ?? .idle
        let nextSource = winner?.id
        if state != nextState { state = nextState }
        if activeSource != nextSource { activeSource = nextSource }
    }

    private func rank(_ state: PlaybackState) -> Int {
        switch state.status {
        case .playing: 2
        case .paused: 1
        case .stopped: 0
        }
    }
}
