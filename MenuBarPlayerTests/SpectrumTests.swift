import Foundation
import Testing

@testable import MenuBarPlayer

@Suite("Spectrum bands")
struct SpectrumTests {
    @Test func quietInputMapsToZeroBands() {
        let magnitudes = Array(repeating: Float(0), count: 512)
        let bands = SpectrumBands.map(magnitudes: magnitudes, sampleRate: 48000, count: 16)
        #expect(bands.count == 16)
        #expect(bands.allSatisfy { $0 == 0 })
    }

    @Test func loudLowFrequencyLandsInTheLowBands() {
        var magnitudes = Array(repeating: Float(0.001), count: 512)
        // Bin 2 at 48 kHz / 1024 FFT is about 94 Hz.
        magnitudes[2] = 1.0
        let bands = SpectrumBands.map(magnitudes: magnitudes, sampleRate: 48000, count: 16)
        let loudest = bands.enumerated().max(by: { $0.element < $1.element })?.offset ?? -1
        #expect(loudest >= 0 && loudest <= 3)
    }

    @Test func badInputYieldsZeroBands() {
        #expect(SpectrumBands.map(magnitudes: [], sampleRate: 48000, count: 4) == [0, 0, 0, 0])
        #expect(SpectrumBands.map(magnitudes: [1], sampleRate: 0, count: 2) == [0, 0])
    }

    @Test func fftPeaksAtTheSineBin() {
        let n = 1024
        let bin = 16
        var input = [Float](repeating: 0, count: n)
        for i in 0..<n {
            input[i] = Float(sin(2 * Double.pi * Double(bin) * Double(i) / Double(n)))
        }
        let magnitudes = SpectrumAnalyzer.fftMagnitudes(input)
        #expect(magnitudes.count == n / 2)
        let peak = magnitudes.enumerated().max(by: { $0.element < $1.element })?.offset ?? -1
        #expect(peak == bin)
        #expect(abs(magnitudes[bin] - 0.5) < 0.02)
    }
}
