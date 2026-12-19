import Foundation
import Testing
@testable import MenuBarPlayer

@Suite("Shared helpers")
@MainActor
struct SharedHelpersTests {
    @Test func stableHashIsDeterministic() {
        #expect(ArtworkFileCache.stableHash("track.flac") == ArtworkFileCache.stableHash("track.flac"))
        #expect(ArtworkFileCache.stableHash("a") != ArtworkFileCache.stableHash("b"))
    }

    @Test func artworkCacheStoresReusesAndEvicts() {
        let cache = ArtworkFileCache()
        let first = cache.store("first", data: Data([1]))
        #expect(first != nil)
        #expect(cache.cached("first") == first)
        for index in 0..<20 {
            _ = cache.store("item-\(index)", data: Data([UInt8(index)]))
        }
        #expect(cache.cached("first") == nil)
        #expect(FileManager.default.fileExists(atPath: first!.path) == false)
        cache.reset(deleteFiles: true)
    }

    @Test func artworkCacheBacksOffFailures() {
        let cache = ArtworkFileCache()
        cache.markFailed("dead")
        #expect(cache.shouldRetry("dead") == false)
        cache.reset(deleteFiles: false)
        #expect(cache.shouldRetry("dead"))
    }

    @Test func predictedPositionOnlyAdvancesWhilePlaying() {
        let date = Date(timeIntervalSince1970: 100)
        let playing = PlaybackState(status: .playing, position: 10, updatedAt: date)
        #expect(playing.predictedPosition(at: date.addingTimeInterval(5)) == 15)
        let paused = PlaybackState(status: .paused, position: 10, updatedAt: date)
        #expect(paused.predictedPosition(at: date.addingTimeInterval(5)) == 10)
    }
}
