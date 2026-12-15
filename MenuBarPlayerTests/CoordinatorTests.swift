import Foundation
import Testing

@testable import MenuBarPlayer

@MainActor
private final class FakeSource: PlaybackSource {
    let id: SourceID
    var onUpdate: ((PlaybackState?) -> Void)?
    var onError: ((String?) -> Void)?
    var sent: [PlaybackCommand] = []
    var started = false

    init(id: SourceID) { self.id = id }

    func start() { started = true }
    func stop() { started = false }
    func send(_ command: PlaybackCommand) { sent.append(command) }
}

private func state(_ title: String, _ status: PlaybackStatus, at seconds: TimeInterval = 0) -> PlaybackState {
    PlaybackState(
        track: Track(title: title, artist: "Artist"),
        status: status,
        position: 0,
        updatedAt: Date(timeIntervalSince1970: seconds)
    )
}

@Suite("Coordinator")
@MainActor
struct CoordinatorTests {
    @Test func playingBeatsPausedAndStopped() {
        let coordinator = Coordinator()
        let mpd = FakeSource(id: .mpd)
        let spotify = FakeSource(id: .spotify)
        coordinator.attach(mpd)
        coordinator.attach(spotify)

        coordinator.ingest(state("M", .paused), from: .mpd)
        coordinator.ingest(state("S", .playing), from: .spotify)

        #expect(coordinator.state.track?.title == "S")
        #expect(coordinator.activeSource == .spotify)
    }
    @Test func priorityDisabledUsesPlayingRank() {
        let coordinator = Coordinator()
        coordinator.attach(FakeSource(id: .mpd))
        coordinator.attach(FakeSource(id: .spotify))
        coordinator.setSourcePriority([.mpd, .mediaRemote, .spotify, .appleMusic])

        coordinator.ingest(state("S", .playing, at: 10), from: .spotify)
        coordinator.ingest(state("M", .paused, at: 20), from: .mpd)

        // Priority order is off: playing Spotify beats paused MPD.
        #expect(coordinator.state.track?.title == "S")
        #expect(coordinator.activeSource == .spotify)
    }

    @Test func priorityHoldsEvenWhenHigherSourcePaused() {
        let coordinator = Coordinator()
        coordinator.attach(FakeSource(id: .mpd))
        coordinator.attach(FakeSource(id: .spotify))

        coordinator.setSourcePriorityEnabled(true)
        coordinator.ingest(state("Old", .playing, at: 10), from: .spotify)
        coordinator.ingest(state("New", .playing, at: 20), from: .mpd)
        // Default priority puts Spotify above MPD: it holds.
        #expect(coordinator.state.track?.title == "Old")

        coordinator.ingest(state("Old", .paused, at: 30), from: .spotify)

        // Paused high-priority still beats the playing lower-priority source.
        #expect(coordinator.state.track?.title == "Old")
        #expect(coordinator.activeSource == .spotify)
    }

    @Test func customPriorityReordersWinner() {
        let coordinator = Coordinator()
        coordinator.attach(FakeSource(id: .mpd))
        coordinator.attach(FakeSource(id: .spotify))

        coordinator.setSourcePriorityEnabled(true)
        coordinator.ingest(state("S", .playing, at: 10), from: .spotify)
        coordinator.ingest(state("M", .paused, at: 20), from: .mpd)
        #expect(coordinator.activeSource == .spotify)

        coordinator.setSourcePriority([.mpd, .mediaRemote, .spotify, .appleMusic])

        #expect(coordinator.state.track?.title == "M")
        #expect(coordinator.activeSource == .mpd)
    }

    @Test func idleSourceDropsOut() {
        let coordinator = Coordinator()
        coordinator.attach(FakeSource(id: .mpd))
        coordinator.attach(FakeSource(id: .spotify))

        coordinator.ingest(state("S", .playing), from: .spotify)
        coordinator.ingest(.idle, from: .spotify)

        #expect(coordinator.state == .idle)
        #expect(coordinator.activeSource == nil)
    }

    @Test func preferredSourceWinsOverHigherRank() {
        let coordinator = Coordinator()
        coordinator.attach(FakeSource(id: .mpd))
        coordinator.attach(FakeSource(id: .spotify))

        coordinator.ingest(state("M", .paused), from: .mpd)
        coordinator.ingest(state("S", .playing), from: .spotify)
        coordinator.setPreferredSource(.mpd)

        #expect(coordinator.activeSource == .mpd)
        #expect(coordinator.state.track?.title == "M")
    }

