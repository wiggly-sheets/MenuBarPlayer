import Foundation

/// Runs one-shot helper processes with a hard timeout, so a hung child
/// cannot wedge the caller. Shared by Spectrum's Spotlight lookup and the
/// MediaRemote helper.
enum ProcessRunner {
    struct Outcome {
        let started: Bool
        /// nil when the process had to be terminated after the timeout.
        let status: Int32?
    }

    static func run(
        _ executable: String,
        arguments: [String],
        timeout: TimeInterval,
        stdout: Any? = nil
    ) -> Outcome {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = stdout ?? FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return Outcome(started: false, status: nil)
        }
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        if process.isRunning {
            process.terminate()
            let stopDeadline = Date().addingTimeInterval(0.5)
            while process.isRunning && Date() < stopDeadline {
                Thread.sleep(forTimeInterval: 0.02)
            }
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            process.waitUntilExit()
            return Outcome(started: true, status: nil)
        }
        process.waitUntilExit()
        return Outcome(started: true, status: process.terminationStatus)
    }
}
