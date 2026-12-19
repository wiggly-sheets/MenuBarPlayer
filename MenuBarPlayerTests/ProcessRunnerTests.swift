import Foundation
import Testing
@testable import MenuBarPlayer

@Suite("Process runner")
struct ProcessRunnerTests {
    @Test func timeoutEscalatesFromTerminateToSIGKILL() {
        let started = Date()
        let outcome = ProcessRunner.run(
            "/usr/bin/perl",
            arguments: ["-e", "$SIG{TERM} = 'IGNORE'; sleep 5"],
            timeout: 0.1
        )
        let elapsed = Date().timeIntervalSince(started)
        #expect(outcome.started)
        #expect(outcome.status == nil)
        #expect(elapsed < 2)
    }
}
