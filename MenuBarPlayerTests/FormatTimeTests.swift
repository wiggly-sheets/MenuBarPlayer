import Testing

@testable import MenuBarPlayer

@Suite("formatTime")
struct FormatTimeTests {
    @Test func hugeIntervalDoesNotTrap() {
        // Int(1e30) would trap; the clamp must cap it instead.
        #expect(formatTime(1e30) == formatTime(86_400_000))
    }

    @Test func negativeAndNilAreZero() {
        #expect(formatTime(-5) == "0:00")
        #expect(formatTime(nil) == "0:00")
    }

    @Test func basicValues() {
        #expect(formatTime(65) == "1:05")
        #expect(formatTime(3661) == "1:01:01")
    }
}