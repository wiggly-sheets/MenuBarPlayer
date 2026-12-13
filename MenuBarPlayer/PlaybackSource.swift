import Foundation

@MainActor
protocol PlaybackSource: AnyObject {
    var id: SourceID { get }
    var onUpdate: ((PlaybackState?) -> Void)? { get set }

    func start()
    func stop()
    func send(_ command: PlaybackCommand)
}
