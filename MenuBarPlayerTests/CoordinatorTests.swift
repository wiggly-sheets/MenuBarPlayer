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
    var supportsQueue = false
    var supportsQueueJump = false
    var fetchQueueHandler: ((@escaping ([QueueItem]) -> Void) -> Void)?

    init(id: SourceID) { self.id = id }

    func start() { started = true }
    func stop() { started = false }
    func send(_ command: PlaybackCommand) { sent.append(command) }
    func fetchQueue(completion: @escaping ([QueueItem]) -> Void) {
        if let fetchQueueHandler {
            fetchQueueHandler(completion)
        } else {
            completion([])
        }
    }
}

private func queue(_ count: Int) -> [QueueItem] {
    (0..<count).map { QueueItem(position: $0, title: "Track \($0)", artist: "Artist", isCurrent: $0 == 0) }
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

    @Test func lateCallbackFromReplacedSourceIsIgnored() {
        let coordinator = Coordinator()
        let old = FakeSource(id: .spotify)
        coordinator.attach(old)
        let oldUpdate = old.onUpdate
        let oldError = old.onError

        let replacement = FakeSource(id: .spotify)
        coordinator.attach(replacement)
        #expect(!old.started)
        #expect(old.onUpdate == nil)
        #expect(old.onError == nil)

        oldUpdate?(state("Old", .playing, at: 10))
        oldError?("old error")
        #expect(coordinator.state == .idle)
        #expect(coordinator.sourceErrors.isEmpty)

        replacement.onUpdate?(state("New", .playing, at: 20))
        #expect(coordinator.state.track?.title == "New")
        #expect(coordinator.activeSource == .spotify)
        replacement.onError?("new error")
        #expect(coordinator.sourceErrors[.spotify] == "new error")
    }

    @Test func lateCallbackFromDetachedSourceIsIgnoredAfterReattach() {
        let coordinator = Coordinator()
        let old = FakeSource(id: .mpd)
        coordinator.attach(old)
        let oldUpdate = old.onUpdate
        let oldError = old.onError

        coordinator.detach(.mpd)
        #expect(old.onUpdate == nil)
        #expect(old.onError == nil)

        let replacement = FakeSource(id: .mpd)
        coordinator.attach(replacement)
        oldUpdate?(state("Old", .playing, at: 10))
        oldError?("old error")
        #expect(coordinator.state == .idle)
        #expect(coordinator.sourceErrors.isEmpty)

        replacement.onUpdate?(state("New", .playing, at: 20))
        #expect(coordinator.state.track?.title == "New")
        #expect(coordinator.activeSource == .mpd)
    }

    @Test func relativeSeekClampsExtrapolationFromStaleTimestamp() {
        let coordinator = Coordinator()
        let mpd = FakeSource(id: .mpd)
        coordinator.attach(mpd)

        var playing = PlaybackState(
            track: Track(title: "T", artist: "A", duration: 100),
            status: .playing,
            position: 40,
            updatedAt: Date().addingTimeInterval(-3600)
        )
        coordinator.ingest(playing, from: .mpd)
        coordinator.send(.seekRelative(10))
        guard case .seek(let target)? = mpd.sent.last else {
            Issue.record("expected seek command")
            return
        }
        #expect(target == 100)
    }

    @Test func relativeSeekDoesNotExtrapolateWhenStoppedOrWithoutDuration() {
        let coordinator = Coordinator()
        let mpd = FakeSource(id: .mpd)
        coordinator.attach(mpd)

        let stopped = PlaybackState(
            track: Track(title: "T", artist: "A", duration: 100),
            status: .stopped,
            position: 10,
            updatedAt: Date(timeIntervalSince1970: 0)
        )
        coordinator.ingest(stopped, from: .mpd)
        coordinator.send(.seekRelative(5))
        guard case .seek(let stoppedTarget)? = mpd.sent.last else {
            Issue.record("expected seek command")
            return
        }
        #expect(stoppedTarget == 15)

        let noDuration = PlaybackState(
            track: Track(title: "T", artist: "A"),
            status: .playing,
            position: 5,
            updatedAt: Date()
        )
        coordinator.ingest(noDuration, from: .mpd)
        coordinator.send(.seekRelative(-10))
        guard case .seek(let lower)? = mpd.sent.last else {
            Issue.record("expected seek command")
            return
        }
        #expect(lower == 0)
    }

    @Test func relativeSeekExtrapolatesWhilePlayingAndClamps() {
        let coordinator = Coordinator()
        let mpd = FakeSource(id: .mpd)
        coordinator.attach(mpd)

        var playing = PlaybackState(
            track: Track(title: "T", artist: "A", duration: 100),
            status: .playing,
            position: 10,
            updatedAt: Date().addingTimeInterval(-2)
        )
        coordinator.ingest(playing, from: .mpd)
        coordinator.send(.seekRelative(10))
        guard case .seek(let target)? = mpd.sent.last else {
            Issue.record("expected seek command")
            return
        }
        #expect(abs(target - 22) < 0.5)

        // Clamp to duration after extrapolation.
        playing.position = 95
        playing.updatedAt = Date()
        coordinator.ingest(playing, from: .mpd)
        coordinator.send(.seekRelative(10))
        guard case .seek(let upper)? = mpd.sent.last else {
            Issue.record("expected seek command")
            return
        }
        #expect(upper == 100)

        // Clamp to zero after extrapolation.
        playing.position = 0
        playing.updatedAt = Date().addingTimeInterval(-1)
        coordinator.ingest(playing, from: .mpd)
        coordinator.send(.seekRelative(-10))
        guard case .seek(let lower)? = mpd.sent.last else {
            Issue.record("expected seek command")
            return
        }
        #expect(lower == 0)

        // Paused position is not extrapolated from a stale updatedAt.
        playing.status = .paused
        playing.position = 10
        playing.updatedAt = Date(timeIntervalSince1970: 0)
        coordinator.ingest(playing, from: .mpd)
        coordinator.send(.seekRelative(5))
        guard case .seek(let paused)? = mpd.sent.last else {
            Issue.record("expected seek command")
            return
        }
        #expect(paused == 15)
    }

    @Test func mediaRemoteQueueAvailabilityReprobesAfterSourceSwitch() {
        let coordinator = Coordinator()
        let mr = FakeSource(id: .mediaRemote)
        let mpd = FakeSource(id: .mpd)
        coordinator.attach(mr)
        coordinator.attach(mpd)

        var completions: [([QueueItem]) -> Void] = []
        mr.fetchQueueHandler = { completions.append($0) }

        var mrState = state("A", .playing, at: 10)
        mrState.sourceBundleIdentifier = "com.apple.Music"
        coordinator.ingest(mrState, from: .mediaRemote)
        #expect(completions.count == 1)
        completions[0](queue(2))
        #expect(coordinator.activeQueueAvailable)

        coordinator.ingest(state("M", .playing, at: 20), from: .mpd)
        coordinator.setPreferredSource(.mpd)
        #expect(!coordinator.activeQueueAvailable)

        // Returning to the same track must reprobe, not reuse the cleared flag.
        coordinator.setPreferredSource(.mediaRemote)
        #expect(coordinator.activeSource == .mediaRemote)
        #expect(completions.count == 2)
        #expect(!coordinator.activeQueueAvailable)
        completions[1](queue(2))
        #expect(coordinator.activeQueueAvailable)
    }

    @Test func staleMediaRemoteQueueProbeIsIgnored() {
        let coordinator = Coordinator()
        let mr = FakeSource(id: .mediaRemote)
        coordinator.attach(mr)

        var completions: [([QueueItem]) -> Void] = []
        mr.fetchQueueHandler = { completions.append($0) }

        coordinator.ingest(state("A", .playing, at: 10), from: .mediaRemote)
        coordinator.ingest(state("B", .playing, at: 20), from: .mediaRemote)
        #expect(completions.count == 2)

        completions[1](queue(2))
        #expect(coordinator.activeQueueAvailable)

        // Late completion from the previous track must not overwrite the new one.
        completions[0](queue(1))
        #expect(coordinator.activeQueueAvailable)

        // A fresh probe for the same track must ignore an older same-track probe.
        coordinator.refreshQueueProbe()
        #expect(completions.count == 3)
        let oldSameTrack = completions[2]
        coordinator.refreshQueueProbe()
        #expect(completions.count == 4)
        completions[3](queue(1))
        #expect(!coordinator.activeQueueAvailable)
        oldSameTrack(queue(2))
        #expect(!coordinator.activeQueueAvailable)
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

    @Test func localPathNotBorrowedWhenAlbumOrDurationDiffers() {
        let coordinator = Coordinator()
        coordinator.attach(FakeSource(id: .plexamp))
        coordinator.attach(FakeSource(id: .mediaRemote))
        coordinator.setSourcePriorityEnabled(true)
        coordinator.setSourcePriority([.mediaRemote, .plexamp])

        let stream = "https://example.plex.direct:32400/library/parts/1?X-Plex-Token=TEST"
        let pxState = PlaybackState(track: Track(title: "Song", artist: "Artist", album: "Album A", duration: 200, localPath: stream), status: .playing, position: 0, updatedAt: Date(timeIntervalSince1970: 10), sourceBundleIdentifier: "tv.plex.plexamp")

        let wrongAlbum = PlaybackState(track: Track(title: "Song", artist: "Artist", album: "Album B", duration: 200), status: .playing, position: 0, updatedAt: Date(timeIntervalSince1970: 20), sourceBundleIdentifier: "tv.plex.plexamp")
        coordinator.ingest(pxState, from: .plexamp)
        coordinator.ingest(wrongAlbum, from: .mediaRemote)
        #expect(coordinator.state.track?.localPath == nil)

        let wrongDuration = PlaybackState(track: Track(title: "Song", artist: "Artist", album: "Album A", duration: 230), status: .playing, position: 0, updatedAt: Date(timeIntervalSince1970: 30), sourceBundleIdentifier: "tv.plex.plexamp")
        coordinator.ingest(wrongDuration, from: .mediaRemote)
        #expect(coordinator.state.track?.localPath == nil)

        let sameTrack = PlaybackState(track: Track(title: "Song", artist: "Artist", album: "Album A", duration: 200.4), status: .playing, position: 0, updatedAt: Date(timeIntervalSince1970: 40), sourceBundleIdentifier: "tv.plex.plexamp")
        coordinator.ingest(sameTrack, from: .mediaRemote)
        #expect(coordinator.state.track?.localPath == stream)
    }

    @Test func localPathBorrowedFromPlexampWhenPlexampBundleIsNil() {
        let coordinator = Coordinator()
        coordinator.attach(FakeSource(id: .plexamp))
        coordinator.attach(FakeSource(id: .mediaRemote))
        coordinator.setSourcePriorityEnabled(true)
        coordinator.setSourcePriority([.mediaRemote, .plexamp])

        let stream = "https://example.plex.direct:32400/library/parts/1?X-Plex-Token=TEST"
        let pxState = PlaybackState(track: Track(title: "Song", artist: "Artist", localPath: stream), status: .playing, position: 0, updatedAt: Date(timeIntervalSince1970: 20), sourceBundleIdentifier: nil)
        let mrState = PlaybackState(track: Track(title: "Song", artist: "Artist"), status: .playing, position: 0, updatedAt: Date(timeIntervalSince1970: 10), sourceBundleIdentifier: "tv.plex.plexamp")
        coordinator.ingest(mrState, from: .mediaRemote)
        coordinator.ingest(pxState, from: .plexamp)

        #expect(coordinator.activeSource == .mediaRemote)
        #expect(coordinator.state.track?.localPath == stream)
    }

    @Test func localPathNotBorrowedWhenBundlesConflictAcrossNilCandidate() {
        let coordinator = Coordinator()
        coordinator.attach(FakeSource(id: .plexamp))
        coordinator.attach(FakeSource(id: .mediaRemote))
        coordinator.setSourcePriorityEnabled(true)
        coordinator.setSourcePriority([.mediaRemote, .plexamp])

        let stream = "https://example.plex.direct:32400/library/parts/1?X-Plex-Token=TEST"
        let pxState = PlaybackState(track: Track(title: "Song", artist: "Artist", localPath: stream), status: .playing, position: 0, updatedAt: Date(timeIntervalSince1970: 20), sourceBundleIdentifier: nil)
        let mrState = PlaybackState(track: Track(title: "Song", artist: "Artist"), status: .playing, position: 0, updatedAt: Date(timeIntervalSince1970: 10), sourceBundleIdentifier: "com.spotify.client")
        coordinator.ingest(mrState, from: .mediaRemote)
        coordinator.ingest(pxState, from: .plexamp)

        #expect(coordinator.activeSource == .mediaRemote)
        #expect(coordinator.state.track?.localPath == nil)
    }

    @Test func artworkNotBorrowedWhenWinningBundleIsNilAndSourceUnrelated() {
        let coordinator = Coordinator()
        coordinator.attach(FakeSource(id: .mpd))
        coordinator.attach(FakeSource(id: .appleMusic))
        coordinator.setSourcePriorityEnabled(true)
        coordinator.setSourcePriority([.mpd, .appleMusic])

        let art = URL(string: "menubarplayer-artwork://artwork/x")!
        let musicState = PlaybackState(track: Track(title: "Song", artist: "Artist", artworkURL: art), status: .playing, position: 0, updatedAt: Date(timeIntervalSince1970: 20), sourceBundleIdentifier: "com.apple.Music")
        let mpdState = PlaybackState(track: Track(title: "Song", artist: "Artist"), status: .playing, position: 0, updatedAt: Date(timeIntervalSince1970: 10), sourceBundleIdentifier: nil)
        coordinator.ingest(musicState, from: .appleMusic)
        coordinator.ingest(mpdState, from: .mpd)

        #expect(coordinator.activeSource == .mpd)
        #expect(coordinator.state.track?.artworkURL == nil)
    }

    @Test func artworkBorrowedByNowPlayingWithUnknownBundleFromAppleMusic() {
        let coordinator = Coordinator()
        coordinator.attach(FakeSource(id: .appleMusic))
        coordinator.attach(FakeSource(id: .mediaRemote))
        coordinator.setSourcePriorityEnabled(true)
        coordinator.setSourcePriority([.mediaRemote, .appleMusic])

        let art = URL(string: "menubarplayer-artwork://artwork/x")!
        let musicState = PlaybackState(track: Track(title: "Song", artist: "Artist", artworkURL: art), status: .playing, position: 0, updatedAt: Date(timeIntervalSince1970: 20), sourceBundleIdentifier: "com.apple.Music")
        let mrState = PlaybackState(track: Track(title: "Song", artist: "Artist"), status: .playing, position: 0, updatedAt: Date(timeIntervalSince1970: 10), sourceBundleIdentifier: nil)
        coordinator.ingest(musicState, from: .appleMusic)
        coordinator.ingest(mrState, from: .mediaRemote)

        #expect(coordinator.activeSource == .mediaRemote)
        #expect(coordinator.state.track?.artworkURL == art)
    }

    @Test func activeSourceBundleIDResolvesAppForDirectSources() {
        let coordinator = Coordinator()
        coordinator.attach(FakeSource(id: .iina))
        coordinator.attach(FakeSource(id: .vlc))
        coordinator.attach(FakeSource(id: .plexamp))

        coordinator.ingest(state("I", .playing, at: 10), from: .iina)
        #expect(coordinator.activeSourceBundleID == "com.colliderli.iina")
        coordinator.detach(.iina)

        coordinator.ingest(state("V", .playing, at: 20), from: .vlc)
        #expect(coordinator.activeSourceBundleID == "org.videolan.vlc")
        coordinator.detach(.vlc)

        coordinator.ingest(state("P", .playing, at: 30), from: .plexamp)
        #expect(coordinator.activeSourceBundleID == "tv.plex.plexamp")
        coordinator.detach(.plexamp)

        // State-reported bundle id wins over the source default.
        coordinator.attach(FakeSource(id: .vlc))
        var reported = state("V2", .playing, at: 40)
        reported.sourceBundleIdentifier = "com.example.other"
        coordinator.ingest(reported, from: .vlc)
        #expect(coordinator.activeSourceBundleID == "com.example.other")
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

    @Test func canSendHonorsSourceCapabilities() {
        let coordinator = Coordinator()
        let source = FakeSource(id: .mediaRemote)
        coordinator.attach(source)
        var blocked = state("Track", .playing)
        blocked.supportsStop = false
        blocked.supportsNext = false
        blocked.supportsPrevious = false
        blocked.supportsPlayPause = false
        blocked.supportsPause = false
        coordinator.ingest(blocked, from: .mediaRemote)
        #expect(!coordinator.canSend(.stop))
        #expect(!coordinator.canSend(.next))
        #expect(!coordinator.canSend(.previous))
        #expect(!coordinator.canSend(.playPause))
        coordinator.send(.next)
        coordinator.send(.stop)
        #expect(source.sent.isEmpty)

        var allowed = blocked
        allowed.supportsStop = nil
        allowed.supportsNext = nil
        allowed.supportsPrevious = nil
        allowed.supportsPlayPause = nil
        allowed.supportsPause = nil
        coordinator.ingest(allowed, from: .mediaRemote)
        #expect(coordinator.canSend(.stop))
        #expect(coordinator.canSend(.next))
        #expect(coordinator.canSend(.previous))
        #expect(coordinator.canSend(.playPause))
        coordinator.send(.next)
        #expect(source.sent == [.next])
    }

    @Test func canSendPlayPauseCapabilityFallbacks() {
        let coordinator = Coordinator()
        let source = FakeSource(id: .mediaRemote)
        coordinator.attach(source)
        var playing = state("Track", .playing)
        playing.supportsPlayPause = false
        playing.supportsPause = false
        playing.supportsPlay = true
        coordinator.ingest(playing, from: .mediaRemote)
        #expect(!coordinator.canSend(.playPause))
        playing.supportsPause = true
        coordinator.ingest(playing, from: .mediaRemote)
        #expect(coordinator.canSend(.playPause))

        var paused = state("Track", .paused)
        paused.supportsPlayPause = false
        paused.supportsPlay = false
        paused.supportsPause = true
        coordinator.ingest(paused, from: .mediaRemote)
        #expect(!coordinator.canSend(.playPause))
        paused.supportsPlay = true
        coordinator.ingest(paused, from: .mediaRemote)
        #expect(coordinator.canSend(.playPause))
    }

    @Test func duplicateSourcesSwitchIndependently() {
        let coordinator = Coordinator()
        let remote = FakeSource(id: .mediaRemote)
        let plex = FakeSource(id: .plexamp)
        coordinator.attach(remote)
        coordinator.attach(plex)
        #expect(coordinator.isAttached(.mediaRemote))
        #expect(coordinator.isAttached(.plexamp))

        var remoteState = state("Same", .playing, at: 10)
        remoteState.position = 30
        remoteState.supportsSeek = false
        remoteState.shuffle = nil
        remoteState.repeatMode = nil
        remoteState.sourceBundleIdentifier = "tv.plex.plexamp"
        var plexState = state("Same", .playing, at: 20)
        plexState.position = 31
        plexState.supportsSeek = true
        plexState.shuffle = true
        plexState.repeatMode = .all
        plexState.sourceBundleIdentifier = "tv.plex.plexamp"
        plexState.track?.localPath = "plex-stream"
        remote.onUpdate?(remoteState)
        plex.onUpdate?(plexState)

        coordinator.setPreferredSource(.mediaRemote)
        #expect(coordinator.activeSource == .mediaRemote)
        #expect(coordinator.state.position == 30)
        #expect(coordinator.state.supportsSeek == false)
        #expect(coordinator.state.shuffle == nil)
        #expect(coordinator.state.repeatMode == nil)

        coordinator.setPreferredSource(.plexamp)
        #expect(coordinator.activeSource == .plexamp)
        #expect(coordinator.state.position == 31)
        #expect(coordinator.state.supportsSeek == true)
        #expect(coordinator.state.shuffle == true)
        #expect(coordinator.state.repeatMode == .all)
        #expect(coordinator.state.track?.localPath == "plex-stream")

        coordinator.setPreferredSource(nil)
        #expect(coordinator.activeSource == .mediaRemote || coordinator.activeSource == .plexamp)
    }

}
