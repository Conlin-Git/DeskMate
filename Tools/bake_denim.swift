// Project the front and back of the supplied jeans onto two continuous UV panels.
// swift Tools/bake_denim.swift front-with-side.png back.png panels.png [Tools/denim-standing.jpg]
import AppKit
import ImageIO

struct Photo {
    private var pixels = [UInt8]()
    let width, height: Int
    init(_ path: String, _ width: Int = 1344, _ height: Int = 1792) {
        self.width = width
        self.height = height
        let image = NSImage(contentsOfFile:path)!.cgImage(forProposedRect:nil,context:nil,hints:nil)!
        precondition(image.width == width && image.height == height)
        var rgba = [UInt8](repeating:0,count:width*height*4)
        rgba.withUnsafeMutableBytes {
            let context = CGContext(data:$0.baseAddress,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,
                                    space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
            context.draw(image,in:CGRect(x:0,y:0,width:width,height:height))
        }
        pixels = rgba
    }
    func sample(_ x: Double,_ y: Double) -> SIMD3<Double> {
        let i = (Int(y)*width+Int(x))*4
        let dx = x-floor(x), dy = y-floor(y)
        func row(_ k: Int) -> SIMD3<Double> {
            let a = SIMD3(Double(pixels[k]),Double(pixels[k+1]),Double(pixels[k+2]))
            let b = SIMD3(Double(pixels[k+4]),Double(pixels[k+5]),Double(pixels[k+6]))
            return a+(b-a)*dx
        }
        return row(i)*(1-dy)+row(i+width*4)*dy
    }
}

// The front view occupies the left half of the first reference. Trace
// inside the sewing lines, especially where the two legs meet. The edges
// of a flat pattern do not include the outer strip visible in profile.
let front = [
    [147,174,374,374,580], [194,165,374,374,588], [233,165,375,375,588],
    [299,156,375,375,601], [379,144,375,375,609], [445,135,375,375,617],
    [555,124,376,376,626], [575,123,359,396,627], [715,112,348,406,635],
    [915,97,332,425,649], [1100,81,316,440,661], [1350,61,300,458,677],
    [1510,48,286,470,690], [1638,40,276,479,700]
]
let back = [
    [148,473,671,671,864], [196,468,672,672,867], [238,446,675,675,898],
    [295,427,675,675,915], [381,407,675,675,931], [500,403,675,675,937],
    [562,396,675,675,945], [580,395,646,702,945], [780,381,634,713,958],
    [990,368,618,726,974], [1250,347,598,744,992], [1460,331,584,762,1013],
    [1639,317,570,778,1026]
]
func smooth(_ a:Double,_ b:Double,_ x:Double) -> Double {
    let t=min(1,max(0,(x-a)/(b-a)))
    return t*t*(3-2*t)
}
func span(_ rows: [[Int]],_ y: Double,_ right: Bool) -> (Double,Double) {
    let k = rows.indices.dropFirst().first { Double(rows[$0][0]) >= y } ?? rows.count-1
    let a = rows[k-1], b = rows[k]
    let t = max(0,min(1,(y-Double(a[0]))/Double(b[0]-a[0])))
    func at(_ i: Int) -> Double { Double(a[i])+Double(b[i]-a[i])*t }
    return right ? (at(3),at(4)) : (at(2),at(1))
}
// Pattern coordinates in millimetres. Only the teeth and topstitching
// show under the denim overlap, with the slider tucked out of sight.
func fly(_ fabric: SIMD3<Double>, x:Double, drop:Double) -> SIMD3<Double> {
    guard abs(x)<27, drop > -2, drop < 113 else {return fabric}
    func bell(_ x:Double) -> Double { exp(-x*x) }
    func line(_ d:Double,_ width:Double) -> Double {
        1-smooth(width-0.30,width+0.30,abs(d))
    }
    var rgb=fabric
    let y=drop
    let taper=1-smooth(54,87,y)
    let opening=0.45+2.65*taper
    let fold=x-opening
    // Recess the tape between two worn denim lips. Only a narrow strip
    // of the closed brass teeth is visible under the overlap.
    rgb *= 1-0.29*bell((x-1.1)/3.3)*taper
    let channel=smooth(-0.45,0.35,x)*(1-smooth(-0.35,0.35,fold))*taper
    rgb += (SIMD3(30.0,43,70)-rgb)*channel
    for side in [-1.0,1.0] {
        let tooth=line(x-opening*0.5-side*0.70,0.62)
        let pitch=0.5+0.5*cos(2*Double.pi*(y+side*0.34)/1.62)
        let brass=SIMD3(104.0,81,61)+SIMD3(103.0,98,80)*pitch
        rgb += (brass-rgb)*(tooth*channel*(0.29+0.40*pitch))
    }
    rgb += SIMD3(repeating:(21*bell((fold-0.52)/0.57)-18*bell((fold+0.22)/0.44))*taper)
    // Two rows of topstitching around a continuous J and a bar tack
    // across the load-bearing end. Use arc length for the stitch pitch.
    let bend=max(0,y-54)
    let arc=hypot(x,bend)
    let along=min(54,y)+17*atan2(bend,max(0.01,x))
    let dash=0.5+0.5*cos(2*Double.pi*along/2.95)
    let join=smooth(0,1.1,x)*(1-smooth(73,75,y))*smooth(0,3,y)
    for r in [15.8,18.3] {
        let d=arc-r
        rgb *= 1-0.23*bell(d/0.89)*join
        rgb += SIMD3(106,72,37)*(line(d,0.31)*join*(0.33+0.67*dash))
    }
    rgb += SIMD3(85,56,31)*(line(y-73+0.32*x,0.68)*line(x-4.0,3.5)*(0.80+0.20*cos(9*x)))
    return rgb
}

let args = CommandLine.arguments
let face = Photo(args[1]), seat = Photo(args[2])
// The standing reference is the original outfit rendered in the app.
// Reuse its clean front panels in UV space, avoiding the lighting and
// compression of a screen capture. Never sample the occluded inner strip.
let standing = Photo(args.count > 4 ? args[4] : "Tools/denim-standing.jpg",1024,1024)
let size = 2048
let canvas = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:size,pixelsHigh:size,bitsPerSample:8,
                              samplesPerPixel:3,hasAlpha:false,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:size*3,bitsPerPixel:24)!
