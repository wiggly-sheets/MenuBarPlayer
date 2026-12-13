import Foundation
import SwiftUI

/// Merges the state of every attached source into one active session.
///
/// A playing source wins over a paused one, a paused source wins over a
/// stopped one, and a newer update wins a tie. The active source is the only
/// one that receives transport commands.
@MainActor
final class Coordinator: ObservableObject {
    @Published private(set) var state: PlaybackState = .idle
    @Published private(set) var activeSource: SourceID?

    private var sources: [SourceID: any PlaybackSource] = [:]
    private var latest: [SourceID: PlaybackState] = [:]

    func attach(_ source: any PlaybackSource) {
        source.onUpdate = { [weak self, id = source.id] state in
            self?.ingest(state, from: id)
        }
        sources[source.id] = source
        source.start()
    }

    func detach(_ id: SourceID) {
        sources[id]?.stop()
        sources[id] = nil
        latest[id] = nil
        recompute()
    }

    func isAttached(_ id: SourceID) -> Bool {
        sources[id] != nil
    }

    func ingest(_ incoming: PlaybackState?, from id: SourceID) {
        latest[id] = incoming.flatMap { $0.hasSession ? $0 : nil }
        recompute()
    }

    func send(_ command: PlaybackCommand) {
        guard let activeSource, let source = sources[activeSource] else { return }
        source.send(command)
    }

    private func recompute() {
        var best: (id: SourceID, state: PlaybackState)?
        for id in SourceID.allCases {
            guard let candidate = latest[id] else { continue }
            guard let current = best else {
                best = (id, candidate)
                continue
            }
            if prefers(candidate, id, over: current.state, current.id) {
                best = (id, candidate)
            }
        }

        let nextState = best?.state ?? .idle
        let nextSource = best?.id
        if state != nextState { state = nextState }
        if activeSource != nextSource { activeSource = nextSource }
    }

    private func prefers(_ candidate: PlaybackState, _ candidateID: SourceID, over current: PlaybackState, _ currentID: SourceID) -> Bool {
        let candidateRank = rank(candidate)
        let currentRank = rank(current)
        if candidateRank != currentRank { return candidateRank > currentRank }
        if candidate.updatedAt != current.updatedAt { return candidate.updatedAt > current.updatedAt }
        return candidateID == activeSource && currentID != activeSource
    }

    private func rank(_ state: PlaybackState) -> Int {
        switch state.status {
        case .playing: 2
        case .paused: 1
        case .stopped: 0
        }
    }
}
