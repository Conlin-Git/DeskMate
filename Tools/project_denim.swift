// Bake the side view onto the posed denim panels. The source photographs
// stay outside the bundle. Input mesh comes from bake_seated.py --project.
// project_denim seated.png panels.png panels.bin denim-seat.jpg denim.jpg side.png front.png
// The optional side and front views are the 1216x2048 and 1152x2016 references.
import AppKit

struct Texture {
    var data: [UInt8]
    let width, height: Int
    init(_ path: String, _ w: Int, _ h: Int) {
        let photo = NSImage(contentsOfFile:path)!.cgImage(forProposedRect:nil,context:nil,hints:nil)!
        precondition(photo.width == w && photo.height == h)
        width = w
        height = h
        data = [UInt8](repeating:0,count:w*h*4)
        data.withUnsafeMutableBytes {
            let ctx = CGContext(data:$0.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,
                                space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(photo,in:CGRect(x:0,y:0,width:w,height:h))
        }
    }
    func pixel(_ x: Int, _ y: Int) -> SIMD3<Double> {
        let i = (y*width+x)*4
        return SIMD3(Double(data[i]),Double(data[i+1]),Double(data[i+2]))
    }
    func sample(_ x: Double,_ y: Double) -> SIMD3<Double> {
        let i = min(width-2,max(0,Int(x))), j = min(height-2,max(0,Int(y)))
        let u = x-Double(i), v = y-Double(j)
        let a = pixel(i,j)*(1-u)+pixel(i+1,j)*u
        let b = pixel(i,j+1)*(1-u)+pixel(i+1,j+1)*u
        return a*(1-v)+b*v
    }
}

// Continue the double stitch across the small dark blemish in the
// raised panel. Work along the seam so the two tracks stay distinct.
func fabricSample(_ x:Double, _ y:Double) -> SIMD3<Double> {
    let sample = photo.sample(x,y)
    let dx = x-760, dy = y-710
    let distance = sqrt(dx*dx+dy*dy)
    if distance>=26 { return sample }
    let step = dx<0 ? -40.0 : 40.0
    let clean = photo.sample(x+step,y+step*(0.777+0.0014*(dx+step*0.5)))
    return clean+(sample-clean)*smooth(16,26,distance)
}

let args = CommandLine.arguments
let photo = Texture(args[1],1536,1440)
let denim = Texture(args[2],2048,2048)
let mesh = try Data(contentsOf:URL(fileURLWithPath:args[3])).withUnsafeBytes { Array($0.bindMemory(to:Float.self)) }
precondition(mesh.count%15 == 0)
let size = 2048
var atlas = [SIMD3<Double>](repeating:.zero,count:size*size)
func vertex(_ i:Int) -> SIMD3<Double> { SIMD3(Double(mesh[i]),Double(mesh[i+1]),Double(mesh[i+2])) }
func uv(_ i:Int) -> SIMD2<Double> { SIMD2(Double(mesh[i+3]),Double(mesh[i+4]))*Double(size-1) }
func det(_ a:SIMD2<Double>,_ b:SIMD2<Double>) -> Double { a.x*b.y-a.y*b.x }
func smooth(_ a:Double,_ b:Double,_ x:Double) -> Double {
    let s = max(0,min(1,(x-a)/(b-a)))
    return s*s*(3-2*s)
}
// Contours of the photographed panels. Project inside the stitching and
// feather the final few texels, keeping the arm, seat and background out.
func curve(_ a: [(Double,Double)], _ x: Double) -> Double {
    if x <= a[0].0 { return a[0].1 }
    for i in 1..<a.count where x <= a[i].0 {
        let p = a[i-1], q = a[i]
        return p.1+(q.1-p.1)*(x-p.0)/(q.0-p.0)
    }
    return a.last!.1
}
func floorSoft(_ x:Double,_ edge:Double) -> Double {
    let d = x-edge
    return edge+0.5*(d+sqrt(d*d+40))
}
func ceilingSoft(_ x:Double,_ edge:Double) -> Double { -floorSoft(-x,-edge) }
let thighTop: [(Double,Double)] = [(549,630),(576,595),(604,578),(625,575),(668,589),
    (713,613),(780,661),(818,691),(862,731),(890,735),(927,737),(965,750),(1004,767)]
let hipBack: [(Double,Double)] = [(755,1004),(808,996),(845,986),(872,970),(892,953),(906,932),(912,907)]
// Corner extents of the seated mesh after camera registration. Remap the
// outer strips proportionally so grain never stretches into a straight line.
let meshTop: [(Double,Double)] = [(580,578),(650,566),(700,576),(750,602),(800,633),
    (830,681),(872,714),(905,704),(946,716),(986,737),(1028,750)]
let meshBack: [(Double,Double)] = [(750,1026),(830,1029),(865,1023),(890,1004),(910,989),(921,948)]
let hipBase: [(Double,Double)] = [(637,699),(650,716),(695,758),
    (742,806),(786,852),(826,890),(863,905),(895,909),(944,907)]
// Interpolate in UV space, even along the hidden sides of the folded knee.
for i in stride(from:0,to:mesh.count,by:15) {
    let a = uv(i), b = uv(i+5), c = uv(i+10)
    let p = vertex(i), q = vertex(i+5), r = vertex(i+10)
    let area = det(b-a,c-a)
    if abs(area)<1e-6 {continue}
    for y in max(0,Int(min(a.y,b.y,c.y)))...min(size-1,Int(ceil(max(a.y,b.y,c.y)))) {
        for x in max(0,Int(min(a.x,b.x,c.x)))...min(size-1,Int(ceil(max(a.x,b.x,c.x)))) {
            let d = SIMD2(Double(x),Double(y))-a
            let u = det(d,c-a)/area, v = det(b-a,d)/area
            if min(u,v,1-u-v) >= -1e-5 { atlas[y*size+x] = p+(q-p)*u+(r-p)*v }
        }
    }
}
// Register the side seam in cloth space, not in screen space. The same
// millimetre of denim must carry the same stitch through a bend. The two
// sides of the folded knee use different, unoccluded parts of the photo.
let profile = args.count>6 ? Texture(args[6],1216,2048) : nil
let front = args.count>7 ? Texture(args[7],1152,2016) : nil
let legWash = [(115.0,1650.0),(300,1510),(365,1455),(396,1410),(460,1315),(550,1220),(620,1206)]
let seamRail = [(424.0,1271.0),(444,1277),(464,1278),(484,1275),(545,1272),
                (624,1266),(690,1263),(770,1263),(804,1266),(844,1270)]
let shinRail = [(1380.0,817.0),(1410,793),(1440,767),(1460,751),(1480,736),
                (1500,720),(1520,705),(1540,691),(1560,677),(1580,663),(1610,644),(1635,628)]
func bell(_ d:Double) -> Double { exp(-d*d) }
func panelColor(_ u:Double,_ v:Double) -> SIMD3<Double> {
    var rgb = denim.sample(2047*u,2047*v)
    guard let profile,let front else { return rgb }
    let left = u>=0.5
    let t = min(1,max(0,((u*1024-(left ? 512:0))-0.5)/511))
    let angle = 2*Double.pi*t
    let h = 750-635*v
    let outer = t<0.5
    let radius = 39+10*smooth(410,575,h)+32*smooth(568,683,h)
    let across = (angle-(outer ? 0.5:1.5)*Double.pi)*radius*(outer ? 1 : -1)
    let d = abs(across)
    // Remove the second, foreshortened seam from the standing projection.
    // Reuse the body of the cloth, leaving the original belt and pockets.
    let strength = outer ? 1-smooth(686,725,h) : 1-smooth(600,616,h)
    let width = outer ? 24-14*smooth(485,632,h) : 26-12*smooth(505,610,h)
    let band = 1-smooth(width*0.54,width,d)
    if band>0 {
        let shade = (outer ? 1.0:0.88)*(0.92+0.08*smooth(0,16,-across))
        let blue = SIMD3(78.0,101,148)*shade
        rgb += (blue-rgb)*(band*strength*0.6)
    }
    // Project the worn front of the knee along the full length of the
    // pattern. Feather before the side, where the other leg hides the cloth.
    let facing = cos(angle)
    if facing>0 && h<614 {
        let x = (left ? 700.0:453.0)+(left ? 1.0 : -1.0)*sin(angle)*68
        let y = curve(legWash,h)
        let sample = front.sample(x,y)
        let wash = sample*SIMD3(0.84,0.86,0.90)+SIMD3(5,6,5)
        // Let the crouched reference turn the wash round the side of
        // each knee, preserving the asymmetric creases on the front.
        let keep = smooth(0.04,0.44,facing)*(1-smooth(0.45,0.91,facing))*(1-smooth(524,614,h))
        rgb += (wash-rgb)*(0.37*keep)
    }
    if d<width && strength>0 {
        // The unrolled side strip is aligned to the dark lockstitch.
        // Sample along the rail so puckering dies into the leg, and carry
        // a single narrow row of thread all the way through the bend.
        let sx = min(840,max(424,836-(h-396)*1.26))
        let sy = max(1380,1632-(h-115)*0.92)
        let calf = profile.sample(curve(shinRail,sy)+across*1.19,sy+across*0.87)
        let thigh = profile.sample(sx,curve(seamRail,sx)+across*1.43)
        let sample = calf+(thigh-calf)*smooth(353,424,h)
        let grain = sample*SIMD3(1.13,1.12,1.065)+SIMD3(5,6,6)
        let worn = (outer ? 0.77:0.69)*strength*band
        rgb += (grain-rgb)*worn
        let thread = 0.5+0.5*cos(h*1.45+0.8*sin(h*0.2))
        let light = (6+30*thread)*bell((across+2.6)/0.70)-14*bell(across/1.08)
        rgb += SIMD3(1,0.84,0.58)*(light*strength)
    }
    // Wear stays on the ridges of the short diagonal side folds. Let
    // the wash run out towards the kneecap rather than circling the leg.
    if h>313 && h<475 {
        let y = h-394
        let a = (y+23+17*facing)/9, b = (y-20-13*facing)/9
        let side = smooth(8,15,d)*(1-smooth(19,51,d))
        let wear = 8*bell(a-1.25)-12*bell(a)+7*bell(b+1.1)-9*bell(b)
        rgb += SIMD3(repeating:wear*side)
    }
    // Keep the turned hem and its stitch spacing identical for both legs.
    let hem = h-115
    if hem<14 {
        let indigo=SIMD3(76.0,97,142)+SIMD3(repeating:7*cos(angle))
        rgb += (indigo-rgb)*(0.26*(1-smooth(5,14,hem)))
        let thread=0.57+0.43*cos(62*angle)
        let line=bell((hem-5.7)/0.77)
        rgb += SIMD3(repeating:9*bell((hem-3)/2)-16*bell((hem-7.4)/0.92))
        rgb += SIMD3(33,23,14)*(thread*line)
    }
    let fibre=sin(13217.0*u+49361.0*v)*9773.51
    let twill=sin(2*Double.pi*(642*t+398*v))
    let noise=(fibre-floor(fibre)-0.5)*24+twill*4.0
    return rgb+SIMD3(repeating:noise*(1-smooth(550,742,h)))
}

if args.count>5 {
    let base = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:size,pixelsHigh:size,bitsPerSample:8,samplesPerPixel:3,
              hasAlpha:false,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:size*3,bitsPerPixel:24)!
    let pixels = base.bitmapData!
    for y in 0..<size {
        for x in 0..<size {
            let rgb = panelColor(Double(x)/Double(size-1),Double(y)/Double(size-1))
            for k in 0..<3 { pixels[(y*size+x)*3+k] = UInt8(clamping:Int(rgb[k].rounded())) }
        }
    }
    try base.representation(using:.jpeg,properties:[.compressionFactor:0.94])!.write(to:URL(fileURLWithPath:args[5]))
}
let image = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:size,pixelsHigh:size,bitsPerSample:8,samplesPerPixel:3,
                             hasAlpha:false,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:size*3,bitsPerPixel:24)!
