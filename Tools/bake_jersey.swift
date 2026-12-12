// Bake the four supplied views of the short tee onto the charts in tailor.py.
// swiftc -O Tools/bake_jersey.swift -o Build/jersey
// Build/jersey front_96 back_95 quarter_93 raised_97 Resources/Clothing/cotton.png
import AppKit

// Work in luminance. The low frequency studio light is different in each
// view. Retain its short-range variations and let SceneKit relight the cloth.
struct Cloth {
    let pixels: [Float]
    let integral: [Double]
    let scale: Double
    init(_ path: String, grid: Double = 960) {
        let image = NSImage(contentsOfFile:path)!.cgImage(forProposedRect:nil,context:nil,hints:nil)!
        precondition(image.width == 2048 && image.height == 2048)
        scale = 2048 / grid
        var bytes = [UInt8](repeating:0,count:2048*2048*4)
        bytes.withUnsafeMutableBytes {
            let ctx = CGContext(data:$0.baseAddress,width:2048,height:2048,bitsPerComponent:8,bytesPerRow:8192,
                                space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
            ctx.draw(image,in:CGRect(x:0,y:0,width:2048,height:2048))
        }
        var lum = [Float](repeating:0,count:2048*2048)
        var sum = [Double](repeating:0,count:2049*2049)
        for y in 0..<2048 {
            var row = 0.0
            for x in 0..<2048 {
                let i = y*2048+x
                let l = 0.25*Float(bytes[4*i])+0.6*Float(bytes[4*i+1])+0.15*Float(bytes[4*i+2])
                lum[i] = l
                row += Double(l)
                sum[(y+1)*2049+x+1] = sum[y*2049+x+1]+row
            }
        }
        pixels=lum; integral=sum
    }
    func detail(_ x:Double,_ y:Double, radius:Double=40) -> Double {
        let sx = x*scale, sy = y*scale
        let ix = Int(sx), iy = Int(sy), k = iy*2048+ix
        let dx = Float(sx-Double(ix)), dy = Float(sy-Double(iy))
        let a = pixels[k]*(1-dx)+pixels[k+1]*dx
        let b = pixels[k+2048]*(1-dx)+pixels[k+2049]*dx
        let l = Double(a*(1-dy)+b*dy)
        let r = Int(radius*scale)
        let p = (iy-r)*2049+ix-r, q = p+2*r*2049
        let mean = (integral[q+2*r]-integral[p+2*r]+integral[p]-integral[q])/Double(4*r*r)
        return max(-40,min(16,(l-mean)*1.27 + (mean-240)*0.24))
    }
}

let args = CommandLine.arguments
let front = Cloth(args[1]), back = Cloth(args[2]), quarter = Cloth(args[3]), raised = Cloth(args[4],grid:1152)
let tau = 2*Double.pi
func ease(_ a:Double, _ b:Double, _ x:Double) -> Double {
    let t = max(0,min(1,(x-a)/(b-a)))
    return t*t*(3-2*t)
}
func bump(_ x:Double) -> Double { exp(-x*x) }
func mix(_ a:Double,_ b:Double,_ t:Double) -> Double { a+(b-a)*t }

// Distance up the pattern is measured from the turned lower edge.
// The armhole is at 81 mm. Blend away from the cutout towards the
// oblique views to follow the diagonal folds under the sleeve.
func body(_ u:Double,_ h:Double) -> Double {
    let a = tau*u, c = cos(a), x = abs(sin(a)), sign = sin(a)<0 ? -1.0:1.0
    let t = min(1,h/81), high = max(0,(h-81)/79)
    let underarm = 1-ease(65,97,h)
    let fraction = x*(1+0.15*high)
    let f = min(1,fraction)
    let fall = f*f*f
    let direction = 1-ease(-0.2,0.2,c)
    let frontY = 710 - 293*t - (174+57*fall)*high
    let backY = 614 - 226*t - (201-13*fall)*high
    let fw = 181+22*t+51*high
    let bw = 152+26*t+33*high
    let face = front.detail(485+sign*f*fw,frontY)
    let rear = back.detail(480-sign*f*bw,backY)
    var cloth = mix(face,rear,direction)
    // Offset the two sides slightly. The two references have different
    // shoulder angles, so the strongest folds needn't mirror one another.
    let angle = acos(c)
    let section = (angle-0.89) + sign*0.022
    let qx = 498+section*169 + 20*t + 66*high
    let qy = 617-232*t-215*high+14*section
    let rx = 525+section*232 + 33*t + 101*high
    let ry = 800-338*t-246*high+17*section
    let coverage = ease(0.48,0.94,angle)*(1-ease(1.38,1.94,angle))*(1-ease(103,143,h))
    if coverage>0 {
        let edge = max(0,section-0.45)
        let profile = quarter.detail(qx-92*edge,qy,radius:36)
        let lift = raised.detail(rx-145*edge,ry,radius:46)
        let drape = mix(profile,lift,sign>0 ? 0.26:0.80)
        cloth = mix(cloth, drape, coverage*0.88)
    }
    // Narrow welt at each side seam, with a little gathering at its foot.
    let seam = (angle-Double.pi/2)*58 + 0.55*sin(0.065*h)
    cloth += (5*bump((abs(seam)-0.92)/0.55)-17*bump(seam/0.39))*underarm
    cloth -= 6*bump((abs(seam)-3.4+0.09*h)/1.7)*bump((h-9)/12)
    // Tension radiates forward from the underarm notch. The seam on top
    // of the shoulder ends just before the rib neckband.
    let dist = (angle-1.16)*62
    let pull = h-79.0-0.19*dist+0.012*dist*dist+1.2*sign
    let strength = bump((dist+11)/17)
    cloth += (9*bump((pull-3)/3.1)-16*bump(pull/2.1))*strength
    cloth -= 11*bump(dist/17)*bump((h-79)/16)
    let bias = seam + 2.1 + 0.14*(h-146)
    let shoulder = ease(145,148,h)*(1-ease(159,161,h))
    cloth += (6*bump((bias-1)/0.9)-15*bump(bias/0.5))*shoulder
    // Bias binding at the neck only. The hem is folded jersey, not ribbing.
    let neck = ease(158,162,h)
    cloth = mix(cloth,-2.0+4.6*cos(tau*192*u),neck)
    cloth += 5*bump((h-163)/1.3)-6*bump((h-160.8)/0.82)-9*bump((h-168.4)/0.55)
    cloth += 3*(1-ease(7,9,h))-5*bump((h-9)/1.3)-4*bump((h-1.1)/0.55)
    return cloth
}

func sleeve(_ u:Double, _ v:Double, _ right:Bool) -> Double {
    // Travel from the cap to the folded cuff. Do not sample the mannequin
    // or the inside of the opening, even on the foreshortened sleeve.
    let a = u*tau, top = 0.5+0.5*sin(a)
    let t = min(1,v/74)
    let x = mix(655+54*top,695+110*top,t) + 13*sin(Double.pi*t)
    let y = mix(337-167*top,424-76*top,t)
    let oblique = quarter.detail(x,y,radius:26)
    let backFold = back.detail(mix(673+37*top,687+102*top,t),mix(350-144*top,412-61*top,t),radius:26)
    let fold = mix(oblique,backFold,ease(-0.32,0.32,-cos(a)))
    let bias = right ? 0.8 : -0.5
    let ridge = (top-0.60+0.14*t)*17+bias
    let shoulder = (5*bump(ridge-1)-10*bump(ridge))*bump((v-20)/22)
    var value = 0.77*fold + shoulder - 15*bump(top/0.21) - 8
    // Sleeve cap, eased seam and inner sleeve selvage.
    let tuck = (top - 0.34 + 0.26*t)*18
    value += (5*bump(tuck-1)-14*bump(tuck))*bump((v-15)/20)
    value -= 12*bump((u-0.75)/0.003)
    value += 7*bump((v-2.6)/1.25)-20*bump((v-1)/0.68)
    value += 3*ease(65,68,v) - 4*bump((v-64)/1.7) - 7*bump((v-73.6)/0.6)
    return value
}

let width=2048, height=1024
let canvas=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:width,pixelsHigh:height,bitsPerSample:8,
                            samplesPerPixel:3,hasAlpha:false,isPlanar:false,colorSpaceName:.deviceRGB,
                            bytesPerRow:width*3,bitsPerPixel:24)!
