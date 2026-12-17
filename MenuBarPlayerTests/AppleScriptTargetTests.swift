import Foundation
import Testing
@testable import MenuBarPlayer

@Suite("AppleScript target")
struct AppleScriptTargetTests {
    @Test("bundle id becomes an application id reference")
    func bundleIDExpression() {
        #expect(AppleScriptSource.applicationExpression(forBundleID: "com.apple.Music") == "application id \"com.apple.Music\"")
    }

    @Test("Spotify repeat sends boolean and reads true or false")
    func spotifyRepeatMapping() {
        let target = AppleScriptSource.applicationExpression(forBundleID: "com.spotify.client")
        #expect(AppleScriptSource.repeatScript(mode: .off, id: .spotify, target: target)
            == "tell application \(target) to set repeating to false")
        #expect(AppleScriptSource.repeatScript(mode: .all, id: .spotify, target: target)
            == "tell application \(target) to set repeating to true")
        #expect(AppleScriptSource.repeatScript(mode: .one, id: .spotify, target: target)
            == "tell application \(target) to set repeating to true")
        #expect(AppleScriptSource.repeatMode(id: .spotify, fields: ["repeat": "true"]) == .all)
        #expect(AppleScriptSource.repeatMode(id: .spotify, fields: ["repeat": "false"]) == .off)
        #expect(AppleScriptSource.repeatMode(id: .spotify, fields: ["repeat": ""]) == nil)
        #expect(AppleScriptSource.nextRepeatMode(.off, id: .spotify) == .all)
        #expect(AppleScriptSource.nextRepeatMode(.all, id: .spotify) == .off)
        #expect(AppleScriptSource.nextRepeatMode(.one, id: .spotify) == .off)
    }

    @Test("Apple Music and Swinsian repeat mappings stay correct")
    func musicAndSwinsianRepeatMapping() {
        let target = AppleScriptSource.applicationExpression(forBundleID: "com.apple.Music")
        #expect(AppleScriptSource.repeatScript(mode: .one, id: .appleMusic, target: target)
            == "tell application \(target) to set song repeat to one")
        #expect(AppleScriptSource.repeatScript(mode: .all, id: .appleMusic, target: target)
            == "tell application \(target) to set song repeat to all")
        #expect(AppleScriptSource.repeatScript(mode: .off, id: .appleMusic, target: target)
            == "tell application \(target) to set song repeat to off")
        #expect(AppleScriptSource.repeatMode(id: .appleMusic, fields: ["repeat": "one"]) == .one)
        #expect(AppleScriptSource.repeatMode(id: .appleMusic, fields: ["repeat": "all"]) == .all)
        #expect(AppleScriptSource.repeatMode(id: .appleMusic, fields: ["repeat": "off"]) == .off)
        #expect(AppleScriptSource.repeatMode(id: .swinsian, fields: [
            "repeatsingle": "true", "repeatqueue": "false",
        ]) == .one)
        #expect(AppleScriptSource.repeatMode(id: .swinsian, fields: [
            "repeatsingle": "false", "repeatqueue": "true",
        ]) == .all)
        #expect(AppleScriptSource.repeatMode(id: .swinsian, fields: [
            "repeatsingle": "false", "repeatqueue": "false",
        ]) == .off)
        #expect(AppleScriptSource.repeatMode(id: .swinsian, fields: [
            "repeatsingle": "", "repeatqueue": "",
        ]) == .off)
        #expect(AppleScriptSource.nextRepeatMode(.off, id: .appleMusic) == .all)
        #expect(AppleScriptSource.nextRepeatMode(.all, id: .appleMusic) == .one)
        #expect(AppleScriptSource.nextRepeatMode(.one, id: .appleMusic) == .off)
        #expect(AppleScriptSource.nextRepeatMode(.off, id: .swinsian) == .all)
        #expect(AppleScriptSource.nextRepeatMode(.all, id: .swinsian) == .one)
        #expect(AppleScriptSource.nextRepeatMode(.one, id: .swinsian) == .off)
        #expect(AppleScriptSource.nextRepeatMode(.off, id: nil) == .all)
    }

    @Test("Swinsian queue marks the matching current track")
    func swinsianQueueCurrentRow() {
        let output = "q:First\tArtist A\nq:Second\tArtist B\nq:Third\tArtist C\n"
        let items = AppleScriptSource.parseSwinsianQueue(
            output, currentTitle: "Second", currentArtist: "Artist B"
        )
        #expect(items.map { $0.position } == [0, 1, 2])
        #expect(items.map { $0.isCurrent } == [false, true, false])
        #expect(items[1].title == "Second")
        #expect(items[1].artist == "Artist B")
    }

    @Test("Swinsian queue marks no row without a match and only first duplicate")
    func swinsianQueueEdges() {
        let output = "q:Same\tArtist\nq:Same\tArtist\nq:Other\tArtist\nnoise\n"
        #expect(AppleScriptSource.parseSwinsianQueue(
            output, currentTitle: "Missing", currentArtist: "Artist"
        ).map { $0.isCurrent } == [false, false, false])
        #expect(AppleScriptSource.parseSwinsianQueue(
            output, currentTitle: "Same", currentArtist: "Artist"
        ).map { $0.isCurrent } == [true, false, false])
        #expect(AppleScriptSource.parseSwinsianQueue(
            output, currentTitle: "Other", currentArtist: "Wrong"
        ).map { $0.isCurrent } == [false, false, false])
        #expect(AppleScriptSource.parseSwinsianQueue(
            output, currentTitle: nil, currentArtist: nil
        ).map { $0.isCurrent } == [false, false, false])
    }

    @Test("AppleScript string literal escapes quotes and backslashes")
    func appleScriptLiteral() {
        #expect(AppleScriptSource.appleScriptLiteral("/tmp/a\"b\\c") == "\"/tmp/a\\\"b\\\\c\"")
    }

    @Test("AppleScript scripts sanitize newlines in emitted metadata fields")
    func scriptSanitizesMetadataNewlines() {
        let target = AppleScriptSource.applicationExpression(forBundleID: "com.spotify.client")
        let spotify = AppleScriptSource.readScript(id: .spotify, target: target)
        for snippet in [
            "title:\" & my cleanText(name of t)",
            "artist:\" & my cleanText(artist of t)",
            "album:\" & my cleanText(album of t)",
            "artwork:\" & my cleanText(artwork url of t)",
        ] {
            #expect(spotify.contains(snippet))
        }
        #expect(spotify.contains("set AppleScript's text item delimiters to {return, linefeed}"))
        #expect(spotify.contains("set AppleScript's text item delimiters to \" \""))

        let music = AppleScriptSource.readScript(id: .appleMusic, target: target)
        for snippet in [
            "title:\" & my cleanText(name of t)",
            "artist:\" & my cleanText(artist of t)",
            "album:\" & my cleanText(album of t)",
            "path:\" & my cleanText(loc)",
            "artworkfile:\" & my cleanText(artfile)",
        ] {
            #expect(music.contains(snippet))
        }

        let swinsian = AppleScriptSource.readScript(id: .swinsian, target: target)
        for snippet in [
            "title:\" & my cleanText(name of t)",
            "artist:\" & my cleanText(artist of t)",
            "album:\" & my cleanText(album of t)",
            "path:\" & my cleanText(loc)",
        ] {
            #expect(swinsian.contains(snippet))
        }
    }

    @Test("AppleScript state parsing refreshes playing timestamps and preserves paused ones")
    func stateTimestamps() {
        let now = Date(timeIntervalSince1970: 1_000)
        let old = Date(timeIntervalSince1970: 900)
        let bundleID = "com.spotify.client"
        let track = Track(title: "Song", artist: "Artist", album: "Album", duration: 200)
        let output = """
        state:playing
        title:Song
        artist:Artist
        album:Album
        duration:200
        position:10
        shuffle:false
        repeat:false
        """
        let previousPlaying = PlaybackState(
            track: track,
            status: .playing,
            position: 8,
            updatedAt: old,
            sourceBundleIdentifier: bundleID
        )
        let playing = AppleScriptSource.parseState(
            output,
            id: .spotify,
            bundleID: bundleID,
            now: now,
            previous: previousPlaying
        )
        #expect(playing?.track == track)
        #expect(playing?.position == 10)
        #expect(playing?.updatedAt == now)
        #expect(playing?.repeatMode == .off)

        let pausedOutput = output.replacingOccurrences(of: "state:playing", with: "state:paused")
        let previousPaused = PlaybackState(
            track: track,
            status: .paused,
            position: 8,
            updatedAt: old,
            sourceBundleIdentifier: bundleID
        )
        let paused = AppleScriptSource.parseState(
            pausedOutput,
            id: .spotify,
            bundleID: bundleID,
            now: now,
            previous: previousPaused
        )
        #expect(paused?.status == .paused)
        #expect(paused?.position == 10)
        #expect(paused?.updatedAt == old)

        let changedTrack = AppleScriptSource.parseState(
            pausedOutput.replacingOccurrences(of: "title:Song", with: "title:Other"),
            id: .spotify,
            bundleID: bundleID,
            now: now,
            previous: previousPaused
        )
        #expect(changedTrack?.updatedAt == now)
    }
}