let bytes = image.bitmapData!
// Each leg has its own camera registration. The shin and thigh meet
// continuously at the knee. Reject samples beyond the silhouette and the
// strip where the high thigh hides the planted leg.
for y in 0..<size {
    let v = Double(y)/Double(size-1)
    for x in 0..<size {
        let u = Double(x)/Double(size-1)
        let raised = u>=0.5
        let panel = u*2-(raised ? 1:0)
        // From this side the camera sees the outseam of the raised
        // leg and the inseam of the supporting leg.
        let facing = (raised ? 1.0 : -1.0)*sin(panel*2*Double.pi)
        let p = atlas[y*size+x]
        var rgb = panelColor(u,v)
        if p.y>0 && facing>0 {
            // Limit the photo to the seated pocket and upper folds. The
            // occluded knee and cuff retain their unbroken panel texture.
            var weight = smooth(0.08,0.74,facing)
            if profile != nil { weight *= 1-smooth(0.21,0.43,v) }
            var sx,sy:Double
            if raised {
                let cuff = 1-smooth(274,405,p.y)
                let waist = (1-smooth(50,170,p.z))*smooth(330,435,p.y)
                sx = 1002-1.307*p.z-11*cuff-4*waist
                sy = 919-1.492*(p.y-322)-12*cuff-10*waist
                if v<0.56 {
                    // The inside of the bend belongs to separate UV panels.
                    let top = curve(thighTop,sx)
                    let correction = max(0,top-curve(meshTop,sx)+3)
                    sy += correction*(1-smooth(top-correction,top+64,sy))
                    sy = floorSoft(sy,top)
                    // Follow the underside towards the knee crease. Give the last strip
                    // of cloth its own falloff instead of repeating edge texels.
                    let underside = curve(hipBase,sx)
                    weight *= 1-smooth(underside-9,underside+6,sy)*smooth(638,652,sx)
                    sy += (ceilingSoft(sy,underside)-sy)*smooth(638,652,sx)
                    let edge = curve(hipBack,sy)
                    let limit = curve(meshBack,sy)
                    let pin = min(edge-35,938)
                    let t = max(0,(sx-pin)/(limit-pin))
                    sx -= (limit-edge)*pow(t,1.35)
                    sx = ceilingSoft(sx,edge)
                } else {
                    let inner = 636-0.36*max(0,sy-715)
                    weight *= 1-smooth(inner-4,inner+8,sx)*smooth(676,713,sy)
                    sx = ceilingSoft(sx,inner)
                    sx = floorSoft(sx,564-0.49*(sy-625))
                    sy = ceilingSoft(sy,942+0.57*(sx-394))
                }
            } else {
                sx = 1064-1.458*p.z
                sy = 919-1.38*(p.y-322) - 5*(1-smooth(112,158,p.y))
                // Keep the upper stitch line continuous behind the raised leg.
                // Sampling the visible strip avoids doubling the seam where
                // the two photographed panels cross.
                weight *= smooth(148,198,p.z)
                // Scale the full strip, retaining a positive texture gradient
                // right up to the occlusion instead of clamping it to one pixel.
                let strip = max(0,sx-625)
                sx -= strip*(0.42-0.17*smooth(765,860,sy))
                // Split the concave corner of the knee between the shin
                // and thigh UV rows and keep the original turned-up hem.
                let shin = smooth(0.529,0.61,v)
                sx -= max(0,sx-590)*0.41*shin*smooth(839,884,sy)
                let inside = 867+0.11*max(0,sx-623)
                sy += (ceilingSoft(sy,inside)-sy)*(1-shin)*smooth(606,624,sx)
                weight *= 1-smooth(0.965,0.986,v)
                weight *= smooth(950,1040,sy)+(1-smooth(950,1040,sy))*smooth(534,559,sx)
                weight *= smooth(752,785,sy)
            }
            if weight>0 && sx>365 && sx<1015 && sy>562 && sy<1226 {
                let ref = fabricSample(sx,sy)
                let blue = min(ref.z-ref.x,2*(ref.z-ref.y))
                weight *= smooth(10,28,blue)*smooth(30,67,ref.z)
                // Recover albedo from the shaded reference before relighting.
                let horizontal = fabricSample(sx-1.5,sy)+fabricSample(sx+1.5,sy)
                let vertical = fabricSample(sx,sy-1.5)+fabricSample(sx,sy+1.5)
                let detail = min(8,max(-8,ref.y-0.25*(horizontal.y+vertical.y)))
                let cloth = ref*SIMD3(1.10,1.115,1.06)+SIMD3(6,8,6)+SIMD3(repeating:detail*0.76)
                // Retain the fine weave under the broad photographic wash.
                let fibre = sin(117.3*Double(x)+73.51*Double(y))*9174.517
                let twill = sin(2.32*Double(x)+1.13*Double(y))
                let grain = (fibre-floor(fibre)-0.5)*13.5 + twill*1.7
                rgb += (cloth+SIMD3(repeating:grain)-rgb)*weight
            }
        }
        for k in 0..<3 { bytes[(y*size+x)*3+k] = UInt8(clamping:Int(rgb[k].rounded())) }
    }
}
try image.representation(using:.jpeg,properties:[.compressionFactor:0.94])!.write(to:URL(fileURLWithPath:args[4]))
