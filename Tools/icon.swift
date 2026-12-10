import AppKit

// A closed D around a centered lightning-shaped counter. All coordinates are in a
// 1024-point design grid and are rendered separately at each Finder size.
let directory = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

func drawMark() {
    let tile = NSBezierPath(roundedRect: NSRect(x: 60, y: 60, width: 904, height: 904),
                            xRadius: 204, yRadius: 204)
    let graphite = NSGradient(starting: NSColor(white: 0.23, alpha: 1),
                              ending: NSColor(white: 0.075, alpha: 1))!
    graphite.draw(in: tile, angle: -55)

    let mark = NSBezierPath()
    mark.move(to: NSPoint(x: 289, y: 722))
    mark.line(to: NSPoint(x: 494, y: 722))
    mark.curve(to: NSPoint(x: 733, y: 512), controlPoint1: NSPoint(x: 644, y: 722),
               controlPoint2: NSPoint(x: 733, y: 639))
    mark.curve(to: NSPoint(x: 494, y: 302), controlPoint1: NSPoint(x: 733, y: 382),
               controlPoint2: NSPoint(x: 644, y: 302))
    mark.line(to: NSPoint(x: 289, y: 302))
    mark.close()
    // Opposite vertices balance about the D's center (511, 512).
    // The top and bottom tips each leave 73 points of silver.
    let cut = NSBezierPath()
    cut.move(to: NSPoint(x: 568, y: 649))
    for point in [NSPoint(x: 410, y: 486), NSPoint(x: 490, y: 486),
                  NSPoint(x: 454, y: 375), NSPoint(x: 612, y: 538),
                  NSPoint(x: 532, y: 538)] {
        cut.line(to: point)
    }
    cut.close()
    mark.addClip()
    let silhouette = NSBezierPath(rect: NSRect(x: 0, y: 0, width: 1024, height: 1024))
    silhouette.append(cut)
    silhouette.windingRule = .evenOdd
    let silver = NSGradient(starting: NSColor(srgbRed: 1, green: 0.99, blue: 0.95, alpha: 1),
                            ending: NSColor(srgbRed: 0.78, green: 0.79, blue: 0.80, alpha: 1))!
    silver.draw(in: silhouette, angle: -64)
}

for base in [16, 32, 128, 256, 512] {
    for density in [1, 2] {
        let size = base * density
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                      isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(size)/1024, y: CGFloat(size)/1024)
        drawMark()
        NSGraphicsContext.restoreGraphicsState()
        let suffix = density == 2 ? "@2x" : ""
        let file = directory.appendingPathComponent("icon_\(base)x\(base)\(suffix).png")
        try bitmap.representation(using: .png, properties: [:])!.write(to: file)
    }
}
