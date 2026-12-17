import AVFoundation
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

    @Test func eachFrequencyBinLandsInOnlyOneBand() {
        for bin in [2, 3, 4, 10, 50, 100, 200, 256] {
            var magnitudes = Array(repeating: Float(0), count: 512)
            magnitudes[bin] = 1.0
            let bands = SpectrumBands.map(magnitudes: magnitudes, sampleRate: 48000, count: 16)
            let loud = bands.filter { $0 > 0 }
            #expect(loud.count == 1, "bin \(bin) leaked across bands")
            #expect(loud.first ?? 0 > 0.99)
        }
    }

    @Test func badInputYieldsZeroBands() {
        #expect(SpectrumBands.map(magnitudes: [], sampleRate: 48000, count: 4) == [0, 0, 0, 0])
        #expect(SpectrumBands.map(magnitudes: [1], sampleRate: 0, count: 2) == [0, 0])
        #expect(SpectrumBands.map(magnitudes: [1, 1], sampleRate: 100, count: 2) == [0, 0])
    }

    @Test func highestBandIncludesItsUpperEdgeBin() {
        var magnitudes = Array(repeating: Float(0), count: 512)
        // 8 kHz input: high edge 3.9 kHz lands in bin 499.
        magnitudes[499] = 1.0
        let bands = SpectrumBands.map(magnitudes: magnitudes, sampleRate: 8000, count: 16)
        #expect(bands[15] > 0.99)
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
        #expect(abs(magnitudes[bin] - 1.0) < 0.02)
    }

    @Test @MainActor func fullScaleSineThroughAnalyzerMapsToFullBand() {
        let n = 2048
        let bin = 64
        let samples = (0..<n).map { Float(sin(2 * Double.pi * Double(bin) * Double($0) / Double(n))) }
        let bands = SpectrumAnalyzer.analyze(samples: samples, sampleRate: 48000, bandCount: 16)
        let peak = bands?.enumerated().max(by: { $0.element < $1.element })
        #expect(peak?.offset == 9)
        #expect((peak?.element ?? 0) > 0.99)
    }

    @Test @MainActor func shortFullScaleSineNormalizesWithMatchingWindow() {
        let n = 512
        let samples = (0..<n).map { Float(sin(2 * Double.pi * 256 * Double($0) / 2048)) }
        let bands = SpectrumAnalyzer.analyze(samples: samples, sampleRate: 48000, bandCount: 16)
        let peak = bands?.enumerated().max(by: { $0.element < $1.element })
        #expect(peak?.offset == 13)
        #expect((peak?.element ?? 0) > 0.99)
    }

    @Test func waveformBucketIndexClampsToRange() {
        #expect(WaveformBuckets.index(position: 0, duration: 200) == 0)
        #expect(WaveformBuckets.index(position: 100, duration: 200) == WaveformBuckets.count / 2)
        #expect(WaveformBuckets.index(position: 999, duration: 200) == WaveformBuckets.count - 1)
        #expect(WaveformBuckets.index(position: -5, duration: 200) == 0)
        #expect(WaveformBuckets.index(position: 10, duration: 0) == nil)
    }

    @Test func waveformRecordingMergesPeaksUpOnly() {
        var peaks = Array(repeating: Float(0), count: WaveformBuckets.count)
        peaks = WaveformBuckets.recording(peaks: peaks, position: 100, duration: 200, peak: 0.8)
        #expect(peaks[WaveformBuckets.count / 2] == 0.8)
        peaks = WaveformBuckets.recording(peaks: peaks, position: 100, duration: 200, peak: 0.2)
        #expect(peaks[WaveformBuckets.count / 2] == 0.8)
        let unchanged = WaveformBuckets.recording(peaks: peaks, position: 10, duration: 0, peak: 1)
        #expect(unchanged == peaks)
    }

    @Test func decodePeaksScansEveryFrameInBucket() throws {
        let rate = 8000.0
        let bucketCount = 4
        let framesPerBucket = 20_000
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("menubarplayer-peaks-" + UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: rate,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ]
            let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(framesPerBucket)) else {
                Issue.record("could not create PCM buffer")
                return
            }
            buffer.frameLength = AVAudioFrameCount(framesPerBucket)
            let samples = try #require(buffer.floatChannelData?[0])
            for bucket in 0..<bucketCount {
                for i in 0..<framesPerBucket { samples[i] = 0 }
                if bucket == 0 { samples[framesPerBucket - 1] = 0.75 }
                if bucket == 1 { samples[framesPerBucket / 2] = 0.4 }
                try file.write(from: buffer)
            }
        }
        let peaks = try #require(WaveformBuckets.decodePeaks(path: url.path, count: bucketCount, isCancelled: { false }))
        #expect(peaks.count == bucketCount)
        #expect(abs(peaks[0] - 0.75) < 0.01)
        #expect(abs(peaks[1] - 0.4) < 0.01)
        #expect(peaks[2] == 0)
        #expect(peaks[3] == 0)
    }

    @Test func decodePeaksMapsNondivisibleFramesAcrossAllChannels() throws {
        let rate = 8000.0
        let bucketCount = 4
        let totalFrames = 5
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("menubarplayer-peaks-short-" + UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: rate,
                AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ]
            let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(totalFrames)) else {
                Issue.record("could not create PCM buffer")
                return
            }
            buffer.frameLength = AVAudioFrameCount(totalFrames)
            let channels = try #require(buffer.floatChannelData)
            for channel in 0..<2 {
                for i in 0..<totalFrames { channels[channel][i] = 0 }
            }
            channels[0][1] = 0.5
            channels[1][4] = 0.8
            try file.write(from: buffer)
        }
        let peaks = try #require(WaveformBuckets.decodePeaks(path: url.path, count: bucketCount, isCancelled: { false }))
        #expect(peaks.count == bucketCount)
        #expect(abs(peaks[0] - 0.5) < 0.01)
        #expect(peaks[1] == 0)
        #expect(peaks[2] == 0)
        #expect(abs(peaks[3] - 0.8) < 0.01)
        #expect(WaveformBuckets.decodePeaks(path: url.path, count: bucketCount, isCancelled: { true }) == nil)
    }

    @Test func resolveFileKeepsExistingAbsolutePath() {
        let path = NSTemporaryDirectory() + "menubarplayer-resolve-" + UUID().uuidString + ".txt"
        FileManager.default.createFile(atPath: path, contents: Data("x".utf8))
        defer { try? FileManager.default.removeItem(atPath: path) }
        #expect(WaveformBuckets.resolveFile(path, durationSeconds: nil) == path)
    }

    @Test func resolveFileRejectsStreamsAndMissingFiles() {
        #expect(WaveformBuckets.resolveFile("https://example.com/track.flac", durationSeconds: nil) == nil)
        #expect(WaveformBuckets.resolveFile("smb://server/share/track.flac", durationSeconds: nil) == nil)
        let missing = "menubarplayer-missing-" + UUID().uuidString + "/gone.flac"
        #expect(WaveformBuckets.resolveFile(missing, durationSeconds: nil) == nil)
    }

    @Test func metadataQueryEscapesTitleAndFiltersAudio() {
        let query = WaveformBuckets.metadataQuery(title: #"Say "Hi" \ There"#)
        #expect(query.contains(#"kMDItemContentTypeTree == "public.audio""#))
        #expect(query.contains(#"Say \"Hi\" \\ There"#))
        #expect(query.contains("kMDItemTitle"))
        #expect(query.contains("kMDItemFSName"))
    }

    @Test func durationMatchesWithinTolerance() {
        #expect(WaveformBuckets.durationMatches(actual: 182, expected: 180))
        #expect(!WaveformBuckets.durationMatches(actual: 190, expected: 180))
        #expect(!WaveformBuckets.durationMatches(actual: 0, expected: 180))
    }

    @Test @MainActor func waveformStreamRegistryHidesAuthenticatedURL() {
        let remote = URL(string: "https://example.plex.direct:32400/library/parts/7/8/song.flac?X-Plex-Token=secret")!
        let handle = WaveformStreamRegistry.shared.register(remote)
        #expect(handle.hasPrefix("waveform-stream://"))
        #expect(!handle.contains("X-Plex-Token"))
        #expect(!handle.contains("secret"))
        #expect(WaveformStreamRegistry.shared.resolve(handle) == remote)
        #expect(WaveformStreamRegistry.shared.register(remote) == handle)
    }

    @Test @MainActor func waveformStreamRegistryRefreshesExistingOnRegister() {
        let registry = WaveformStreamRegistry()
        let first = URL(string: "https://example.com/0.flac")!
        let handle0 = registry.register(first)
        let handle1 = registry.register(URL(string: "https://example.com/1.flac")!)
        for index in 2..<16 {
            _ = registry.register(URL(string: "https://example.com/\(index).flac")!)
        }
        #expect(registry.register(first) == handle0)
        _ = registry.register(URL(string: "https://example.com/16.flac")!)
        #expect(registry.resolve(handle0) == first)
        #expect(registry.resolve(handle1) == nil)
    }

    @Test @MainActor func waveformStreamRegistryUnregisterAndClear() {
        let registry = WaveformStreamRegistry()
        let first = URL(string: "https://example.com/a.flac")!
        let second = URL(string: "https://example.com/b.flac")!
        let handleA = registry.register(first)
        let handleB = registry.register(second)
        registry.unregister(handleA)
        #expect(registry.resolve(handleA) == nil)
        #expect(registry.resolve(handleB) == second)
        #expect(registry.register(first) != handleA)
        registry.clear()
        #expect(registry.resolve(handleB) == nil)
    }
}

@Suite("waveform remote decode")
struct WaveformRemoteDecodeTests {
    @Test func unreachableURLYieldsNil() async {
        #expect(await WaveformBuckets.decodePeaks(url: URL(string: "http://127.0.0.1:9/nope.mp3")!) == nil)
    }
}
