import Testing
@testable import MenuBarPlayer

@Suite("AppleScript target")
struct AppleScriptTargetTests {
    @Test("plain path becomes a POSIX file reference")
    func plainPath() {
        #expect(AppleScriptSource.targetExpression(forPath: "/Applications/Spotify.app") == "POSIX file \"/Applications/Spotify.app\"")
    }

    @Test("quotes and backslashes are escaped")
    func escapes() {
        #expect(AppleScriptSource.targetExpression(forPath: "/My Apps/Spoti\"fy\\Rock.app") == "POSIX file \"/My Apps/Spoti\\\"fy\\\\Rock.app\"")
    }
}
