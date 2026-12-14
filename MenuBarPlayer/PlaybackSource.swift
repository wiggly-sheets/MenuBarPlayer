import Foundation

@MainActor
protocol PlaybackSource: AnyObject {
    var id: SourceID { get }
    var onUpdate: ((PlaybackState?) -> Void)? { get set }
    /// Non-fatal failure text for the UI (permission denied, helper down,
    /// server unreachable). nil clears it.
    var onError: ((String?) -> Void)? { get set }

    /// Whether this source can list its playback queue.
    var supportsQueue: Bool { get }
    /// Whether queue items can be jumped to (playAtPosition honored).
    var supportsQueueJump: Bool { get }

    func start()
    func stop()
    func send(_ command: PlaybackCommand)
    func fetchQueue(completion: @escaping ([QueueItem]) -> Void)
}

extension PlaybackSource {
    var supportsQueue: Bool { false }
    var supportsQueueJump: Bool { false }

    func fetchQueue(completion: @escaping ([QueueItem]) -> Void) {
        completion([])
    }
}
