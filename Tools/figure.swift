// Bake the built-in figure only. Input is the pristine rig copied by build.sh.
import Foundation
import simd

struct Joint: Codable {
    let name:String, parent:Int
    var rest:[Float], inverse:[Float]
}
struct Clip: Codable { let name:String, offset:Int, frames:Int; var lift:[Float]? }
struct Mesh: Codable { let name:String, vertices:Int, triangles:Int }
struct Rig: Codable { var bones:[Joint]; var clips:[Clip]; var meshes:[Mesh] }
let folder=URL(fileURLWithPath:CommandLine.arguments[1])
func file(_ name:String)->URL {folder.appendingPathComponent(name)}
func floats(_ name:String)throws->[Float] {
    try Data(contentsOf:file(name)).withUnsafeBytes {Array($0.bindMemory(to:Float.self))}
}
func write(_ values:[Float],_ name:String)throws {
    try values.withUnsafeBytes {try Data($0).write(to:file(name),options:.atomic)}
}
func vec(_ a:[Float],_ i:Int)->SIMD3<Float> {SIMD3(a[i],a[i+1],a[i+2])}
func put(_ v:SIMD3<Float>,_ a:inout [Float],_ i:Int){a[i]=v.x;a[i+1]=v.y;a[i+2]=v.z}
func matrix(_ a:[Float])->simd_float4x4 {a.withUnsafeBytes{$0.loadUnaligned(as:simd_float4x4.self)}}
func trs(_ a:[Float],_ i:Int)->simd_float4x4 {
    let q=simd_quatf(ix:a[i+3],iy:a[i+4],iz:a[i+5],r:a[i+6])
    var m=simd_float4x4(simd_normalize(q))
    for k in 0..<3 {m[k] *= a[i+7+k]}
    m[3]=SIMD4(vec(a,i),1);return m
}
var rig=try JSONDecoder().decode(Rig.self,from:Data(contentsOf:file("pet.json")))
let joints=rig.bones, count=joints.count
let indices=Dictionary(uniqueKeysWithValues:joints.indices.map{(joints[$0].name,$0)})
func joint(_ role:String)->Int {indices["mixamorig:"+role]!}
let hips=joint("Hips"), coin=indices["Coin_Prop"]!, seat=indices["Seat_Prop"]!
let bind=joints.map {matrix($0.inverse).inverse}
struct Registration: Decodable {
    let vertices: Int
    let triangles: Int
    let positions: [[Float]]
}
// Joint positions come from the Mixamo skin fitted to the regenerated model.
// The existing clips keep their canonical joint axes and prop channels.
let registration = try JSONDecoder().decode(Registration.self, from: Data(contentsOf: file("registration.json")))
precondition(registration.positions.count == joints.count && registration.positions.allSatisfy { $0.count == 3 })
guard let body = rig.meshes.firstIndex(where: { $0.name == "character" }) else { fatalError("缺少美琴网格") }
rig.meshes[body] = Mesh(name:"character", vertices:registration.vertices, triangles:registration.triangles)
let fitted = registration.positions.map { vec($0, 0) }
let raw=try floats("character.vertex")
precondition(raw.count == registration.vertices * 8)
let ys=stride(from:1,to:raw.count,by:8).map{raw[$0]}
let sole=ys.min()!, crown=ys.max()!, height=crown-sole
let hipY=fitted[hips].y, ankle=fitted[joint("LeftFoot")].y, thigh=fitted[joint("LeftUpLeg")].y
let targetHip=sole+height*(sqrt(Float(5))-1)/2
let scale=(crown-targetHip)/(crown-hipY), extra=height*(1-scale)
func shape(_ point:SIMD3<Float>)->SIMD3<Float> {
    var p=point*scale
    p.y += sole*(1-scale)+extra*max(0,min(1,(point.y-ankle)/(thigh-ankle)))
    return p
}
var verts=raw
for i in stride(from:0,to:verts.count,by:8) {
    let p=vec(raw,i)
    var shaped=shape(p)
    // Give the leather vamp and toe a readable silhouette below the sock cuff.
    let cuff=max(0,min(1,(ankle-p.y)/0.025))
    let foot=fitted[joint(p.x>0 ? "LeftFoot":"RightFoot")]
    shaped.x += (p.x-foot.x)*0.12*cuff
    shaped.z += (p.z-foot.z)*0.18*cuff
    shaped.y += 0.16*min(max(0,p.y-sole),0.045)*cuff
    put(shaped,&verts,i)
    let stretch=(p.y>ankle && p.y<thigh) ? scale+extra/(thigh-ankle):scale
    let n=vec(raw,i+3)
    put(simd_normalize(SIMD3(n.x/scale,n.y/stretch,n.z/scale)),&verts,i+3)
}
try write(verts,"character.figure")
let newBind = bind.indices.map { index -> simd_float4x4 in
    var result = bind[index]
    result[3] = SIMD4(shape(fitted[index]), 1)
    return result
}
var shifts=[SIMD3<Float>]()
for i in joints.indices {
    let parent=joints[i].parent
    let local=parent<0 ? newBind[i]:newBind[parent].inverse*newBind[i]
    let t=SIMD3(local[3].x,local[3].y,local[3].z)
    shifts.append(t-vec(joints[i].rest,0)*scale)
    put(t,&rig.bones[i].rest,0)
    var inv=newBind[i].inverse
    rig.bones[i].inverse=withUnsafeBytes(of:&inv){Array($0.bindMemory(to:Float.self))}
}
var token=try floats("coin.vertex")
for i in stride(from:0,to:token.count,by:8) {put(shape(vec(token,i)),&token,i)}
try write(token,"coin.vertex")
var chair=try floats("chair.vertex")
for i in stride(from:0,to:chair.count,by:8) {put(vec(chair,i)*scale,&chair,i)}
try write(chair,"chair.vertex")

