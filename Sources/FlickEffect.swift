import AppKit
import SceneKit

/// Model-space lightning so that the hands and costume can occlude it as the camera rotates.
final class FlickEffect {
    private enum Ink: Int, CaseIterable { case blueGlow, blue, ice, amberGlow, amber, white }
    private struct Ribbons {
        var points = [SCNVector3]()
        var faces = Array(repeating:[UInt32](),count:Ink.allCases.count)
        let cameraAxis: SIMD3<Float>

        mutating func stroke(_ path: [SIMD3<Float>], width: Float, ink: Ink, taper: Bool = false) {
            let start = UInt32(points.count)
            for i in path.indices {
                let point = path[i]
                let tangent = path[min(i+1,path.count-1)]-path[max(0,i-1)]
                let span = simd_cross(tangent,cameraAxis)
                let t = Float(i)/Float(path.count-1)
                let edge: Float = taper ? max(0.12,sin(t*Float.pi)) : 1
                let offset = span*(width*edge*0.5/max(0.0001,simd_length(span)))
                points += [SCNVector3(point-offset),SCNVector3(point+offset)]
                guard i+1 < path.count else { continue }
                let index = start+UInt32(i*2)
                faces[ink.rawValue] += [index,index+1,index+2,index+2,index+1,index+3]
            }
        }

        mutating func electricity(_ path: [SIMD3<Float>], width: Float) {
            stroke(path,width:width*6.3,ink:.blueGlow,taper:true)
            stroke(path,width:width*2.3,ink:.blue,taper:true)
            stroke(path,width:width,ink:.ice,taper:true)
        }
    }

    private let node = SCNNode()
    private let hips: SCNNode
    private let hand: SCNNode
    private let fingers: SCNNode
    private let elbow: SCNNode
    private let origin: SIMD3<Float>
    private let direction: SIMD3<Float>
    private let release: Double
    private let inks: [SCNMaterial]

    init?(character: Character) {
        func joint(_ name: String) -> SCNNode? { character.bones.first { $0.name == "mixamorig:"+name } }
        guard let clip = character.clips[.coinFlick], let frame = clip.releaseFrame, let path = clip.launch,
              path.count == 6, let hips=joint("Hips"), let hand=joint("RightHand"),
              let fingers=joint("RightHandThumb4"), let elbow=joint("RightForeArm") else { return nil }
        self.hips=hips; self.hand=hand; self.fingers=fingers; self.elbow=elbow
        origin=SIMD3(path[0],path[1],path[2]); direction=SIMD3(path[3],path[4],path[5])
        release=Double(frame)/30
        let palette: [SIMD3<Float>] = [[0.16,0.48,1],[0.24,0.73,1],[0.83,0.97,1],
                                      [1,0.32,0.10],[1,0.67,0.24],[1,0.97,0.83]]
        inks = palette.map { rgb in
            let material = SCNMaterial()
            material.lightingModel = .constant
            material.diffuse.contents = NSColor(srgbRed:CGFloat(rgb.x),green:CGFloat(rgb.y),blue:CGFloat(rgb.z),alpha:1)
            material.isDoubleSided = true
            material.writesToDepthBuffer = false
            return material
        }
        node.name = "coin-lightning"
        node.renderingOrder = 2
        node.isHidden = true
        character.root.addChildNode(node)
    }

    func hide() { node.isHidden = true }

