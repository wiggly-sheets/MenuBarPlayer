import AppKit
import Foundation
import Testing
@testable import MenuBarPlayer

@Suite("ArtworkStore")
@MainActor
struct ArtworkStoreTests {
    private func pngData() -> Data {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 4,
            pixelsHigh: 4,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        return rep.representation(using: .png, properties: [:])!
    }

    private func artworkURL(_ index: Int) -> URL {
        MediaRemoteWire.artworkURL(
            bundleIdentifier: "tv.plex.plexamp",
            contentItemIdentifier: "item-\(index)",
            title: "Song",
            artist: "Band"
        )!
    }

    @Test func seedIfMissingRestoresAfterClear() async {
        let store = ArtworkStore()
        let url = artworkURL(0)
        let data = pngData()
        store.seed(data: data, for: url)
        store.clear()

        store.seedIfMissing(data: data, for: url)

        #expect(await store.image(for: url) != nil)
        #expect(await store.smallImage(for: url) != nil)
    }

    @Test func seedIfMissingRestoresEvictedEntry() async {
        let store = ArtworkStore()
        let data = pngData()
        let first = artworkURL(0)
        store.seed(data: data, for: first)
        for index in 1...12 {
            store.seed(data: data, for: artworkURL(index))
        }

        store.seedIfMissing(data: data, for: first)

        #expect(await store.image(for: first) != nil)
    }

    @Test func inFlightSuccessAfterClearIsNotStored() async {
        let gate = ArtworkGate()
        let counter = ArtworkCounter()
        let url = artworkURL(5)
        let data = pngData()
        let store = ArtworkStore { _ in
            if counter.next() == 1 { return try await gate.wait() }
            return data
        }
        let task = Task { await store.image(for: url) }
        while !gate.started { await Task.yield() }
        store.clear()
        gate.resume(.success(data))
        #expect(await task.value == nil)
        #expect(await store.image(for: url) != nil)
        #expect(counter.value == 2)
    }

    @Test func inFlightFailureAfterClearDoesNotStartCooldown() async {
        let gate = ArtworkGate()
        let counter = ArtworkCounter()
        let url = artworkURL(6)
        let data = pngData()
        let store = ArtworkStore { _ in
            if counter.next() == 1 { return try await gate.wait() }
            return data
        }
        let task = Task { await store.image(for: url) }
        while !gate.started { await Task.yield() }
        store.clear()
        gate.resume(.failure(URLError(.timedOut)))
        #expect(await task.value == nil)
        #expect(await store.image(for: url) != nil)
        #expect(counter.value == 2)
    }

    @Test func cancelledAtStartDoesNotOrphanPending() async {
        let counter = ArtworkCounter()
        let url = artworkURL(7)
        let data = pngData()
        let store = ArtworkStore { _ in
            _ = counter.next()
            return data
        }
        let task = Task { await store.image(for: url) }
        task.cancel()
        #expect(await task.value == nil)
        #expect(counter.value == 0)
        #expect(await store.image(for: url) != nil)
        #expect(counter.value == 1)
    }

    @Test func cancelledOwnerSuccessReleasesPending() async {
        let gate = ArtworkGate()
        let counter = ArtworkCounter()
        let url = artworkURL(8)
        let data = pngData()
        let store = ArtworkStore { _ in
            if counter.next() == 1 { return try await gate.wait() }
            return data
        }
        let task = Task { await store.image(for: url) }
        while !gate.started { await Task.yield() }
        task.cancel()
        gate.resume(.success(data))
        #expect(await task.value == nil)
        #expect(await store.image(for: url) != nil)
        #expect(counter.value == 2)
    }

    @Test func cancelledOwnerFailureReleasesPendingAndSkipsCooldown() async {
        let gate = ArtworkGate()
        let counter = ArtworkCounter()
        let url = artworkURL(9)
        let data = pngData()
        let store = ArtworkStore { _ in
            if counter.next() == 1 { return try await gate.wait() }
            return data
        }
        let task = Task { await store.image(for: url) }
        while !gate.started { await Task.yield() }
        task.cancel()
        gate.resume(.failure(URLError(.timedOut)))
        #expect(await task.value == nil)
        #expect(await store.image(for: url) != nil)
        #expect(counter.value == 2)
    }

    @Test func cancelledWaiterDoesNotOrphanOwnerFetch() async {
        let gate = ArtworkGate()
        let counter = ArtworkCounter()
        let url = artworkURL(10)
        let data = pngData()
        let store = ArtworkStore { _ in
            if counter.next() == 1 { return try await gate.wait() }
            return data
        }
        let owner = Task { await store.image(for: url) }
        while !gate.started { await Task.yield() }
        let waiter = Task { await store.image(for: url) }
        for _ in 0..<5 { await Task.yield() }
        waiter.cancel()
        gate.resume(.success(data))
        #expect(await waiter.value == nil)
        #expect(await owner.value != nil)
        #expect(counter.value == 1)
        #expect(await store.image(for: url) != nil)
        #expect(counter.value == 1)
    }
}

@MainActor
private final class ArtworkGate {
    private var continuation: CheckedContinuation<Data, Error>?
    private(set) var started = false

    func wait() async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            started = true
        }
    }

    func resume(_ result: Result<Data, Error>) {
        let continuation = self.continuation
        self.continuation = nil
        switch result {
        case .success(let data): continuation?.resume(returning: data)
        case .failure(let error): continuation?.resume(throwing: error)
        }
    }
}

private final class ArtworkCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func next() -> Int {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        return count
    }

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }
}