let dest=canvas.bitmapData!
var random: UInt32 = 0xADAB156
func noise() -> Double {
    random = random &* 1664525 &+ 1013904223
    return Double(random>>8)/16777216-0.5
}
for j in 0..<height {
    let row = Double(j)+0.5
    let onSleeve = row>=700
    let mm = onSleeve ? min(74,max(0,(row-736)*110/384)) : min(169,max(0,(row-24)*170/640))
    let grain = tau*mm/1.47
    let slub = noise()*1.9
    var nap = 0.0
    for i in 0..<width {
        let column = Double(i)+0.5
        let u = onSleeve ? (column.truncatingRemainder(dividingBy:1024)-16)/992 : column/2048
        let relief = onSleeve ? sleeve(u,mm,i>=1024) : body(u,mm)
        nap = 0.80*nap + 1.9*noise()
        let wale = tau*u*(onSleeve ? 159:326) + 1.05*cos(grain)
        let yarn = 1.8*cos(wale)+1.2*sin(grain)+1.1*sin(wale+grain)
        let l = 232.5 + relief + yarn + slub + 5.0*noise() + nap
        let k = (j*width+i)*3
        dest[k] = UInt8(clamping:Int(l))
        dest[k+1] = UInt8(clamping:Int(l-0.4))
        dest[k+2] = UInt8(clamping:Int(l+3.0))
    }
}
try canvas.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:args[5]))
