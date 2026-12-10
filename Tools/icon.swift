import AppKit
// The speech bubble doubles as the pet's face. Render at each native icon size.
let dir=URL(fileURLWithPath:CommandLine.arguments[1])
try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
for base in [16,32,128,256,512] {
    for density in [1,2] {
        let size=base*density
        let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:size,pixelsHigh:size,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:rep)
        let cg=NSGraphicsContext.current!.cgContext
        cg.scaleBy(x:CGFloat(size)/1024,y:CGFloat(size)/1024)
        let tile=NSBezierPath(roundedRect:NSRect(x:58,y:58,width:908,height:908),xRadius:208,yRadius:208)
        NSGradient(starting:NSColor(srgbRed:0.29,green:0.27,blue:0.56,alpha:1),ending:NSColor(srgbRed:0.13,green:0.13,blue:0.33,alpha:1))!.draw(in:tile,angle:100)
        NSColor(srgbRed:1,green:0.97,blue:0.88,alpha:1).setFill()
        let face=NSBezierPath(roundedRect:NSRect(x:222,y:339,width:580,height:386),xRadius:163,yRadius:163)
        face.fill()
        let tail=NSBezierPath();tail.move(to:NSPoint(x:376,y:374));tail.line(to:NSPoint(x:347,y:252))
        tail.curve(to:NSPoint(x:522,y:366),controlPoint1:NSPoint(x:390,y:258),controlPoint2:NSPoint(x:479,y:326));tail.close();tail.fill()
        NSColor(srgbRed:0.17,green:0.16,blue:0.36,alpha:1).setFill()
        for x in [383,570] {NSBezierPath(roundedRect:NSRect(x:x,y:490,width:68,height:92),xRadius:34,yRadius:34).fill()}
        NSGraphicsContext.restoreGraphicsState()
        let suffix=density==2 ? "@2x":""
        try rep.representation(using:.png,properties:[:])!.write(to:dir.appendingPathComponent("icon_\(base)x\(base)\(suffix).png"))
    }
}
