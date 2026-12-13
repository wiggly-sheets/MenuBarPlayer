import Foundation

@MainActor
protocol PlaybackSource: AnyObject {
    var id: SourceID { get }
    var onUpdate: ((PlaybackState?) -> Void)? { get set }
    /// Non-fatal failure text for the UI (permission denied, helper down,
    /// server unreachable). nil clears it.
    var onError: ((String?) -> Void)? { get set }

    func start()
    func stop()
    func send(_ command: PlaybackCommand)
}
