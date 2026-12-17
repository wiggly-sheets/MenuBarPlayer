import AppKit
import Testing
@testable import MenuBarPlayer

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
        let dimmed = MenuBarView.dimmedArtwork(image)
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