let supports=["LeftFoot","RightFoot","LeftToeBase","RightToeBase","LeftToe_End","RightToe_End"].map(joint)
var chain=Set(supports)
for i in supports {var p=joints[i].parent;while p>=0 {chain.insert(p);p=joints[p].parent}}
let legs=chain.sorted()
let z=SIMD3<Float>(0,0,1),y=SIMD3<Float>(0,1,0)
let corrections=[joint("RightArm"):simd_quatf(angle:0.27,axis:z),
                 joint("RightForeArm"):simd_quatf(angle:0.66,axis:z),
                 joint("RightHand"):simd_quatf(angle:0.24,axis:z),
                 joint("LeftArm"):simd_quatf(angle:0.1,axis:z),
                 joint("LeftForeArm"):simd_quatf(angle:0.46,axis:y)*simd_quatf(angle:-0.23,axis:z),
                 joint("RightUpLeg"):simd_quatf(angle:0.075,axis:z)]
func bake(_ values:inout [Float],_ clip:Clip) {
    var oldWorld=Array(repeating:matrix_identity_float4x4,count:count),newWorld=oldWorld
    var clearance=[Float]()
    let cloth = joints.indices.filter { joints[$0].name.hasPrefix("SkirtFollow_") || joints[$0].name.hasPrefix("SkirtBack_") }
    let followsHand = clip.name == "CoinToss" || clip.name == "CoinFlick"
    let guides = clip.name == "SideSit" ? cloth : (followsHand ? [coin] : [])
    let anchor = followsHand ? joint("RightHand") : hips
    let evaluated = guides.isEmpty ? legs : Array(joints.indices)
    for frame in 0..<clip.frames {
        let base=clip.offset+frame*count*10
        for i in evaluated {
            let p=joints[i].parent, local=trs(values,base+i*10)
            oldWorld[i]=p<0 ? local:oldWorld[p]*local
        }
        if clip.name=="CrossPeace" {
            let identity=simd_quatf(real:1,imag:.zero)
            var original=Array(repeating:identity,count:count), revised=original
            for i in joints.indices {
                let k=base+i*10+3,parent=joints[i].parent
                let q=simd_quatf(ix:values[k],iy:values[k+1],iz:values[k+2],r:values[k+3])
                let parentQ=parent<0 ? identity:revised[parent]
                original[i]=(parent<0 ? identity:original[parent])*q
                if let turn=corrections[i] {
                    revised[i]=turn*original[i]
                    let r=simd_normalize(parentQ.inverse*revised[i]).vector
                    for j in 0..<4 {values[k+j]=r[j]}
                } else {revised[i]=parentQ*q}
            }
        }
        for i in joints.indices {
            let k=base+i*10
            put(vec(values,k)*scale+shifts[i],&values,k)
        }
        for i in evaluated {
            let p=joints[i].parent,local=trs(values,base+i*10)
            newWorld[i]=p<0 ? local:newWorld[p]*local
        }
        // These channels were authored in world space. Restore their offsets
        // from the fitted pelvis or hand after changing the limb lengths.
        for i in guides {
            let offset = oldWorld[i][3] - oldWorld[anchor][3]
            var point = newWorld[anchor][3] + offset * scale
            if joints[i].name.hasPrefix("SkirtFollow_") {
                point += SIMD4<Float>(0, 0.014, 0.014, 0)
            }
            let parent = joints[i].parent
            let local = parent < 0 ? point : newWorld[parent].inverse * point
            put(SIMD3(local.x, local.y, local.z), &values, base+i*10)
        }
        // Retain the source clip's foot contact and jump height, even with bent knees.
        let low=supports.map{oldWorld[$0][3].y}.min()!
        let lift=low*scale-supports.map{newWorld[$0][3].y}.min()!
        if clip.name=="Jump" {clearance.append(low)}
        values[base+hips*10+1]+=lift
        values[base+coin*10+1]+=lift
        if clip.name=="SideSit" {
            // Feet of the chair stay grounded; its seat follows the seated pelvis.
            values[base+seat*10+8] *= 1+(extra+lift)/(0.28*scale)
        }
    }
    if let low=clearance.min(),let high=clearance.max(),high>low,
       let index=rig.clips.firstIndex(where:{$0.name==clip.name}) {
        rig.clips[index].lift=clearance.map{($0-low)/(high-low)}
    }
}
var motion=try floats("motion.bin")
for clip in rig.clips {bake(&motion,clip)}
try write(motion,"motion.bin")
for url in try FileManager.default.contentsOfDirectory(at:file("Motions"),includingPropertiesForKeys:nil) where url.pathExtension=="clip" {
    let name="Motions/"+url.lastPathComponent
    var data=try floats(name)
    bake(&data,Clip(name:url.deletingPathExtension().lastPathComponent,offset:0,frames:data.count/(count*10)))
    try write(data,name)
}
try JSONEncoder().encode(rig).write(to:file("pet.json"),options:.atomic)
