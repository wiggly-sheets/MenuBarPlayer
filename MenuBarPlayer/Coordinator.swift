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

    /// Order sources win in automatic mode (first with a session wins).
    var sourcePriority: [SourceID] = [.mediaRemote, .spotify, .appleMusic, .mpd]

    func setSourcePriority(_ priority: [SourceID]) {
        sourcePriority = priority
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

    /// Up-next queue items for the active source (MPD playlist).
    /// Other sources have no queue API and answer empty.
    func queueItems(completion: @escaping ([QueueItem]) -> Void) {
        guard let activeSource, let mpd = sources[activeSource] as? MPDSource else {
            completion([])
            return
        }
        mpd.fetchQueue(completion: completion)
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
            for id in sourcePriority {
                if let candidate = candidates.first(where: { $0.id == id }) {
                    winner = candidate
                    break
                }
            }
            if winner == nil { winner = candidates.first }
        }

        let nextState = winner?.state ?? .idle
        let nextSource = winner?.id
        if state != nextState { state = nextState }
        if activeSource != nextSource { activeSource = nextSource }
    }
}
