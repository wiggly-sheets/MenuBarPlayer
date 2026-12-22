import AppKit
import Testing
@testable import MenuBarPlayer

@Suite("visualizer sampling")
struct VisualizerSamplingTests {
    @Test func samplesBandsLinearly() {
        let two: [Float] = [0, 1]
        let first = VisualizerGeometry.sample(two, index: 1, count: 4) ?? -1
        let second = VisualizerGeometry.sample(two, index: 2, count: 4) ?? -1
        #expect(abs(first - CGFloat(1.0 / 3.0)) < 0.001)
        #expect(abs(second - CGFloat(2.0 / 3.0)) < 0.001)
        var bands = Array(repeating: Float(0), count: 16)
        bands[3] = 0.2
        bands[4] = 0.6
        let from16 = VisualizerGeometry.sample(bands, index: 1, count: 5) ?? -1
        #expect(abs(from16 - 0.5) < 0.001)
    }

    @Test func scopeKeepsMiddleBarInLowHalf() {
        let averages = VisualizerGeometry.scopeAverages([0.1, 0.1, 1, 0.1, 0.1])
        #expect(abs(averages.low - 0.4) < 0.001)
        #expect(abs(averages.high - 0.1) < 0.001)
        let empty = VisualizerGeometry.scopeAverages([])
        #expect(empty.low == 0.3 && empty.high == 0.3)
    }

    @Test func orbRingsStayInsideCanvasBounds() {
        for width in [CGFloat(22), 54, 100] {
            for height in [CGFloat(14), 30, 100] {
                for average in [CGFloat(0), 1] {
                    for y in [-1.0, -0.5, 0, 0.5, 1.0] {
                        for beat in [CGFloat(0), 1] {
                            let ring = VisualizerGeometry.orbRing(
                                width: width, height: height, average: average,
                                y: y, squash: 0.55 + 0.45 * beat, beat: beat
                            )
                            let maxX = width / 2 - 0.5
                            let maxY = height / 2 - 0.5
                            #expect(ring.radiusX >= 0 && ring.radiusX <= maxX + 0.001)
                            #expect(ring.radiusY >= 0 && ring.radiusY <= maxY + 0.001)
                            #expect(ring.offsetY + ring.radiusY <= maxY + 0.001)
                            #expect(-ring.offsetY + ring.radiusY <= maxY + 0.001)
                        }
                    }
                }
            }
        }
    }

    @Test func singleBarUsesLoudestBandAndRejectsBadIndexes() {
        let loudest = VisualizerGeometry.sample([0.1, 0.8, 0.2], index: 0, count: 1) ?? -1
        #expect(abs(loudest - 0.8) < 0.001)
        #expect(VisualizerGeometry.sample([], index: 0, count: 5) == nil)
        #expect(VisualizerGeometry.sample([0.5], index: 5, count: 5) == nil)
    }
}

@Suite("visualizer palette")
struct VisualizerPaletteTests {
    @Test func primaryTintResolvesPerAppearance() {
        let light = VisualizerPalette.resolving(.primary, appearance: NSAppearance(named: .aqua)!)
        let dark = VisualizerPalette.resolving(.primary, appearance: NSAppearance(named: .darkAqua)!)
        let lightRGB = light.tint.usingColorSpace(.sRGB)!
        let darkRGB = dark.tint.usingColorSpace(.sRGB)!
        #expect(lightRGB.redComponent < 0.2)
        #expect(darkRGB.redComponent > 0.8)
    }
}

@Suite("menu bar artwork")
struct MenuBarViewTests {
    @Test func dimmedArtworkGrayscalesAndDims() {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 4, bitsPerPixel: 32
        )!
        let raw = rep.bitmapData!
        raw[0] = 255; raw[1] = 0; raw[2] = 0; raw[3] = 255
        let cg = rep.cgImage!
        let image = NSImage(cgImage: cg, size: NSSize(width: 1, height: 1))
        let dimmed = StatusItemContentView.dimmedArtwork(image)
        #expect(dimmed != nil)
        guard let dimmed,
              let dimmedCG = dimmed.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        var pixels = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(
            data: &pixels, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.draw(dimmedCG, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        #expect(pixels[0] == pixels[1] && pixels[1] == pixels[2])
        #expect(pixels[3] > 80 && pixels[3] < 140)
    }
}
