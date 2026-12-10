import AppKit

// Usage: swift Tools/icon.swift output.iconset Brand/MisakaStatusTemplate.pdf
// Contours traced from a frontal orthographic projection of the bundled model.
// The paths use the reference portrait's top-left origin.
let directory = URL(fileURLWithPath: CommandLine.arguments[1])
let template = URL(fileURLWithPath: CommandLine.arguments[2])
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

func portrait(in rect: CGRect, context c: CGContext, compact: Bool) {
    c.saveGState()
    let scale = min(rect.width/364, rect.height/466)
    c.translateBy(x: rect.midX, y: rect.midY)
    c.scaleBy(x: scale, y: -scale)
    c.translateBy(x: -246, y: -263)
    let p = CGMutablePath()
    func move(_ x: CGFloat, _ y: CGFloat) { p.move(to: CGPoint(x:x,y:y)) }
    func line(_ x: CGFloat, _ y: CGFloat) { p.addLine(to: CGPoint(x:x,y:y)) }
    func curve(_ x1:CGFloat,_ y1:CGFloat,_ x2:CGFloat,_ y2:CGFloat,_ x:CGFloat,_ y:CGFloat) {
        p.addCurve(to:CGPoint(x:x,y:y),control1:CGPoint(x:x1,y:y1),control2:CGPoint(x:x2,y:y2))
    }

    // Crown, side locks, staggered tips, then the jaw below the face opening.
    move(253,31)
    curve(344,24,418,92,423,197)
    curve(425,249,405,294,414,369)
    curve(425,429,413,467,394,492)
    line(392,451);curve(385,469,374,481,361,490)
    line(362,463);line(338,486);line(334,416)
    curve(311,428,274,451,250,454)
    curve(222,452,181,425,161,412)
    line(160,488);line(132,457);line(146,493)
    curve(130,481,119,462,112,446)
    line(115,493);curve(84,469,74,418,84,352)
    curve(90,312,87,275,82,234)
    curve(63,137,134,40,228,34)
    curve(236,31,245,31,253,31);p.closeSubpath()

    // Negative space follows the model's swept fringe and exposed temple.
    move(338,174)
    curve(324,213,302,242,277,261)
    line(300,223);curve(275,246,244,266,218,277)
    line(238,245);curve(211,264,183,275,158,276)
    line(180,252);curve(164,261,148,268,138,278)
    curve(135,293,137,309,143,321);line(130,310)
    curve(139,372,167,403,206,421)
    curve(224,432,239,439,250,440)
    curve(264,438,281,429,303,417)
    curve(349,390,371,352,376,291)
    curve(377,252,362,207,338,174);p.closeSubpath()

    // The two marks on her right temple remain distinct at larger sizes.
    func pin(_ dx:CGFloat,_ dy:CGFloat) {
        move(106+dx,211+dy);line(137+dx,168+dy)
        curve(141+dx,163+dy,149+dx,169+dy,146+dx,174+dy)
        line(115+dx,217+dy);curve(111+dx,222+dy,102+dx,217+dy,106+dx,211+dy)
        p.closeSubpath()
    }
    if compact {
        move(103,221);line(134,169);line(149,178);line(117,229);p.closeSubpath()
    } else {pin(0,0);pin(16,9)}
    c.addPath(p);c.drawPath(using:.eoFill)
    // Simple upper lids suggest a frontal gaze without modeling facial shading.
    for eye in [CGFloat(181), CGFloat(308)] {
        let eyePath=CGMutablePath()
        eyePath.move(to:CGPoint(x:eye-18,y:291))
        eyePath.addQuadCurve(to:CGPoint(x:eye+17,y:289),control:CGPoint(x:eye-2,y:271))
        eyePath.addQuadCurve(to:CGPoint(x:eye-18,y:291),control:CGPoint(x:eye,y:285))
        if !compact {c.addPath(eyePath);c.fillPath()}
        c.fillEllipse(in:CGRect(x:eye-7,y:285,width:compact ? 16 : 14,height:compact ? 19 : 16))
    }
    c.restoreGState()
}

for base in [16,32,128,256,512] {
    for density in [1,2] {
        let size=base*density
        let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:size,pixelsHigh:size,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:bitmap)
        let c=NSGraphicsContext.current!.cgContext
        c.scaleBy(x:CGFloat(size)/1024,y:CGFloat(size)/1024)
        let tile=NSBezierPath(roundedRect:NSRect(x:60,y:60,width:904,height:904),xRadius:204,yRadius:204)
        NSGradient(starting:NSColor(white:0.23,alpha:1),ending:NSColor(white:0.075,alpha:1))!.draw(in:tile,angle:-55)
        c.setFillColor(NSColor(srgbRed:0.96,green:0.94,blue:0.88,alpha:1).cgColor)
        portrait(in:CGRect(x:222,y:164,width:580,height:696),context:c,compact:size<=32)
        NSGraphicsContext.restoreGraphicsState()
        let file="icon_\(base)x\(base)"+(density==2 ? "@2x":"")+".png"
        try bitmap.representation(using:.png,properties:[:])!.write(to:directory.appendingPathComponent(file))
    }
}
var box=CGRect(x:0,y:0,width:18,height:18)
guard let pdf=CGContext(template as CFURL,mediaBox:&box,nil) else {fatalError("无法创建菜单栏图标")}
pdf.beginPDFPage(nil)
pdf.setFillColor(gray:0,alpha:1)
portrait(in:box.insetBy(dx:0.25,dy:0.25),context:pdf,compact:true)
pdf.endPDFPage();pdf.closePDF()
