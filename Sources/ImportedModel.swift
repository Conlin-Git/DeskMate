import SceneKit

struct ModelCache: Decodable {
    struct Node: Decodable { let name:String, parent:Int, local:[Float], inverse:[Float], joint:Bool }
    struct Part: Decodable { let name:String, vertices:Int, triangles:Int, skin:Bool, color:[CGFloat], texture:String }
    let nodes:[Node], parts:[Part]
}
private func matrix(_ a:[Float])->simd_float4x4 {
    func col(_ i:Int)->SIMD4<Float> {SIMD4(a[i],a[i+1],a[i+2],a[i+3])}
    return simd_float4x4(columns:(col(0),col(4),col(8),col(12)))
}

final class ImportedModel {
    let root=SCNNode(), skeleton=SCNNode(), top=SCNNode()
    let info:ModelCache, nodes:[SCNNode]
    let height:Float
    var mapping:[String:Int]=[:]
    private var pairs:[(source:Int,target:Int,offset:simd_quatf)]=[]
    // FBX does not store Blender's half-rotation constraints. Only recognise
    // helpers sharing the driven bone's parent, pivot and rest orientation.
    private var hinges:[(source:Int,target:Int,rest:simd_quatf)]=[]
    static let hingeRoles = ["Left","Right"].flatMap { side in ["UpLeg","Leg","ForeArm"].map { side+$0 } }
    private var hip:(source:Int,target:Int,start:SIMD3<Float>,reference:Float,ratio:Float)?
    /// Every part with its untouched geometry and material; textured ones can be painted.
    struct Part { let name:String, node:SCNNode, geometry:SCNGeometry, material:SCNMaterial, texture:URL? }
    private(set) var parts:[Part]=[]
    var surfaces:[(name:String,node:SCNNode,texture:URL)] {parts.compactMap {p in p.texture.map {(p.name,p.node,$0)}}}
    var skinnedParts:[Part] {parts.filter {$0.node.skinner != nil}}
    static let required=["Hips","Head","LeftArm","LeftForeArm","RightArm","RightForeArm","LeftUpLeg","LeftLeg","RightUpLeg","RightLeg"]
    static let roles=["Hips","Spine","Spine1","Spine2","Neck","Head"]+["Left","Right"].flatMap { side in ["Shoulder","Arm","ForeArm","Hand","UpLeg","Leg","Foot","ToeBase"].map {side+$0} }
    var canAnimate:Bool { info.parts.contains(where:{$0.skin}) && Self.required.allSatisfy {mapping[$0] != nil} }
    var head:SCNNode {mapping["Head"].map {nodes[$0]} ?? top}
    var joints:[Int] {info.nodes.indices.filter {info.nodes[$0].joint}}
    init(directory:URL) throws {
        let data=try Data(contentsOf:directory.appendingPathComponent("model.json"))
        let cache=try JSONDecoder().decode(ModelCache.self,from:data)
        guard !cache.nodes.isEmpty,cache.nodes.allSatisfy({$0.local.count==16 && $0.inverse.count==16 && $0.parent < cache.nodes.count}) else {throw PetError("角色缓存无效")}
        info=cache;nodes=cache.nodes.map {let n=SCNNode();n.name=$0.name;n.simdTransform=matrix($0.local);return n}
        root.addChildNode(skeleton)
        for (index,b) in cache.nodes.enumerated() {(b.parent<0 ? skeleton:nodes[b.parent]).addChildNode(nodes[index])}
        var low=SIMD3<Float>(repeating:.infinity),high=SIMD3<Float>(repeating:-.infinity)
        let inverse=cache.nodes.map{NSValue(scnMatrix4:SCNMatrix4(matrix($0.inverse)))}
        for part in cache.parts {
            func read(_ suffix:String,_ size:Int)throws->Data {
                let d=try Data(contentsOf:directory.appendingPathComponent(part.name+"."+suffix),options:.mappedIfSafe)
                guard d.count==size else {throw PetError("角色网格不完整")};return d
            }
            let verts=try read("vertex",part.vertices*32)
            verts.withUnsafeBytes { buffer in
                let a=buffer.bindMemory(to:Float.self)
                for i in stride(from:0,to:a.count,by:8) {let p=SIMD3(a[i],a[i+1],a[i+2]);low=simd_min(low,p);high=simd_max(high,p)}
            }
            func source(_ d:Data,_ semantic:SCNGeometrySource.Semantic,_ count:Int,_ offset:Int,_ stride:Int,_ bytes:Int=4,_ float:Bool=true)->SCNGeometrySource {
                SCNGeometrySource(data:d,semantic:semantic,vectorCount:part.vertices,usesFloatComponents:float,componentsPerVector:count,bytesPerComponent:bytes,dataOffset:offset,dataStride:stride)
            }
            let geo=SCNGeometry(sources:[source(verts,.vertex,3,0,32),source(verts,.normal,3,12,32),source(verts,.texcoord,2,24,32)],elements:[SCNGeometryElement(data:try read("tri",part.triangles*12),primitiveType:.triangles,primitiveCount:part.triangles,bytesPerIndex:4)])
            let mat=SCNMaterial();mat.isDoubleSided=true
            if !part.texture.isEmpty,let img=NSImage(contentsOf:directory.appendingPathComponent(part.texture)) {
                mat.diffuse.contents=img
                var flip=SCNMatrix4MakeScale(1,-1,1);flip.m42=1
                mat.diffuse.contentsTransform=flip
                mat.diffuse.wrapS = .repeat;mat.diffuse.wrapT = .repeat
            }
            else if part.color.count==3 {mat.diffuse.contents=NSColor(srgbRed:part.color[0],green:part.color[1],blue:part.color[2],alpha:1)}
            geo.materials=[mat];let n=SCNNode(geometry:geo)
            if part.skin {n.skinner=SCNSkinner(baseGeometry:geo,bones:nodes,boneInverseBindTransforms:inverse,boneWeights:source(try read("weight",part.vertices*16),.boneWeights,4,0,16),boneIndices:source(try read("bone",part.vertices*8),.boneIndices,4,0,8,2,false))}
            skeleton.addChildNode(n)
            parts.append(Part(name:part.name,node:n,geometry:geo,material:mat,
                              texture:mat.diffuse.contents is NSImage ? directory.appendingPathComponent(part.texture):nil))
        }
        height=high.y-low.y
        guard height.isFinite,height>0.00001 else {throw PetError("角色没有有效高度")}
        let scale=1.25/height
        root.simdScale=SIMD3(repeating:scale);root.simdPosition = -SIMD3((low.x+high.x)/2,low.y,(low.z+high.z)/2)*scale
        top.simdPosition=SIMD3((low.x+high.x)/2,high.y,(low.z+high.z)/2);skeleton.addChildNode(top)
    }
    /// Paints each named part and hides covered triangles; everything else returns to its original state.
    func dress(_ textures:[String:OutfitTexture],hidden:[String:IndexSet]=[:]) {
        for part in parts {
            var elements=part.geometry.elements
            if let set=hidden[part.name],!set.isEmpty,!elements.isEmpty {elements[0]=MeshReader.element(elements[0],removing:set)}
            let geometry=SCNGeometry(sources:part.geometry.sources,elements:elements)
            geometry.materials=[OutfitPainter.dress(part.material,with:textures[part.name])]
            part.node.geometry=geometry
            if let skin=part.node.skinner {
                part.node.skinner=SCNSkinner(baseGeometry:geometry,bones:skin.bones,boneInverseBindTransforms:skin.boneInverseBindTransforms,
                                             boneWeights:skin.boneWeights,boneIndices:skin.boneIndices)
            }
        }
    }
    static func canonical(_ name:String)->String {
        var n=(name.components(separatedBy:":").last ?? name).lowercased().replacingOccurrences(of:"mixamorig",with:"")
        n=n.filter(\.isLetterOrNumber)
        let aliases=["pelvis":"hips","upperchest":"spine2","chest":"spine1","leftupperarm":"leftarm","rightupperarm":"rightarm","leftlowerarm":"leftforearm","rightlowerarm":"rightforearm","leftthigh":"leftupleg","rightthigh":"rightupleg","leftcalf":"leftleg","rightcalf":"rightleg"]
        return aliases[n] ?? n
    }
    func bind(to source:Character, overrides:[String:Int]) {
        mapping.removeAll();pairs.removeAll();hinges.removeAll();hip=nil
        for (i,b) in info.nodes.enumerated(){nodes[i].simdTransform=matrix(b.local)}
        var names:[String:Int]=[:]
        for i in joints {names[Self.canonical(info.nodes[i].name)]=i}
        let binds=source.info.bones.map {matrix($0.inverse).inverse}
        let sourceIndex=Dictionary(uniqueKeysWithValues:source.info.bones.enumerated().map{($1.name,$0)})
        var offsets:[Int:(Int,simd_quatf)]=[:]
        for (i,b) in source.info.bones.enumerated() where b.name.hasPrefix("mixamorig:") {
            let role=String(b.name.dropFirst("mixamorig:".count))
            guard let j=overrides[role] ?? names[Self.canonical(role)],nodes.indices.contains(j) else {continue}
            mapping[role]=j
            let target=matrix(info.nodes[j].inverse).inverse
            func orientation(_ m:simd_float4x4)->simd_quatf {let n=SCNNode();n.simdTransform=m;return n.simdOrientation}
            var align=simd_quatf(real:1,imag:.zero)
            if let child=source.info.bones.indices.first(where:{source.info.bones[$0].parent==i && source.info.bones[$0].name.hasPrefix("mixamorig:")}) {
                let key=String(source.info.bones[child].name.dropFirst("mixamorig:".count))
                if let k=overrides[key] ?? names[Self.canonical(key)],nodes.indices.contains(k) {
                    let ab=matrix(info.nodes[k].inverse).inverse.columns.3-target.columns.3
                    let cd=binds[child].columns.3-binds[i].columns.3
                    let a=SIMD3(ab.x,ab.y,ab.z),c=SIMD3(cd.x,cd.y,cd.z)
                    if simd_length(a)>0.00001 && simd_length(c)>0.00001 {align=simd_quatf(from:simd_normalize(a),to:simd_normalize(c))}
                }
            }
            offsets[j]=(i,orientation(binds[i]).inverse*align*orientation(target))
        }
        // Apply parents before children, including rigs with intervening twist bones.
        let ids=Dictionary(uniqueKeysWithValues:nodes.enumerated().map{(ObjectIdentifier($1),$0)})
        func visit(_ n:SCNNode) {
            if let p=ids[ObjectIdentifier(n)], let (i,q)=offsets[p] {pairs.append((i,p,q))}
            n.childNodes.forEach(visit)
        }
        visit(skeleton)
        for role in Self.hingeRoles {
            guard let base = mapping[role], let helper = names[Self.canonical("Volume_"+role)],
                  nodes[base].parent === nodes[helper].parent,
                  simd_distance(nodes[base].simdPosition,nodes[helper].simdPosition) < 0.001,
                  abs(simd_dot(nodes[base].simdOrientation.vector,nodes[helper].simdOrientation.vector)) > 0.999 else { continue }
            hinges.append((base,helper,nodes[helper].simdOrientation))
        }
        if let i=sourceIndex["mixamorig:Hips"],let j=mapping["Hips"] {
            let p=nodes[j].simdWorldPosition
            let ref=binds[i].columns.3.y
            hip=(i,j,p,ref,max(0.1,p.y)/max(0.01,ref))
        }
    }
    func apply(source:Character) {
        guard canAnimate else{return}
        if let h=hip {var p=h.start;p.y+=(source.bones[h.source].simdWorldPosition.y-h.reference)*h.ratio;nodes[h.target].simdWorldPosition=p}
        for pair in pairs {nodes[pair.target].simdWorldOrientation=source.bones[pair.source].simdWorldOrientation*pair.offset}
        for hinge in hinges {
            nodes[hinge.target].simdOrientation = simd_slerp(hinge.rest,nodes[hinge.source].simdOrientation,0.5)
        }
    }
}
private extension Swift.Character { var isLetterOrNumber:Bool {isLetter || isNumber} }
