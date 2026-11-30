import AppKit

// Offscreen render check: runs the real simulation and drawing code into a
// bitmap, so the effect can be verified without covering the screen.
let width = 900
let height = 600

let view = IceView(
    frame: NSRect(x: 0, y: 0, width: width, height: height),
    intensity: 1,
    animated: false
)
for _ in 0..<180 {
    view.advance(1.0 / 60.0)
}

guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: width,
    pixelsHigh: height,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .calibratedRGB,
    bytesPerRow: width * 4,
    bitsPerPixel: 32
), let context = NSGraphicsContext(bitmapImageRep: rep), let data = rep.bitmapData else {
    print("render-check: could not create bitmap context")
    exit(2)
}

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = context
view.draw(view.bounds)
context.flushGraphics()
NSGraphicsContext.restoreGraphicsState()

var painted = 0
var maxAlpha = 0
var topHalf = 0
var bottomHalf = 0
for y in 0..<height {
    for x in 0..<width {
        let alpha = Int(data[(y * width + x) * 4 + 3])
        if alpha > 0 {
            painted += 1
            if y < height / 2 { topHalf += 1 } else { bottomHalf += 1 }
        }
        if alpha > maxAlpha { maxAlpha = alpha }
    }
}

print("particles=\(view.particleCount) painted=\(painted) maxAlpha=\(maxAlpha) top=\(topHalf) bottom=\(bottomHalf)")
exit(painted > 500 && maxAlpha > 100 ? 0 : 1)
