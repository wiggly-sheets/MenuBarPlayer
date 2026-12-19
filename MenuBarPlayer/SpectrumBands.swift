import Foundation

/// Pure frequency-band mapping, so it can be unit tested without audio hardware.
enum SpectrumBands {
    static func map(magnitudes: [Float], sampleRate: Double, count: Int) -> [Float] {
        guard !magnitudes.isEmpty, sampleRate > 0, count > 0 else {
            return Array(repeating: 0, count: max(0, count))
        }
        let binWidth = sampleRate / Double(magnitudes.count * 2)
        let low = 50.0
        let high = min(12000.0, sampleRate / 2 - 100)
        guard high > low else { return Array(repeating: 0, count: count) }
        var bands: [Float] = []
        bands.reserveCapacity(count)
        func edge(_ fraction: Double) -> Double {
            low * pow(high / low, fraction)
        }
        var startBin = min(magnitudes.count - 1, max(1, Int(floor(edge(0) / binWidth))))
        for index in 0..<count {
            let nextEdgeBin = Int(floor(edge(Double(index + 1) / Double(count)) / binWidth))
            let endBin: Int
            if index == count - 1 {
                endBin = min(magnitudes.count, max(startBin + 1, nextEdgeBin + 1))
            } else {
                endBin = min(magnitudes.count - 1, max(startBin + 1, nextEdgeBin))
            }
            var peak: Float = 0
            for bin in startBin..<endBin {
                peak = max(peak, magnitudes[bin])
            }
            // Map roughly [-60 dB, 0 dB] to [0, 1].
            let decibels = 20 * log10(max(peak, 1e-6))
            bands.append(min(1, max(0, (decibels + 60) / 60)))
            if index < count - 1 {
                startBin = endBin
            }
        }
        return bands
    }
}
