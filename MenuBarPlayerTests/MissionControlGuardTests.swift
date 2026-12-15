import CoreGraphics
import Foundation
import Testing

@testable import MenuBarPlayer

@Suite("Mission Control guard")
struct MissionControlGuardTests {
    private func window(layer: Int = 19, pid: Int = 42, width: Double, height: Double) -> [String: Any] {
        [
            kCGWindowLayer as String: layer,
            kCGWindowOwnerPID as String: pid,
            kCGWindowBounds as String: ["X": 0, "Y": 0, "Width": width, "Height": height],
        ]
    }

    @Test func fullScreenWindowManagerShieldCounts() {
        let shield = window(width: 900, height: 700)
        #expect(MissionControlGuard.isActive(
            windows: [shield],
            screenSizes: [CGSize(width: 1600, height: 1000)],
            isWindowManager: { $0 == 42 }
        ))
    }

    @Test func otherProcessOrSmallWindowDoesNotCount() {
        let small = window(width: 100, height: 100)
        let otherApp = window(pid: 99, width: 900, height: 700)
        #expect(!MissionControlGuard.isActive(
            windows: [small, otherApp],
            screenSizes: [CGSize(width: 1600, height: 1000)],
            isWindowManager: { $0 == 42 }
        ))
    }
}
