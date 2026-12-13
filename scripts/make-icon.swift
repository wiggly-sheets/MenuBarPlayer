import AppKit
import Foundation

// Draws the app icon: a dark gradient rounded square with white waveform
// bars. Usage: swift scripts/make-icon.swift <output.png>

let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon-1024.png"
let size: CGFloat = 1024

let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()

let bounds = NSRect(x: 0, y: 0, width: size, height: size)
let corner: CGFloat = 230
let shape = NSBezierPath(roundedRect: bounds, xRadius: corner, yRadius: corner)
shape.addClip()

let gradient = NSGradient(colors: [
    NSColor(red: 0.16, green: 0.14, blue: 0.38, alpha: 1),
    NSColor(red: 0.45, green: 0.18, blue: 0.62, alpha: 1),
    NSColor(red: 0.92, green: 0.35, blue: 0.55, alpha: 1),
])!
gradient.draw(in: bounds, angle: 45)

// Five waveform bars, like the live visualizer in the menu bar.
let barHeights: [CGFloat] = [0.34, 0.58, 0.88, 0.62, 0.42]
let barWidth: CGFloat = 84
let gap: CGFloat = 52
let totalWidth = barWidth * CGFloat(barHeights.count) + gap * CGFloat(barHeights.count - 1)
var x = (size - totalWidth) / 2
NSColor.white.setFill()
for fraction in barHeights {
    let height = fraction * 460
    let y = (size - height) / 2
    let rect = NSRect(x: x, y: y, width: barWidth, height: height)
    NSBezierPath(roundedRect: rect, xRadius: barWidth / 2, yRadius: barWidth / 2).fill()
    x += barWidth + gap
}

image.unlockFocus()

guard let tiff = image.tiffRepresentation,
      let bitmap = NSBitmapImageRep(data: tiff),
      let png = bitmap.representation(using: .png, properties: [:]) else {
    fputs("error: could not render icon\n", stderr)
    exit(1)
}
try! png.write(to: URL(fileURLWithPath: outputPath))
print("Wrote \(outputPath)")
