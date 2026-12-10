import AppKit

// An open D around a lightning-shaped counter. All coordinates are in a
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
    // A diagonal opening joins the bolt to the top edge at every resolution.
    let cut = NSBezierPath()
    cut.move(to: NSPoint(x: 555, y: 730))
    for point in [NSPoint(x: 390,y: 478), NSPoint(x: 495,y: 478), NSPoint(x: 458,y: 354),
                  NSPoint(x: 625,y: 559), NSPoint(x: 527,y: 559), NSPoint(x: 596,y: 730)] {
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
