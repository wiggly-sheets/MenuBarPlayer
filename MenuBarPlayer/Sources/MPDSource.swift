import Foundation
import Network

/// Speaks the MPD protocol over TCP and polls it every two seconds.
///
/// Every pending request carries a deadline: a server that connects but
/// never answers must not wedge polling forever. Buffers are capped so a
/// misbehaving server cannot grow memory without bound. Failures surface
/// through onError instead of failing silently.
@MainActor
final class MPDSource: PlaybackSource {
    let id: SourceID = .mpd
    var onUpdate: ((PlaybackState?) -> Void)?
    var onError: ((String?) -> Void)?

    private let host: String
    private let port: UInt16
    private let queue = DispatchQueue(label: "com.zm.menubarplayer.mpd")

    private var connection: NWConnection?
    private var buffer = Data()
    private var lines: [String] = []
    private var pending: [(handler: ([String]) -> Void, deadline: Date)] = []
    private var connected = false
    private var pollTimer: Timer?
    private var reconnect: Timer?
    private var watchdog: Timer?
    private var lastState = PlaybackState.idle

    private static let responseTimeout: TimeInterval = 5
    private static let maxBufferBytes = 1 << 20
    private static let maxLines = 10_000
    private static let maxPending = 8

    init(host: String, port: UInt16) {
        self.host = host
        self.port = port
    }

    func start() {
        guard pollTimer == nil else { return }
        guard !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            onError?("MPD host is empty. Set a host in Settings.")
            return
        }
        connect()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
    }

    func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
        reconnect?.invalidate()
        reconnect = nil
        watchdog?.invalidate()
        watchdog = nil
        connected = false
        pending.removeAll()
        connection?.cancel()
        connection = nil
        onError?(nil)
    }

    func send(_ command: PlaybackCommand) {
        switch command {
        case .playPause:
            request(lastState.isPlaying ? "pause 1" : "play")
        case .play:
            request("play")
        case .pause:
            request("pause 1")
        case .next:
            request("next")
        case .previous:
            request("previous")
        case .seek(let seconds):
            let clamped = min(max(0, seconds), 86_400_000)
            request(String(format: "seekcur %.3f", clamped))
        }
        scheduleQuickPoll()
    }

    // MARK: - Connection

    private func connect() {
        reconnect?.invalidate()
        reconnect = nil
        connection?.cancel()

        let endpointPort = NWEndpoint.Port(rawValue: port) ?? 6600
        let connection = NWConnection(host: NWEndpoint.Host(host), port: endpointPort, using: .tcp)
        self.connection = connection
        buffer.removeAll()
        lines.removeAll()
        pending.removeAll()

        connection.stateUpdateHandler = { [weak self] newState in
            Task { @MainActor in
                guard let self, self.connection === connection else { return }
                switch newState {
                case .ready:
                    self.connected = true
                    self.onError?(nil)
                    self.poll()
                case .failed, .cancelled:
                    self.disconnected()
                default:
                    break
                }
            }
        }
        connection.start(queue: queue)
        receive()
    }

    private func disconnected() {
        connected = false
        pending.removeAll()
        watchdog?.invalidate()
        watchdog = nil
        connection?.cancel()
        connection = nil
        lastState = .idle
        onUpdate?(nil)
        onError?("Cannot reach MPD at \(host):\(port). Retrying every 15 seconds.")
        guard reconnect == nil else { return }
        reconnect = Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.reconnect = nil
                self?.connect()
            }
        }
    }

    private func receive() {
        guard let connection else { return }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, isComplete, error in
            Task { @MainActor in
                guard let self, self.connection === connection else { return }
                if let data, !data.isEmpty {
                    self.buffer.append(data)
                    self.decode()
                    if self.buffer.count > Self.maxBufferBytes {
                        self.disconnected()
                        return
                    }
                }
                if error != nil || isComplete {
                    self.disconnected()
                    return
                }
                self.receive()
            }
        }
    }

    private var ackError: String?

    private func decode() {
        while let newline = buffer.firstIndex(of: 0x0A) {
            let lineData = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            guard let line = String(data: lineData, encoding: .utf8) else { continue }
            if line == "OK" {
                ackError = nil
                finishResponse()
            } else if line.hasPrefix("ACK") {
                ackError = line
                finishResponse()
            } else {
                lines.append(line)
                if lines.count > Self.maxLines {
                    disconnected()
                    return
                }
            }
        }
    }

    private func finishResponse() {
        guard !pending.isEmpty else {
            lines.removeAll()
            return
        }
        watchdog?.invalidate()
        watchdog = nil
        let entry = pending.removeFirst()
        let answer = lines
        lines.removeAll()
        if let ackError {
            onError?(ackError)
            self.ackError = nil
        }
        entry.handler(answer)
        armWatchdog()
    }

    /// Fires when the oldest pending request passes its deadline with no
    /// matching response; the connection is treated as dead.
    private func armWatchdog() {
        watchdog?.invalidate()
        watchdog = nil
        guard let oldest = pending.first else { return }
        let delay = max(0.1, oldest.deadline.timeIntervalSinceNow)
        watchdog = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.connected, !self.pending.isEmpty else { return }
                if Date() >= self.pending[0].deadline {
                    self.disconnected()
                }
            }
        }
    }

    // MARK: - Commands

    private func request(_ command: String, then handler: (([String]) -> Void)? = nil) {
        guard connected, let connection, pending.count < Self.maxPending else { return }
        pending.append((handler ?? { _ in }, Date().addingTimeInterval(Self.responseTimeout)))
        armWatchdog()
        connection.send(content: Data((command + "\n").utf8), completion: .contentProcessed { _ in })
    }

    private func poll() {
        guard connected, pending.isEmpty else { return }
        request("status") { [weak self] statusLines in
            guard let self else { return }
            self.request("currentsong") { [weak self] songLines in
                guard let self else { return }
                self.apply(status: MPDWire.parse(statusLines), song: MPDWire.parse(songLines))
            }
        }
    }

    private func apply(status: [String: String], song: [String: String]) {
        var state = MPDWire.state(status: status, song: song)
        // Compare ignoring updatedAt: a fresh timestamp alone is not a
        // change, and must not steal arbitration from other sources.
        var comparable = state
        comparable.updatedAt = lastState.updatedAt
        if comparable == lastState {
            return
        }
        if state.track == lastState.track, state.status == lastState.status {
            // Position only: publish so the seek bar moves, keeping the
            // old timestamp so arbitration does not churn.
            state.updatedAt = lastState.updatedAt
        } else {
            state.updatedAt = Date()
        }
        lastState = state
        onUpdate?(state.track == nil && state.status == .stopped ? nil : state)
    }

    private func scheduleQuickPoll() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            self.poll()
        }
    }
}