    @Test func preferredSourceIdleShowsNothing() {
        let coordinator = Coordinator()
        coordinator.attach(FakeSource(id: .mpd))
        coordinator.attach(FakeSource(id: .spotify))
        coordinator.setPreferredSource(.mpd)

        coordinator.ingest(state("M", .paused), from: .mpd)
        coordinator.ingest(state("S", .playing), from: .spotify)
        #expect(coordinator.activeSource == .mpd)

        // Pinned source idle: show nothing, never fall back to Spotify.
        coordinator.ingest(nil, from: .mpd)
        #expect(coordinator.activeSource == nil)
        #expect(coordinator.state == .idle)

        // Unpinning restores arbitration.
        coordinator.setPreferredSource(nil)
        #expect(coordinator.activeSource == .spotify)
    }

    @Test func commandsReachTheActiveSourceOnly() {
        let coordinator = Coordinator()
        let mpd = FakeSource(id: .mpd)
        let spotify = FakeSource(id: .spotify)
        coordinator.attach(mpd)
        coordinator.attach(spotify)

        coordinator.ingest(state("M", .paused, at: 5), from: .mpd)
        coordinator.ingest(state("S", .playing, at: 10), from: .spotify)
        coordinator.send(.next)

        #expect(spotify.sent == [.next])
        #expect(mpd.sent.isEmpty)
    }

    @Test func incumbentKeptAtEqualRankDespiteOlderTimestamp() {
        let coordinator = Coordinator()
        coordinator.attach(FakeSource(id: .mpd))
        coordinator.attach(FakeSource(id: .spotify))

        coordinator.ingest(state("S", .playing, at: 10), from: .spotify)
        // Rival with a newer timestamp but the same rank must not steal
        // the session from the incumbent.
        coordinator.ingest(state("M", .playing, at: 20), from: .mpd)

        #expect(coordinator.state.track?.title == "S")
        #expect(coordinator.activeSource == .spotify)
    }

    @Test func detachedSourceIngestIsIgnored() {
        let coordinator = Coordinator()
        let spotify = FakeSource(id: .spotify)
        coordinator.attach(spotify)
        coordinator.attach(FakeSource(id: .mpd))

        coordinator.ingest(state("S", .playing, at: 10), from: .spotify)
        coordinator.detach(.spotify)
        // A known-bad id that is simply not attached any more.
        coordinator.ingest(state("M", .playing, at: 30), from: .appleMusic)

        #expect(coordinator.state == .idle)
        #expect(coordinator.activeSource == nil)
    }

    @Test func detachFallsBackToRemainingSource() {
        let coordinator = Coordinator()
        coordinator.attach(FakeSource(id: .mpd))
        coordinator.attach(FakeSource(id: .spotify))

        coordinator.ingest(state("M", .playing, at: 10), from: .mpd)
        coordinator.ingest(state("S", .paused, at: 20), from: .spotify)
        coordinator.detach(.mpd)

        #expect(coordinator.state.track?.title == "S")
        #expect(coordinator.activeSource == .spotify)
    }
}

@Suite("Menu bar text")
struct TrackTextTests {
    @Test func titleAndArtist() {
        let track = Track(title: "Song", artist: "Band")
        #expect(track.menuBarText(.titleAndArtist) == "Song — Band")
        #expect(track.menuBarText(.artistAndTitle) == "Band — Song")
        #expect(track.menuBarText(.titleOnly) == "Song")
        #expect(track.menuBarText(.artistOnly) == "Band")
    }

    @Test func missingArtistDoesNotLeaveADash() {
        let track = Track(title: "Song", artist: "  ")
        #expect(track.menuBarText(.titleAndArtist) == "Song")
        #expect(track.menuBarText(.artistAndTitle) == "Song")
    }

    @Test func arbitraryFieldCombinations() {
        let track = Track(title: "Song", artist: "Band", album: "Record")
        #expect(track.menuBarText(songTitle: true, artist: true, album: true) == "Song — Band — Record")
        #expect(track.menuBarText(songTitle: false, artist: true, album: true) == "Band — Record")
        #expect(track.menuBarText(songTitle: false, artist: false, album: true) == "Record")
        #expect(track.menuBarText(songTitle: false, artist: false, album: false) == "")
    }
}

