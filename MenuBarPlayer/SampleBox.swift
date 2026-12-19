import CoreAudio
import Foundation

/// Lock-protected ring buffer shared with the realtime IO proc.
///
/// Fixed storage, no allocation and no shifting on the audio thread:
/// collect() writes frames straight into the ring under a short lock.
/// take() (main queue, every 50 ms) copies out the valid range in order.
final class SampleBox {
    private let lock = NSLock()
    private var storage = [Float](repeating: 0, count: 16384)
    private var head = 0
    private var count = 0

    func collect(_ bufferList: UnsafePointer<AudioBufferList>) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer<AudioBufferList>(mutating: bufferList))
        guard let first = buffers.first else { return }
        // The mixdown tap delivers float32 buffers.
        let frameCount = Int(first.mDataByteSize) / MemoryLayout<Float>.size
        guard frameCount > 0, frameCount <= 8192 else { return }

        lock.lock()
        for frame in 0..<frameCount {
            var value: Float = 0
            for buffer in buffers {
                guard let data = buffer.mData else { continue }
                let channel = data.assumingMemoryBound(to: Float.self)
                if frame < Int(buffer.mDataByteSize) / MemoryLayout<Float>.size {
                    value += channel[frame] / Float(buffers.count)
                }
            }
            storage[head] = value
            head = (head + 1) % storage.count
            if count < storage.count {
                count += 1
            }
        }
        lock.unlock()
    }

    func take() -> [Float] {
        lock.lock()
        defer { lock.unlock() }
        guard count > 0 else { return [] }
        let n = min(count, 4096)
        var result = [Float]()
        result.reserveCapacity(n)
        var index = (head - n + storage.count) % storage.count
        for _ in 0..<n {
            result.append(storage[index])
            index = (index + 1) % storage.count
        }
        head = 0
        count = 0
        return result
    }

    func clear() {
        _ = take()
    }
}
