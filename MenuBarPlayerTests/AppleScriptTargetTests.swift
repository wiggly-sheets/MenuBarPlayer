import Testing
@testable import MenuBarPlayer

@Suite("AppleScript target")
struct AppleScriptTargetTests {
    @Test("bundle id becomes an application id reference")
    func bundleIDExpression() {
        #expect(AppleScriptSource.applicationExpression(forBundleID: "com.apple.Music") == "application id \"com.apple.Music\"")
    }
}