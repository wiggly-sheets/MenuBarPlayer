import AVFoundation
import CoreAudio
import Foundation
import os

@MainActor
final class SpectrumAnalyzer: ObservableObject {
    let display = SpectrumDisplay()
    var bands: [Float] { display.bands }
    var isRunning: Bool { display.isRunning }
    @Published private(set) var waveform: [Float] = Array(repeating: 0, count: WaveformBuckets.count)

    private var waveformTrackKey = ""
    private var waveformPosition: Double = 0
    private var waveformDuration: Double?

    @Published private(set) var precomputedWaveform: [Float] = []
    @Published private(set) var precomputedTrackKey = ""
    private var precomputeRequestedPath: String?
    private var precomputeGeneration = 0
    private var precomputeTask: Task<Void, Never>?
    private var precomputeDecodeTask: Task<[Float]?, Never>?

    private let logger = Logger(subsystem: "com.zm.menubarplayer", category: "spectrum")
    private let box = SampleBox()
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private var nextTapRetryDate: Date?
    private var tapRetryTimer: Timer?
    private let deviceListenerQueue = DispatchQueue(label: "com.zm.menubarplayer.spectrumdev")
    private var deviceListenerBlock: AudioObjectPropertyListenerBlock?
    private var drainTimer: Timer?
    private var sampleRate: Double = 48000
    private static let fftSize = 2048
    private static let hannWindow = makeHannWindow(count: fftSize)