@Suite("Coordinator artwork")
@MainActor
struct CoordinatorArtworkTests {
    @Test func coverArtBorrowedFromNowPlayingForSameTrack() {
        let coordinator = Coordinator()
        coordinator.attach(FakeSource(id: .appleMusic))
        coordinator.attach(FakeSource(id: .mediaRemote))
        coordinator.setSourcePriorityEnabled(true)
        coordinator.setSourcePriority([.appleMusic, .mediaRemote, .spotify, .mpd])

        let art = URL(string: "menubarplayer-artwork://artwork/x")!
        let musicState = PlaybackState(track: Track(title: "Song", artist: "Artist"), status: .playing, position: 0, updatedAt: Date(timeIntervalSince1970: 10), sourceBundleIdentifier: "com.apple.Music")
        let mrState = PlaybackState(track: Track(title: "Song", artist: "Artist", artworkURL: art), status: .playing, position: 0, updatedAt: Date(timeIntervalSince1970: 20), sourceBundleIdentifier: "com.apple.Music")
        coordinator.ingest(mrState, from: .mediaRemote)
        coordinator.ingest(musicState, from: .appleMusic)

        #expect(coordinator.activeSource == .appleMusic)
        #expect(coordinator.state.track?.artworkURL == art)

        let otherState = PlaybackState(track: Track(title: "Other", artist: "Artist"), status: .playing, position: 0, updatedAt: Date(timeIntervalSince1970: 30), sourceBundleIdentifier: "com.apple.Music")
        coordinator.ingest(otherState, from: .appleMusic)
        #expect(coordinator.state.track?.artworkURL == nil)
    }

    @Test func localPathBorrowedFromSameTrackCandidate() {
        let coordinator = Coordinator()
        coordinator.attach(FakeSource(id: .plexamp))
        coordinator.attach(FakeSource(id: .mediaRemote))
        coordinator.setSourcePriorityEnabled(true)
        coordinator.setSourcePriority([.mediaRemote, .plexamp])

        let stream = "https://example.plex.direct:32400/library/parts/1?X-Plex-Token=TEST"
        let mrState = PlaybackState(track: Track(title: "Song", artist: "Artist"), status: .playing, position: 0, updatedAt: Date(timeIntervalSince1970: 10), sourceBundleIdentifier: "tv.plex.plexamp")
        let pxState = PlaybackState(track: Track(title: "Song", artist: "Artist", localPath: stream), status: .playing, position: 0, updatedAt: Date(timeIntervalSince1970: 20), sourceBundleIdentifier: "tv.plex.plexamp")
        coordinator.ingest(pxState, from: .plexamp)
        coordinator.ingest(mrState, from: .mediaRemote)

        #expect(coordinator.activeSource == .mediaRemote)
        #expect(coordinator.state.track?.localPath == stream)

        let otherState = PlaybackState(track: Track(title: "Other", artist: "Artist"), status: .playing, position: 0, updatedAt: Date(timeIntervalSince1970: 30), sourceBundleIdentifier: "tv.plex.plexamp")
        coordinator.ingest(otherState, from: .mediaRemote)
        #expect(coordinator.state.track?.localPath == nil)
    }

    @Test func canSeekRequiresExplicitTrueForMediaRemote() {
        let coordinator = Coordinator()
        coordinator.attach(FakeSource(id: .mediaRemote))
        var s = state("T", .playing)
        s.track?.duration = 100

        coordinator.ingest(s, from: .mediaRemote)
        #expect(!coordinator.canSeek)
        s.supportsSeek = false
        coordinator.ingest(s, from: .mediaRemote)
        #expect(!coordinator.canSeek)
        s.supportsSeek = true
        coordinator.ingest(s, from: .mediaRemote)
        #expect(coordinator.canSeek)
    }

    @Test func canSeekForOtherSourcesNeedsDurationAndNoOptOut() {
        let coordinator = Coordinator()
        coordinator.attach(FakeSource(id: .mpd))
        var s = state("T", .playing)

        coordinator.ingest(s, from: .mpd)
        #expect(!coordinator.canSeek)
        s.track?.duration = 100
        coordinator.ingest(s, from: .mpd)
        #expect(coordinator.canSeek)
        s.supportsSeek = false
        coordinator.ingest(s, from: .mpd)
        #expect(!coordinator.canSeek)
    }
}
