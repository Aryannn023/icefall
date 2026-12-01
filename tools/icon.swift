import AppKit

// Draws the app icon — a six-armed ice crystal on a cold gradient — and packs it
// into an .icns, so the repository carries source instead of a binary blob.

func draw(size: Int) -> NSBitmapImageRep {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .calibratedRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ), let context = NSGraphicsContext(bitmapImageRep: rep) else {
        fatalError("icon: could not create a bitmap")
    }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context

    let side = CGFloat(size)
    let canvas = NSRect(x: 0, y: 0, width: side, height: side)
    let radius = side * 0.225
    let shape = NSBezierPath(roundedRect: canvas, xRadius: radius, yRadius: radius)
    shape.addClip()

    let sky = NSColor(srgbRed: 0.20, green: 0.47, blue: 0.68, alpha: 1)
    let deep = NSColor(srgbRed: 0.03, green: 0.09, blue: 0.20, alpha: 1)
    NSGradient(starting: sky, ending: deep)?.draw(in: canvas, angle: -90)

    let glowRect = NSRect(x: side * 0.16, y: side * 0.16, width: side * 0.68, height: side * 0.68)
    NSColor(srgbRed: 0.78, green: 0.94, blue: 1.0, alpha: 0.16).setFill()
    NSBezierPath(ovalIn: glowRect).fill()

    let centre = side / 2
    let arm = side * 0.335
    let crystal = NSBezierPath()
    crystal.lineWidth = max(1.0, side * 0.032)
    crystal.lineCapStyle = .round
    crystal.lineJoinStyle = .round

    for index in 0..<6 {
        let angle = CGFloat(index) * .pi / 3
        let dx = cos(angle)
        let dy = sin(angle)

        crystal.move(to: NSPoint(x: centre, y: centre))
        crystal.line(to: NSPoint(x: centre + dx * arm, y: centre + dy * arm))

        for (fraction, length) in [(CGFloat(0.56), CGFloat(0.30)), (0.30, 0.20)] {
            let baseX = centre + dx * arm * fraction
            let baseY = centre + dy * arm * fraction
            for sign in [CGFloat(1), -1] {
                let branchAngle = angle + sign * 0.92
                crystal.move(to: NSPoint(x: baseX, y: baseY))
                crystal.line(to: NSPoint(
                    x: baseX + cos(branchAngle) * arm * length,
                    y: baseY + sin(branchAngle) * arm * length
                ))
            }
        }
    }

    NSColor(srgbRed: 0.93, green: 0.98, blue: 1.0, alpha: 1).setStroke()
    crystal.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let variants: [(Int, [String])] = [
    (16, ["icon_16x16.png"]),
    (32, ["icon_16x16@2x.png", "icon_32x32.png"]),
    (64, ["icon_32x32@2x.png"]),
    (128, ["icon_128x128.png"]),
    (256, ["icon_128x128@2x.png", "icon_256x256.png"]),
    (512, ["icon_256x256@2x.png", "icon_512x512.png"]),
    (1024, ["icon_512x512@2x.png"]),
]

let output = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "AppIcon.icns")
let iconset = URL(fileURLWithPath: NSTemporaryDirectory())
    .appendingPathComponent("Icefall-\(UUID().uuidString).iconset")

try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

for (size, names) in variants {
    guard let png = draw(size: size).representation(using: .png, properties: [:]) else {
        fatalError("icon: could not encode \(size)px")
    }
    for name in names {
        try png.write(to: iconset.appendingPathComponent(name))
    }
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", output.path]
try iconutil.run()
iconutil.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)

guard iconutil.terminationStatus == 0 else {
    print("icon: iconutil failed")
    exit(1)
}
print("icon: wrote \(output.path)")
