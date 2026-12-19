import AppKit

/// Menu bar sleep timer: fixed minutes or pause at the end of the track.
@MainActor
final class SleepTimerController {
    private let coordinator: Coordinator
    private var sleepTimer: Timer?
    private var sleepEndOfTrackGraceWork: DispatchWorkItem?
    private var sleepEndOfTrackArmed = false
    private var sleepMinutesSelected = 0
    private var lastTrackIdentity: String?

    init(coordinator: Coordinator) {
        self.coordinator = coordinator
    }

    var selectedMinutes: Int { sleepMinutesSelected }

    func invalidateTimer() {
        sleepTimer?.invalidate()
    }

    func arm(minutes: Int) {
        sleepTimer?.invalidate()
        sleepTimer = nil
        sleepEndOfTrackGraceWork?.cancel()
        sleepEndOfTrackGraceWork = nil
        sleepEndOfTrackArmed = false
        sleepMinutesSelected = minutes
        if minutes > 0 {
            sleepTimer = Timer.scheduledTimer(withTimeInterval: TimeInterval(minutes * 60), repeats: false) { [weak self] _ in
                Task { @MainActor in self?.pauseForSleep() }
            }
        } else if minutes == -1 {
            sleepEndOfTrackArmed = true
            lastTrackIdentity = currentTrackIdentity()
        }
    }

    func noteTrack() {
        if let key = currentTrackIdentity() {
            sleepEndOfTrackGraceWork?.cancel()
            sleepEndOfTrackGraceWork = nil
            guard sleepEndOfTrackArmed else {
                lastTrackIdentity = key
                return
            }
            if let previous = lastTrackIdentity, previous != key {
                lastTrackIdentity = key
                pauseForSleep()
            } else {
                lastTrackIdentity = key
            }
            return
        }
        if !sleepEndOfTrackArmed {
            sleepEndOfTrackGraceWork?.cancel()
            sleepEndOfTrackGraceWork = nil
            lastTrackIdentity = nil
            return
        }
        guard lastTrackIdentity != nil, sleepEndOfTrackGraceWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.sleepEndOfTrackGraceExpired() }
        }
        sleepEndOfTrackGraceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: work)
    }

    private func currentTrackIdentity() -> String? {
        guard let track = coordinator.state.track else { return nil }
        return track.title + "|" + track.artist + "|" + track.album
    }

    private func pauseForSleep() {
        if coordinator.state.isPlaying, coordinator.canSend(.pause) {
            coordinator.send(.pause)
        } else if coordinator.canSend(.playPause) {
            coordinator.send(.playPause)
        } else if coordinator.canSend(.pause) {
            coordinator.send(.pause)
        }
        sleepTimer?.invalidate()
        sleepTimer = nil
        sleepEndOfTrackGraceWork?.cancel()
        sleepEndOfTrackGraceWork = nil
        sleepEndOfTrackArmed = false
        sleepMinutesSelected = 0
        lastTrackIdentity = currentTrackIdentity()
    }

    private func sleepEndOfTrackGraceExpired() {
        sleepEndOfTrackGraceWork = nil
        guard sleepEndOfTrackArmed, coordinator.state.track == nil else { return }
        sleepEndOfTrackArmed = false
        sleepMinutesSelected = 0
        lastTrackIdentity = nil
    }
}