    private static func makeHannWindow(count: Int) -> [Float] {
        guard count > 1 else { return count == 1 ? [1] : [] }
        return (0..<count).map {
            Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(count - 1)))
        }
    }


    /// Feeds the waveform seek bar; called from the popover's 1 s loop with
    /// the coordinator's current track and position. A new track key resets
    /// the recorded peaks.
    func notePlayback(trackKey: String, position: Double, duration: Double?) {
        if trackKey != waveformTrackKey {
            waveformTrackKey = trackKey
            waveformDuration = nil
            waveform = Array(repeating: 0, count: WaveformBuckets.count)
            precomputedWaveform = []
            precomputedTrackKey = trackKey
            precomputeRequestedPath = nil
            precomputeGeneration += 1
            precomputeTask?.cancel()
            precomputeTask = nil
            precomputeDecodeTask?.cancel()
            precomputeDecodeTask = nil
        }
        waveformPosition = position
        if let duration, duration > 0 { waveformDuration = duration }
    }

    /// Starts a one-off background decode of bucket peaks for a local
    /// file or a metadata lookup from a source without a path. Called from
    /// the popover loop; repeats for the same request are ignored, and a
    /// stale decode never publishes.
    func preparePrecompute(trackKey: String, path: String?, lookup: WaveformLookup? = nil) {
        let hasPath = !(path ?? "").isEmpty
        let hasLookup = lookup.map {
            !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } ?? false
        guard hasPath || hasLookup else {
            if !trackKey.isEmpty, trackKey != precomputedTrackKey {
                precomputedWaveform = []
                precomputedTrackKey = trackKey
                precomputeRequestedPath = nil
                precomputeGeneration += 1
                precomputeTask?.cancel()
                precomputeTask = nil
                precomputeDecodeTask?.cancel()
                precomputeDecodeTask = nil
            }
            return
        }
        let requestKey = hasPath ? path! : "lookup:" + lookup!.requestKey
        if precomputedTrackKey == trackKey, precomputeRequestedPath == requestKey { return }
        precomputedTrackKey = trackKey
        precomputeRequestedPath = requestKey
        precomputedWaveform = []
        precomputeGeneration += 1
        precomputeTask?.cancel()
        precomputeDecodeTask?.cancel()
        let generation = precomputeGeneration
        let requestedPath = hasPath ? path : nil
        let requestedLookup = hasPath ? nil : lookup
        let duration = requestedLookup?.duration ?? waveformDuration
        let resolvedRemoteURL = requestedPath?.hasPrefix("waveform-stream://") == true
            ? WaveformStreamRegistry.shared.resolve(requestedPath!)
            : nil
        let decodeTask = Task<[Float]?, Never>.detached(priority: .utility) {
            if let requestedPath {
                if let resolvedRemoteURL {
                    return await WaveformBuckets.decodePeaks(url: resolvedRemoteURL)
                }
                if requestedPath.hasPrefix("http://") || requestedPath.hasPrefix("https://") {
                    guard let remote = URL(string: requestedPath) else { return nil }
                    return await WaveformBuckets.decodePeaks(url: remote)
                }
                guard let resolved = WaveformBuckets.resolveFile(requestedPath, durationSeconds: duration) else { return nil }
                return WaveformBuckets.decodePeaks(path: resolved, isCancelled: { withUnsafeCurrentTask { $0?.isCancelled ?? false } })
            }
            guard let requestedLookup,
                  let resolved = WaveformBuckets.findLocalFile(
                    title: requestedLookup.title,
                    artist: requestedLookup.artist,
                    album: requestedLookup.album,
                    durationSeconds: requestedLookup.duration
                  ) else { return nil }
            return WaveformBuckets.decodePeaks(path: resolved, isCancelled: { withUnsafeCurrentTask { $0?.isCancelled ?? false } })
        }
        precomputeDecodeTask = decodeTask
        precomputeTask = Task { @MainActor [weak self] in
            let peaks = await decodeTask.value
            guard let self, !Task.isCancelled,
                  self.precomputeGeneration == generation, self.precomputedTrackKey == trackKey else { return }
            self.precomputeDecodeTask = nil
            if let peaks { self.precomputedWaveform = peaks }
        }
    }

    /// Drops any in-flight waveform decode, for example when the seek bar
    /// switches to Flat and decoding streams is no longer wanted.
    func cancelPrecompute() {
        guard precomputeTask != nil || precomputeDecodeTask != nil || precomputeRequestedPath != nil else { return }
        precomputeTask?.cancel()
        precomputeTask = nil
        precomputeDecodeTask?.cancel()
        precomputeDecodeTask = nil
        precomputeRequestedPath = nil
        precomputedWaveform = []
        precomputeGeneration += 1
    }

    /// Peaks to draw for a track: precomputed decode when available,
    /// else peaks recorded this session.
    func displayPeaks(trackKey: String) -> [Float] {
        if precomputedTrackKey == trackKey, !precomputedWaveform.isEmpty {
            return precomputedWaveform
        }
        return waveform
    }

    func start() {
        guard ioProcID == nil else { return }
        if let nextTapRetryDate, nextTapRetryDate > Date() { return }
        guard makeTap() else {
            logger.error("could not create the audio tap")
            scheduleTapRetry()
            return
        }
        nextTapRetryDate = nil
        tapRetryTimer?.invalidate()
        tapRetryTimer = nil
        installDeviceListenerIfNeeded()
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.drain() }
        }
        timer.tolerance = 0.01
        RunLoop.main.add(timer, forMode: .common)
        drainTimer = timer
        display.isRunning = true
    }

    func stop() {
        removeDeviceListener()
        nextTapRetryDate = nil
        tapRetryTimer?.invalidate()
        tapRetryTimer = nil
        drainTimer?.invalidate()
        drainTimer = nil
        Self.teardown(tapID: &tapID, aggregateID: &aggregateID, ioProcID: &ioProcID)
        box.clear()
        display.isRunning = false
        display.bands = Array(repeating: 0, count: display.bands.count)
    }

    /// Destroys every HAL object still held and resets the ids, so a
    /// partial makeTap() failure leaks nothing and a retry starts clean.
    nonisolated static func teardown(
        tapID: inout AudioObjectID,
        aggregateID: inout AudioObjectID,
        ioProcID: inout AudioDeviceIOProcID?
    ) {
        if let ioProcID, aggregateID != kAudioObjectUnknown {
            AudioDeviceStop(aggregateID, ioProcID)
            AudioDeviceDestroyIOProcID(aggregateID, ioProcID)
        }
        ioProcID = nil
        if aggregateID != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregateID)
            aggregateID = kAudioObjectUnknown
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = kAudioObjectUnknown
        }
    }

    // MARK: - Tap setup

    private func makeTap() -> Bool {
        guard let outputUID = defaultOutputDeviceUID() else { return false }

        let description = CATapDescription()
        description.name = "MenuBarPlayer Spectrum"
        let tapUUID = UUID()
        description.uuid = tapUUID
        description.isMono = true
        description.isMixdown = true
        description.isExclusive = true
        description.processes = []
        description.muteBehavior = .unmuted
        description.isPrivate = true

        var newTapID = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateProcessTap(description, &newTapID) == noErr else { return false }
        tapID = newTapID
        // Every failure past this point must destroy the tap again.
        var succeeded = false
        defer {
            if !succeeded {
                Self.teardown(tapID: &tapID, aggregateID: &aggregateID, ioProcID: &ioProcID)
            }
        }

        let composition: [String: Any] = [
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceNameKey: "MenuBarPlayer Spectrum",
            kAudioAggregateDeviceSubDeviceListKey: [
                [kAudioSubDeviceUIDKey: outputUID]
            ],
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapUIDKey: tapUUID.uuidString,
                    kAudioSubTapDriftCompensationKey: true,
                ]
            ],
            kAudioAggregateDeviceIsPrivateKey: true,
        ]

        var newAggregateID = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateAggregateDevice(composition as CFDictionary, &newAggregateID) == noErr else {
            return false
        }
        aggregateID = newAggregateID

        if let rate = nominalSampleRate(of: aggregateID) {
            sampleRate = rate
        }

        var procID: AudioDeviceIOProcID?
        let sampleBox = box
        let status = AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, nil) { _, inputData, _, _, _ in
            sampleBox.collect(inputData)
        }
        guard status == noErr, let procID else { return false }
        ioProcID = procID

        guard AudioDeviceStart(aggregateID, procID) == noErr else { return false }
        succeeded = true
        return true
    }

    // MARK: - Analysis

    private func drain() {
        let snapshot = box.take()
        if !snapshot.isEmpty, let duration = waveformDuration {
            let peak = snapshot.reduce(Float(0)) { max($0, abs($1)) }
            let updated = WaveformBuckets.recording(peaks: waveform, position: waveformPosition, duration: duration, peak: peak)
            if updated != waveform { waveform = updated }
        }
        guard let target = Self.analyze(samples: snapshot, sampleRate: sampleRate, bandCount: display.bands.count) else {
            decay()
            return
        }
        smooth(toward: target)
    }

    /// Windowed FFT bands from the latest samples, normalized so a
    /// full-scale sine maps to a full bar.
    static func analyze(samples: [Float], sampleRate: Double, bandCount: Int) -> [Float]? {
        guard samples.count >= 256 else { return nil }
        let validCount = min(samples.count, Self.fftSize)
        let window = validCount == Self.fftSize ? Self.hannWindow : Self.makeHannWindow(count: validCount)
        var input = [Float](repeating: 0, count: Self.fftSize)
        let sampleStart = samples.count - validCount
        let inputStart = Self.fftSize - validCount
        for index in 0..<validCount {
            input[inputStart + index] = samples[sampleStart + index] * window[index]
        }
        let gain = window.reduce(0, +) / Float(Self.fftSize)
        let magnitudes = Self.fftMagnitudes(input).map { gain > 0 ? $0 / gain : $0 }
        return SpectrumBands.map(magnitudes: magnitudes, sampleRate: sampleRate, count: bandCount)
    }

    /// Iterative radix-2 single-sided amplitude FFT, so an unwindowed
    /// full-scale sine has magnitude 1 at its bin. 2048 points every 50 ms
    /// costs nothing next to the audio stack and keeps this file free of
    /// Accelerate signature roulette.
    nonisolated static func fftMagnitudes(_ input: [Float]) -> [Float] {
        let n = input.count
        guard n > 1, (n & (n - 1)) == 0 else { return [] }
        var re = input
        var im = [Float](repeating: 0, count: n)

        // Bit-reversal permutation.
        var j = 0
        for i in 1..<n {
            var bit = n >> 1
            while j & bit != 0 {
                j ^= bit
                bit >>= 1
            }
            j ^= bit
            if i < j {
                re.swapAt(i, j)
                im.swapAt(i, j)
            }
        }

        var length = 2
        while length <= n {
            let angle = -2 * Double.pi / Double(length)
            let wlenRe = Float(cos(angle))
            let wlenIm = Float(sin(angle))
            for i in stride(from: 0, to: n, by: length) {
                var wRe: Float = 1
                var wIm: Float = 0
                for k in 0..<(length / 2) {
                    let uRe = re[i + k]
                    let uIm = im[i + k]
                    let vRe = re[i + k + length / 2] * wRe - im[i + k + length / 2] * wIm
                    let vIm = re[i + k + length / 2] * wIm + im[i + k + length / 2] * wRe
                    re[i + k] = uRe + vRe
                    im[i + k] = uIm + vIm
                    re[i + k + length / 2] = uRe - vRe
                    im[i + k + length / 2] = uIm - vIm
                    let nextWRe = wRe * wlenRe - wIm * wlenIm
                    let nextWIm = wRe * wlenIm + wIm * wlenRe
                    wRe = nextWRe
                    wIm = nextWIm
                }
            }
            length <<= 1
        }

        var magnitudes = [Float](repeating: 0, count: n / 2)
        for index in magnitudes.indices {
            magnitudes[index] = 2 * hypot(re[index], im[index]) / Float(n)
        }
        return magnitudes
    }

    private func smooth(toward target: [Float]) {
        let currentBands = display.bands
        var next = currentBands
        for index in target.indices {
            let current = currentBands[index]
            let goal = target[index]
            next[index] = goal > current ? current + (goal - current) * 0.85 : current + (goal - current) * 0.45
        }
        if next != currentBands { display.bands = next }
    }

    private func decay() {
        let currentBands = display.bands
        let next = currentBands.map { $0 * 0.65 }
        if next.allSatisfy({ $0 < 0.001 }) {
            let zeros = Array(repeating: Float(0), count: currentBands.count)
            if currentBands != zeros { display.bands = zeros }
        } else if next != currentBands {
            display.bands = next
        }
    }

    // MARK: - Device helpers

    private func defaultOutputDeviceUID() -> String? {
        var deviceID = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID
        ) == noErr else { return nil }
        return deviceUID(of: deviceID)
    }

    private func deviceUID(of deviceID: AudioObjectID) -> String? {
        var uid: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &uid) == noErr else { return nil }
        guard let uid else { return nil }
        return uid.takeRetainedValue() as String
    }

    private func nominalSampleRate(of deviceID: AudioObjectID) -> Double? {
        var rate: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &rate) == noErr else { return nil }
        return rate > 0 ? rate : nil
    }

    private func installDeviceListenerIfNeeded() {
        guard deviceListenerBlock == nil else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in self?.restartTapForDeviceChange() }
        }
        let status = AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject), &address, deviceListenerQueue, block
        )
        if status == noErr { deviceListenerBlock = block }
    }

    private func removeDeviceListener() {
        guard let deviceListenerBlock else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectRemovePropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject), &address, deviceListenerQueue, deviceListenerBlock
        )
        self.deviceListenerBlock = nil
    }

    private func restartTapForDeviceChange() {
        guard isRunning, ioProcID != nil else { return }
        Self.teardown(tapID: &tapID, aggregateID: &aggregateID, ioProcID: &ioProcID)
        box.clear()
        if makeTap() {
            nextTapRetryDate = nil
        } else {
            logger.error("audio tap failed after output switch")
            display.isRunning = false
            drainTimer?.invalidate()
            drainTimer = nil
            scheduleTapRetry()
        }
    }

    private func scheduleTapRetry() {
        nextTapRetryDate = Date().addingTimeInterval(30)
        tapRetryTimer?.invalidate()
        tapRetryTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.tapRetryTimer = nil
                self?.start()
            }
        }
    }

    deinit {
        drainTimer?.invalidate()
        tapRetryTimer?.invalidate()
        Self.teardown(tapID: &tapID, aggregateID: &aggregateID, ioProcID: &ioProcID)
    }
}
