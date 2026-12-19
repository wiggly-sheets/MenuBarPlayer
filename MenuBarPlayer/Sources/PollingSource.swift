import Foundation

/// Shared lifecycle for polled playback sources: one poll timer, a
/// start/stop lifecycle token, single-flight polling with a queued
/// re-poll, and deduplicated state/error callbacks.
@MainActor
class PollingSource: PlaybackSource {
    let id: SourceID
    var onUpdate: ((PlaybackState?) -> Void)?
    var onError: ((String?) -> Void)?

    var supportsQueue: Bool { false }
    var supportsQueueJump: Bool { false }

    /// Assigned by start()/stop(); tests may set it to call queue methods.
    var running = false
    private(set) var lifecycle = 0
    private(set) var lastState = PlaybackState.idle

    private var timer: Timer?
    private var pollingInFlight = false
    private var pollRequestedWhileInFlight = false
    private var pollAttempt = 0
    private var lastErrorText: String?

    var pollInterval: TimeInterval = 2
    var usesRepeatingPollTimer: Bool { true }

    init(id: SourceID) {
        self.id = id
    }

    // MARK: - Subclass hooks

    func canStart() -> Bool { true }
    func didStart() {}
    func didStop() {}
    func pollOnce(token: Int) async {}
    func stateForPublication(_ state: PlaybackState?) -> PlaybackState? { state }
    func shouldPublish(_ next: PlaybackState, comparedTo previous: PlaybackState) -> Bool {
        next != previous
    }

    func isActive(_ token: Int) -> Bool {
        running && lifecycle == token
    }

    func send(_ command: PlaybackCommand) {}

    // MARK: - Lifecycle

    func start() {
        guard !running, canStart() else { return }
        running = true
        lifecycle += 1
        pollingInFlight = false
        pollRequestedWhileInFlight = false
        didStart()
        scheduleTimer()
        poll()
    }

    func stop() {
        running = false
        lifecycle += 1
        timer?.invalidate()
        timer = nil
        pollingInFlight = false
        pollRequestedWhileInFlight = false
        didStop()
        reportError(nil)
        publish(nil)
    }

    private func scheduleTimer() {
        timer?.invalidate()
        timer = nil
        let interval = pollInterval
        let timer: Timer
        if usesRepeatingPollTimer {
            timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in self?.poll() }
            }
        } else {
            timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.running else { return }
                    self.poll()
                    self.scheduleTimer()
                }
            }
        }
        timer.tolerance = 0.3
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    // MARK: - Polling

    /// Starts one poll unless one is already in flight; an in-flight poll
    /// queues one follow-up so timers and commands cannot pile up.
    func poll() {
        guard running else { return }
        if pollingInFlight {
            pollRequestedWhileInFlight = true
            return
        }
        pollingInFlight = true
        pollRequestedWhileInFlight = false
        pollAttempt += 1
        let attempt = pollAttempt
        let token = lifecycle
        Task { @MainActor [weak self] in
            guard let self, self.isActive(token), self.pollAttempt == attempt else { return }
            await self.pollOnce(token: token)
            guard self.lifecycle == token, self.pollAttempt == attempt else { return }
            self.pollingInFlight = false
            if self.pollRequestedWhileInFlight {
                self.pollRequestedWhileInFlight = false
                self.poll()
            }
        }
    }

    /// Releases single-flight after a watchdog has declared the current poll
    /// hung, so a retry can start while the old attempt is ignored when it
    /// eventually returns.
    func releaseInFlightPoll(token: Int) {
        guard isActive(token), pollingInFlight else { return }
        pollingInFlight = false
        pollRequestedWhileInFlight = false
        pollAttempt += 1
    }

    /// Requests a poll after a command round trip when the lifecycle that
    /// issued the command is still current.
    func pollSoon(after delay: Duration = .milliseconds(300), token: Int? = nil) {
        let expected = token ?? lifecycle
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, self.isActive(expected) else { return }
            self.poll()
        }
    }

    // MARK: - Output

    func reportError(_ message: String?) {
        guard message != lastErrorText else { return }
        lastErrorText = message
        onError?(message)
    }

    func publish(_ state: PlaybackState?) {
        let nextState = stateForPublication(state)
        let normalized = nextState ?? .idle
        guard shouldPublish(normalized, comparedTo: lastState) else { return }
        lastState = normalized
        onUpdate?(nextState)
    }
}
