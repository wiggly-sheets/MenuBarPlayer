import Foundation
import Testing
@testable import MenuBarPlayer

@Suite("Source queue completion")
@MainActor
struct SourceQueueCompletionTests {
    @Test func jriverFetchQueueCompletesWhenNotRunning() {
        let source = JRiverSource(host: "127.0.0.1", port: 1, username: "")
        var completed = false
        source.fetchQueue { items in
            #expect(items.isEmpty)
            completed = true
        }
        #expect(completed)
    }

    @Test func lyrionFetchQueueCompletesWhenNotRunning() {
        let source = LyrionSource(host: "127.0.0.1", port: 1)
        var completed = false
        source.fetchQueue { items in
            #expect(items.isEmpty)
            completed = true
        }
        #expect(completed)
    }

    @Test func fetchQueueCompletesAfterStop() {
        let jriver = JRiverSource(host: "127.0.0.1", port: 1, username: "")
        jriver.start()
        jriver.stop()
        var jriverCompleted = false
        jriver.fetchQueue { _ in jriverCompleted = true }
        #expect(jriverCompleted)

        let lyrion = LyrionSource(host: "127.0.0.1", port: 1)
        lyrion.start()
        lyrion.stop()
        var lyrionCompleted = false
        lyrion.fetchQueue { _ in lyrionCompleted = true }
        #expect(lyrionCompleted)
    }
}
