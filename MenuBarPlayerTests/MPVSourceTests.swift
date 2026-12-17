import Darwin
import Foundation
import Testing

@testable import MenuBarPlayer

private final class FakeMPVServer {
    let path: String
    private let listenFD: Int32
    private let queue = DispatchQueue(label: "fake-mpv-server")

    init?() {
        let candidate = (NSTemporaryDirectory() as NSString)
            .appendingPathComponent("mpv-\(UUID().uuidString.prefix(8)).sock")
        guard candidate.utf8.count < 100 else { return nil }
        path = candidate
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        unlink(path)
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        path.withCString { cstr in
            withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
                let size = MemoryLayout.size(ofValue: ptr.pointee)
                ptr.withMemoryRebound(to: CChar.self, capacity: size) { dst in
                    _ = strlcpy(dst, cstr, size)
                }
            }
        }
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, listen(fd, 4) == 0 else {
            close(fd)
            return nil
        }
        listenFD = fd
    }

    func start() {
        let fd = listenFD
        queue.async {
            let client = accept(fd, nil, nil)
            close(fd)
            guard client >= 0 else { return }
            defer { close(client) }
            var buffer = Data()
            var chunk = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = recv(client, &chunk, chunk.count, 0)
                if count <= 0 { break }
                buffer.append(contentsOf: chunk[0..<count])
                while let newline = buffer.firstIndex(of: 0x0A) {
                    let line = Data(buffer[..<newline])
                    buffer.removeSubrange(buffer.startIndex...newline)
                    guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                          let requestID = object["request_id"] as? Int,
                          let command = object["command"] as? [Any] else { continue }
                    let property = command.count > 1 ? command[1] as? String : nil
                    var reply: [String: Any] = ["request_id": requestID]
                    switch property {
                    case "media-title":
                        reply["error"] = "success"
                        reply["data"] = "Fake Song"
                    case "pause":
                        reply["error"] = "success"
                        reply["data"] = false
                    default:
                        reply["error"] = "property unavailable"
                    }
                    guard let encoded = try? JSONSerialization.data(withJSONObject: reply) else { continue }
                    var payload = encoded
                    payload.append(0x0A)
                    payload.withUnsafeBytes { raw in
                        if let base = raw.baseAddress {
                            _ = send(client, base, payload.count, 0)
                        }
                    }
                }
            }
        }
    }

    func stop() {
        unlink(path)
    }
}

@Suite("mpv ipc")
struct MPVIPCTests {
    @Test @MainActor func pollPublishesWithoutWaitingForSocketClose() async throws {
        guard let server = FakeMPVServer() else {
            Issue.record("could not start fake unix socket server")
            return
        }
        server.start()
        let source = MPVSource(socketPath: server.path)
        defer {
            source.stop()
            server.stop()
        }
        var received: PlaybackState?
        source.onUpdate = { received = $0 }
        source.start()
        let deadline = Date().addingTimeInterval(1.2)
        while received == nil && Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(received?.track?.title == "Fake Song")
        #expect(received?.status == .playing)
    }
}