    func update(clipTime: Double, camera: SCNNode) {
        let since = Float(clipTime-release)
        let charge = smooth(Float((clipTime-0.26)/0.56))*smooth((0.38-since)/0.39)
        let flash = since >= 0 ? 1-smooth(since/0.25) : 0
        let wake = since >= 0 ? 1-smooth(since/0.43) : 0
        guard charge > 0 || wake > 0 else { hide(); return }

        let cameraAxis = camera.simdWorldOrientation.act(SIMD3<Float>(0,0,1))
        let screenRight = camera.simdWorldOrientation.act(SIMD3<Float>(1,0,0))
        let screenUp = camera.simdWorldOrientation.act(SIMD3<Float>(0,1,0))
        var ribbons=Ribbons(cameraAxis:cameraAxis)
        let palm=hand.simdWorldPosition, thumb=fingers.simdWorldPosition
        let elbow=elbow.simdWorldPosition, pelvis=hips.simdWorldPosition
        let seed=Int(clipTime*20)

        func arc(_ start: SIMD3<Float>, _ end: SIMD3<Float>, pieces: Int, spread: Float, salt: Int) -> [SIMD3<Float>] {
            (0...pieces).map { point in
                let t=Float(point)/Float(pieces)
                let wiggle=spread*sin(t*Float.pi)
                let x=noise(seed+salt,point*3)*wiggle
                let y=noise(seed+salt,point*3+1)*wiggle
                let z=noise(seed+salt,point*3+2)*wiggle*0.6
                return start+(end-start)*t+SIMD3(x,y,z)
            }
        }
        func branch(_ path: [SIMD3<Float>], seed: Int, width: Float, reach: Float, ink: Ink) {
            let root=path[path.count*2/3]
            let tip=root+reach*SIMD3(noise(seed,1),noise(seed,2),noise(seed,3))
            ribbons.stroke(arc(root,tip,pieces:4,spread:reach*0.2,salt:seed),width:width,ink:ink)
        }
        let pressure = smooth((since+0.42)/0.38)
        let width=0.0014+0.0023*charge+0.0007*pressure
        // Widely spaced arcs pick up strength as the current reaches the hand.
        for strand in 0..<3 {
            let energy = smooth((charge-0.09*Float(strand))/0.85)
            guard energy > 0 else { continue }
            let center=pelvis+SIMD3<Float>(0,[-0.13,0.075,0.45][strand],strand == 2 ? -0.045 : 0)
            let twist=Float(clipTime)*3+Float(strand)*1.67
            let path: [SIMD3<Float>] = (0...13).map { step in
                let t=Float(step)/13
                let angle=twist+t*4.2
                let jitter=noise(seed+strand*29,step)
                let radius: Float=0.18+0.034*jitter+0.058*pressure
                let height=(t-0.5)*0.20+0.035*noise(seed+strand*17,step+12)
                return center+SIMD3(sin(angle)*radius,height,cos(angle)*radius)
            }
            ribbons.electricity(path,width:width*0.85*energy)
            branch(path,seed:seed+strand*61,width:width*0.58,reach:0.094,ink:.blue)
            branch(Array(path.reversed()),seed:seed+strand*59,width:width*0.44,reach:0.085,ink:.ice)
        }

        let handArc=arc(elbow,thumb,pieces:13,spread:0.032,salt:41)
        ribbons.electricity(handArc,width:width)
        for strand in 0..<4 {
            let angle=Float(strand)*Float.pi*0.52+Float(clipTime)*7
            let offset=screenRight*cos(angle)*0.049+screenUp*sin(angle)*0.048+cameraAxis*0.017
            let path=arc(palm+offset,thumb,pieces:6,spread:0.022,salt:77+strand*9)
            ribbons.electricity(path,width:width*0.77)
            branch(path,seed:seed+strand*24,width:width*0.48,reach:0.056,ink:.ice)
        }
        if since < 0 && pressure > 0 {
            let glint=thumb+cameraAxis*0.006
            ribbons.stroke([glint-screenRight*0.029,glint,glint+screenRight*0.032],width:0.0032*pressure,ink:.ice,taper:true)
            ribbons.stroke([glint-screenUp*0.021,glint,glint+screenUp*0.026],width:0.0035*pressure,ink:.ice,taper:true)
        }

        if flash > 0 {
            let length = 0.24+0.55*smooth(since/0.085)
            let hazeEnd = origin+direction*length
            let start=origin+direction*max(0,since-0.060)*2.0
            let streak=[start, start+(hazeEnd-start)*0.24, start+(hazeEnd-start)*0.67, hazeEnd]
            ribbons.stroke(streak,width:0.093*flash+0.008,ink:.amberGlow,taper:true)
            ribbons.stroke(streak,width:0.040*flash+0.004,ink:.amber,taper:true)
            ribbons.stroke(streak,width:0.018*flash+0.002,ink:.white,taper:true)
            for side: Float in [-1,1] {
                let start=origin+screenUp*side*0.015
                let end=hazeEnd+screenUp*side*0.067
                let path=arc(start,end,pieces:14,spread:0.041,salt:Int(side)*19)
                ribbons.electricity(path,width:0.0028*flash+0.0008)
            }
        }

        if wake > 0 {
            let normal = simd_normalize(simd_cross(direction,SIMD3<Float>(0,1,0)))
            let vertical = simd_cross(normal,direction)
            for wave in 0..<2 {
                let age=since-Float(wave)*0.065
                let edge=1-smooth(age/0.28)
                guard age >= 0, edge > 0 else { continue }
                let radius=0.050+0.56*age
                let center=origin+direction*(0.020+0.9*age+Float(wave)*0.065)
                let ring: [SIMD3<Float>] = (0...26).map { index in
                    let angle = Float(index)*Float.pi*1.92/26+Float(wave)*1.22
                    let radial=cos(angle)*normal+sin(angle)*vertical
                    return center+radius*radial
                }
                ribbons.electricity(ring,width:0.0046*edge)
                ribbons.stroke(ring,width:0.0036*edge,ink:.ice,taper:true)
            }
            for spark in 0..<18 {
                let variation = 0.5+0.5*noise(277,spark)
                let angle = Float(spark)*2.39
                let radial = cos(angle)*normal+sin(angle)*vertical
                let speed=1.4+2.7*variation
                let tip=origin+direction*(0.019+since*speed)+radial*(0.021+since*variation*0.43)
                let tail=tip-direction*(0.023+0.082*variation)*wake
                ribbons.stroke([tail,tip],width:(0.0017+0.0023*variation)*wake,ink:spark%4 == 0 ? .ice : .amber)
            }
        }

        let opacity: [Float] = [min(0.39,0.26*charge+0.23*wake),min(1,0.78*charge+0.55*wake),min(1,charge+0.87*wake),
                                 0.40*flash,min(1,0.70*flash+0.34*wake),flash]
        var elements = [SCNGeometryElement](), materials = [SCNMaterial]()
        for ink in Ink.allCases {
            let indices=ribbons.faces[ink.rawValue]
            guard !indices.isEmpty else { continue }
            elements.append(SCNGeometryElement(indices:indices,primitiveType:.triangles))
            let material=inks[ink.rawValue]
            material.transparency=CGFloat(opacity[ink.rawValue])
            materials.append(material)
        }
        let geometry=SCNGeometry(sources:[SCNGeometrySource(vertices:ribbons.points)],elements:elements)
        geometry.materials=materials
        node.geometry=geometry
        node.isHidden=false
    }

    private func smooth(_ value: Float) -> Float {
        let t=min(1,max(0,value))
        return t*t*(3-2*t)
    }

    private func noise(_ seed: Int, _ point: Int) -> Float {
        var bits=UInt32(truncatingIfNeeded:seed &* 1_747 + point &* 1_329)
        bits=(bits ^ (bits >> 16)) &* 0x7feb352d
        bits=(bits ^ (bits >> 15)) &* 0x846ca68b
        return Float((bits ^ (bits >> 16)) & 0xffff)/32767.5-1
    }
}
