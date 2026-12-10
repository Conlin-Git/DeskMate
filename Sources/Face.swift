import SceneKit

enum FaceMood: String, CaseIterable {
    case neutral, smile, angry

    init(action: PetAction?) {
        switch action?.rawValue {
        case "Annoyed", "VendingKick": self = .angry
        case "CrossPeace", "Jump", "Clap", "Cheering", "Standing_Clap", "Waving": self = .smile
        default: self = .neutral
        }
    }
}

struct Blink {
    private var next: Double?
    mutating func amount(at now: Double) -> Double {
        guard let next else {
            self.next = now + Double.random(in: 2.6...5.5)
            return 0
        }
        let t = now - next
        if t < 0 { return 0 }
        if t < 0.09 { return t / 0.09 }
        if t < 0.13 { return 1 }
        if t < 0.26 { return 1 - (t - 0.13) / 0.13 }
        self.next = now + Double.random(in: 2.6...5.5)
        return 0
    }
}

// The built-in model has painted eyes and lips. Each translucent decal follows
// the fitted facial surface, so hair and the silhouette still occlude the ink.
final class PaintedFace {
    private final class Layer {
        let node: SCNNode
        let images: [FaceMood: [NSImage?]]
        private var previousMood: FaceMood?
        private var previousStep = -1

        init(geometry: SCNGeometry, images: [FaceMood: [NSImage?]]) {
            self.images = images
            let copy = geometry.copy() as! SCNGeometry
            let mat = SCNMaterial()
            mat.lightingModel = .blinn
            mat.specular.contents = NSColor(calibratedWhite: 0.055, alpha: 1)
            mat.isDoubleSided = true
            mat.writesToDepthBuffer = false
            mat.diffuse.mipFilter = .linear
            copy.materials = [mat]
            node = SCNNode(geometry: copy)
            node.renderingOrder = 1
            node.isHidden = true
        }
        func bind(bones: [SCNNode], inverses: [NSValue], weights: SCNGeometrySource, indices: SCNGeometrySource) {
            node.skinner = SCNSkinner(baseGeometry:node.geometry, bones:bones, boneInverseBindTransforms:inverses,
                                      boneWeights:weights, boneIndices:indices)
        }
        func set(_ mood: FaceMood, amount: Double) {
            let step = Int((min(1, max(0, amount))*4).rounded())
            guard step != previousStep || mood != previousMood else { return }
            previousMood = mood
            previousStep = step
            let image = images[mood]?[step]
            node.geometry?.firstMaterial?.diffuse.contents = image
            node.isHidden = image == nil
        }
    }
    private let eyes: Layer, mouth: Layer
    let root = SCNNode()

    init(raw: Data, shaped: Data, triangles: Data, weights: Data, boneIDs: Data, bones: [SCNNode], inverses: [NSValue], resources: URL) throws {
        let vertices = raw.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        let figure = shaped.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        let indices = triangles.withUnsafeBytes { Array($0.bindMemory(to: UInt32.self)) }
        let sourceWeights = weights.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        let sourceIDs = boneIDs.withUnsafeBytes { Array($0.bindMemory(to: UInt16.self)) }
        func layer(_ name: String, _ rect: CGRect) throws -> Layer {
            var points = [SCNVector3](), normals = [SCNVector3](), uv = [CGPoint]()
            var local = [Int: Int32](), faces = [Int32]()
            var skinWeights = [Float](), skinIDs = [UInt16]()
            func projected(_ i: Int) -> CGPoint {
                CGPoint(x: Double(vertices[i*8] + 0.1)*2400, y: Double(1.17-vertices[i*8+1])*2400)
            }
            let padded = rect.insetBy(dx: -15, dy: -15)
            for t in stride(from: 0, to: indices.count, by: 3) {
                let a = Int(indices[t]), b = Int(indices[t+1]), c = Int(indices[t+2])
                guard vertices[a*8+2] > 0.012, padded.contains(projected(a)) ||
                        padded.contains(projected(b)) || padded.contains(projected(c)) else { continue }
                for i in [a,b,c] {
                    if let n = local[i] { faces.append(n); continue }
                    let n = Int32(points.count)
                    local[i] = n
                    faces.append(n)
                    let k = i*8, p = projected(i)
                    let normal = SIMD3(figure[k+3],figure[k+4],figure[k+5])
                    let position = SIMD3(figure[k],figure[k+1],figure[k+2]) + normal * 0.00008 + SIMD3(0,0,0.0003)
                    skinWeights.append(contentsOf:sourceWeights[i*4..<i*4+4])
                    skinIDs.append(contentsOf:sourceIDs[i*4..<i*4+4])
                    points.append(SCNVector3(position))
                    // Use the broader facial curvature for the paint. The neutral
                    // mesh has raised eyelashes and a creased, closed mouth.
                    let smooth = simd_normalize(SIMD3(figure[k]*8, name == "eye" ? -0.10 : -0.28, 1))
                    normals.append(SCNVector3(smooth))
                    uv.append(CGPoint(x: (p.x-rect.minX)/rect.width, y: (p.y-rect.minY)/rect.height))
                }
            }
            let geo = SCNGeometry(sources: [.init(vertices:points), .init(normals:normals), .init(textureCoordinates:uv)],
                                  elements: [.init(indices:faces,primitiveType:.triangles)])
            var images = [FaceMood: [NSImage?]]()
            for mood in FaceMood.allCases {
                images[mood] = try (0...4).map { step in
                    if mood == .neutral && step == 0 { return nil }
                    let file = "\(mood.rawValue)-\(name)-\(step).png"
                    guard let image = NSImage(contentsOf: resources.appendingPathComponent("Face/"+file)) else {
                        throw PetError("缺少表情贴图 "+file)
                    }
                    return image
                }
            }
            let layer = Layer(geometry:geo, images:images)
            let weights = SCNGeometrySource(data:skinWeights.withUnsafeBytes { Data($0) }, semantic:.boneWeights,
                vectorCount:points.count, usesFloatComponents:true, componentsPerVector:4, bytesPerComponent:4, dataOffset:0, dataStride:16)
            let ids = SCNGeometrySource(data:skinIDs.withUnsafeBytes { Data($0) }, semantic:.boneIndices,
                vectorCount:points.count, usesFloatComponents:false, componentsPerVector:4, bytesPerComponent:2, dataOffset:0, dataStride:8)
            layer.bind(bones:bones, inverses:inverses, weights:weights, indices:ids)
            return layer
        }
        eyes = try layer("eye", CGRect(x:100,y:222,width:274,height:132))
        mouth = try layer("mouth", CGRect(x:181,y:382,width:119,height:52))
        root.addChildNode(eyes.node)
        root.addChildNode(mouth.node)
    }
    init(sharing face: PaintedFace, bones: [SCNNode]) {
        eyes = Layer(geometry:face.eyes.node.geometry!, images:face.eyes.images)
        mouth = Layer(geometry:face.mouth.node.geometry!, images:face.mouth.images)
        for (copy,original) in [(eyes,face.eyes),(mouth,face.mouth)] {
            let skin = original.node.skinner!
            copy.bind(bones:bones,inverses:skin.boneInverseBindTransforms!,weights:skin.boneWeights,indices:skin.boneIndices)
            root.addChildNode(copy.node)
        }
    }
    func apply(_ mood: FaceMood, blink: Double, opening: Double) {
        eyes.set(mood,amount:blink)
        mouth.set(mood,amount:opening)
    }
}
