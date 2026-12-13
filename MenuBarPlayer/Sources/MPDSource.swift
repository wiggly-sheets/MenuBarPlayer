import Foundation
import Network

/// Speaks the MPD protocol over TCP and polls it every two seconds.
@MainActor
final class MPDSource: PlaybackSource {
    let id: SourceID = .mpd
    var onUpdate: ((PlaybackState?) -> Void)?

    private let host: String
    private let port: UInt16
    private let queue = DispatchQueue(label: "com.zm.menubarplayer.mpd")

    private var connection: NWConnection?
    private var buffer = Data()
    private var lines: [String] = []
    private var pending: [([String]) -> Void] = []
    private var connected = false
    private var pollTimer: Timer?
    private var reconnect: Timer?
    private var lastState = PlaybackState.idle

    init(host: String, port: UInt16) {
        self.host = host
        self.port = port
    }

    func start() {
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
        connected = false
        pending.removeAll()
        connection?.cancel()
        connection = nil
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
            request(String(format: "seekcur %.3f", max(0, seconds)))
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
                guard let self else { return }
                switch newState {
                case .ready:
                    self.connected = true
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
        connection?.cancel()
        connection = nil
        onUpdate?(nil)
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
                guard let self else { return }
                if let data, !data.isEmpty {
                    self.buffer.append(data)
                    self.decode()
                }
                if error != nil || isComplete {
                    self.disconnected()
                    return
                }
                self.receive()
            }
        }
    }

    private func decode() {
        while let newline = buffer.firstIndex(of: 0x0A) {
            let lineData = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            guard let line = String(data: lineData, encoding: .utf8) else { continue }
            if line == "OK" {
                finishResponse()
            } else if line.hasPrefix("ACK") {
                finishResponse()
            } else {
                lines.append(line)
            }
        }
    }

    private func finishResponse() {
        guard !pending.isEmpty else {
            lines.removeAll()
            return
        }
        let handler = pending.removeFirst()
        let answer = lines
        lines.removeAll()
        handler(answer)
    }

    // MARK: - Commands

    private func request(_ command: String, then handler: (([String]) -> Void)? = nil) {
        guard connected, let connection else { return }
        pending.append(handler ?? { _ in })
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
        if state == lastState {
            return
        }
        // Keep the timestamp meaningful for arbitration: only a real change
        // of track or playback status counts as an update.
        state.updatedAt = Date()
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
