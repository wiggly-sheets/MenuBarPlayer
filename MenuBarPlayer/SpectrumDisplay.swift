import Combine
import Foundation

/// Captures the system output mix through a CoreAudio process tap and turns it
/// into spectrum bands. The tap never alters what the user hears
/// (CATapUnmuted). If the tap cannot be created the analyzer reports itself
/// unavailable and the UI falls back to an animated waveform.
@MainActor
final class SpectrumDisplay: ObservableObject {
    @Published var bands: [Float] = Array(repeating: 0, count: 16)
    @Published var isRunning = false
}
