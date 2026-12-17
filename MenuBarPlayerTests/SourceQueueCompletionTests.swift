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

    @Test func foobarKodiJellyfinEmbyFetchQueueCompleteWhenNotRunning() {
        let foobar = FoobarSource(host: "127.0.0.1", port: 1)
        var foobarCompleted = false
        foobar.fetchQueue { items in
            #expect(items.isEmpty)
            foobarCompleted = true
        }
        #expect(foobarCompleted)

        let kodi = KodiSource(host: "127.0.0.1", port: 1, username: "")
        var kodiCompleted = false
        kodi.fetchQueue { items in
            #expect(items.isEmpty)
            kodiCompleted = true
        }
        #expect(kodiCompleted)

        let jellyfin = JellyfinSource(baseURL: "http://127.0.0.1:1")
        var jellyfinCompleted = false
        jellyfin.fetchQueue { items in
            #expect(items.isEmpty)
            jellyfinCompleted = true
        }
        #expect(jellyfinCompleted)

        let emby = EmbySource(baseURL: "http://127.0.0.1:1")
        var embyCompleted = false
        emby.fetchQueue { items in
            #expect(items.isEmpty)
            embyCompleted = true
        }
        #expect(embyCompleted)
    }

    @Test func fetchQueueCompletesAfterStopForAllSources() {
        let sources: [(String, PlaybackSource)] = [
            ("foobar", FoobarSource(host: "127.0.0.1", port: 1)),
            ("kodi", KodiSource(host: "127.0.0.1", port: 1, username: "")),
            ("jellyfin", JellyfinSource(baseURL: "http://127.0.0.1:1")),
            ("emby", EmbySource(baseURL: "http://127.0.0.1:1")),
        ]
        for (name, source) in sources {
            source.start()
            source.stop()
            var completed = false
            source.fetchQueue { items in
                #expect(items.isEmpty, "\(name)")
                completed = true
            }
            #expect(completed, "\(name)")
        }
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