let dest = canvas.bitmapData!
for row in 0..<size {
    let v = Double(row)/Double(size-1)
    for col in 0..<size {
        let leftLeg = col >= size/2
        let u = min(1,max(0,(Double(col%(size/2))-0.5)/1022))
        let angle = u*2*Double.pi
        let outer = sin(angle), forward = cos(angle)
        let rear = forward<0
        let h = 750-635*v
        // Above the join each front/back panel covers a half waist.
        // Below it a whole leg wraps around its own centre.
        let radial = asin(outer)/(Double.pi/2)
        let waist = rear ? radial:0.77*radial+0.23*outer
        let leg = 0.5+0.5*(0.64*outer+0.36*radial)
        let join = smooth(520,615,h)
        let fraction = leg+(max(0,waist)-leg)*join
        let top = rear ? 149.0 : 188.0
        let belt = rear ? 196.0 : 232.0
        let edge = smooth(0,1,fraction)
        var y:Double
        if h>=725 {
            y = top+(belt-top)*(750-h)/25
        } else if h>=688 {
            y = belt+2.25*(725-h)
        } else if h>=615 {
            let high = belt+2.25*37
            y = high+((rear ? 496 : 550)-high)*(688-h)/73
        } else {
            let low:Double = rear ? 496:550
            y = low+(1636-low)*(615-h)/500
        }
        if !rear { y -= 36*edge*smooth(672,732,h) }
        y -= 21*fraction*fraction*(1-smooth(115,185,h))
        let (a,b) = span(rear ? back : front,y,rear != leftLeg)
        var x = a+(b-a)*fraction
        if rear {
            // Keep the pockets clear of the roll under the thigh. The
            // leather tab sits between the back keeper and the side loop.
            let hip = smooth(550,630,h)*(1-smooth(681,706,h))
            x += (b-a)*0.25*fraction*(1-fraction)*hip
            if !leftLeg && h>710 {
                x += 41*smooth(0.12,0.69,fraction)*smooth(710,729,h)
                if x>859 { x = 1342-x*0.945 }
            }
        }
        var swatch = (rear ? seat : face).sample(x,y)
        // Keep the modelled metal button, with just its stitched
        // buttonhole on the underlying waistband.
        if !rear && leftLeg && h>725 && x<412 {
            let mask = 1-smooth(8,13,hypot(x-392,y-202))
            swatch += (face.sample(x+26,y+1)-swatch)*mask
        }
        // Unwrap the two inseams independently instead of flattening the
        // last sample of the fly/back seam across the entire inner leg.
        // Extend the grain into unused UV padding for clean mip levels.
        if h>510 {
            let seam = rear ? 0.5:0.0
            let inner = u>0.5
            let edge = inner ? min(u-0.5,1-u):abs(u-seam)
            let hidden = seat.sample(492+(abs(u-0.5)-0.25)*272,1102-(h-510)*1.56)
            let fill = inner ? smooth(510,572,h)*smooth(0,0.017,edge) : 0.0
            let end = (1-smooth(0.017,0.055,edge))*smooth(540,589,h)*(1-smooth(611,638,h))
            let join = inner ? smooth(615,628,h)*smooth(0,0.004,edge) : 0.0
            let tone = 0.97+0.04*smooth(0,0.12,edge)
            let wash = SIMD3(16.0,15.0,12.0)*(1-smooth(0.04,0.22,edge))
            swatch += (hidden*tone+wash-swatch)*max(fill,end,join)
        }
        // The model supplies its own lighting. Keep the high-frequency
        // weave and copper thread while removing the flat-lay colour cast.
        var rgb = swatch*SIMD3(0.88,0.91,0.82)
        rgb += SIMD3(-4,1,4)
        // Leave the leather patch and copper rivets warm.
        let leather = smooth(4,55,swatch.x-swatch.z)
        rgb += (swatch-rgb)*(leather*0.8)
        let indigo = smooth(12,40,rgb.z-rgb.x)
        rgb -= SIMD3(6,8,16)*(indigo*(0.58+0.42*smooth(312,488,h)))
        if !rear {
            let fade = smooth(0.12,0.53,forward)
            let inner = u>0.75 ? 1-smooth(497,596,h) : 1
            let amount = fade*inner*smooth(122,135,h)
            let sx = (leftLeg ? 512.0:0.0)+511*u
            let sy = min(1022.99,1023*v)
            var original = standing.sample(min(1022.99,sx),sy)
            // Keep only the actual button mesh in front of the buttonhole.
            if leftLeg && sx<530 && sy<33 {
                let hole=1-smooth(7,10,hypot(sx-517,(sy-14)*0.62))
                original += (standing.sample(sx+14,sy)-original)*hole
            }
            rgb += (original-rgb)*amount
            // At the crotch the same row changes from half a waist to
            // a complete leg. Continue the last few front folds across
            // the UV cut and fade them into the unoccluded inner cloth.
            if u>0.87 && h>485 && h<635 {
                let d = 511*(1-u)
                let wrap = (1-smooth(0,54,d))*smooth(485,524,h)*(1-smooth(610,635,h))
                let across = (leftLeg ? 512.0:0.0)+0.63*d
                let down = sy+0.62*d
                let spread = 3.6*smooth(0,15,d)
                let a = standing.sample(across,down)
                let b = standing.sample(across+spread,down+spread)
                let c = standing.sample(across+spread,down-spread)
                let continuation = a*0.42+(b+c)*0.29
                rgb += (continuation-rgb)*wrap
            }
        }
        if u<0.065 && h>610 {
            let mm=outer*(78+25*smooth(22,95,750-h))*(leftLeg ? 1:-1)
            rgb=fly(rgb,x:mm,drop:(727-h)*0.79)
        }
        for c in 0..<3 { dest[(row*size+col)*3+c] = UInt8(max(0,min(255,rgb[c]))) }
    }
}
try canvas.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:args[3]))
