import Foundation

final class BoundedDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let maxBytes: Int64
    private let lock = NSLock()
    private var continuation: CheckedContinuation<URL?, Never>?
    private var pendingResult: URL?
    private var cancelled = false

    init(maxBytes: Int64) {
        self.maxBytes = maxBytes
    }

    func start(_ session: URLSession, url: URL, continuation: CheckedContinuation<URL?, Never>) {
        lock.lock()
        if cancelled {
            lock.unlock()
            continuation.resume(returning: nil)
            return
        }
        self.continuation = continuation
        lock.unlock()
        session.downloadTask(with: url).resume()
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let orphan = pendingResult
        pendingResult = nil
        lock.unlock()
        if let orphan { try? FileManager.default.removeItem(at: orphan) }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        if totalBytesWritten > maxBytes || totalBytesExpectedToWrite > maxBytes {
            downloadTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let http = downloadTask.response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else { return }
        let size = ((try? FileManager.default.attributesOfItem(atPath: location.path)[.size]) as? NSNumber)?.int64Value ?? Int64.max
        guard size <= maxBytes else { return }
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("waveform-download-\(UUID().uuidString)")
        guard (try? FileManager.default.moveItem(at: location, to: destination)) != nil else { return }
        lock.lock()
        if cancelled {
            lock.unlock()
            try? FileManager.default.removeItem(at: destination)
            return
        }
        pendingResult = destination
        lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        let result = pendingResult
        pendingResult = nil
        let wasCancelled = cancelled
        lock.unlock()
        continuation?.resume(returning: wasCancelled || error != nil ? nil : result)
        if wasCancelled, let result { try? FileManager.default.removeItem(at: result) }
    }
}
