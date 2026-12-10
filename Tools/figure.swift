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
// Author the held pose on the fitted skeleton. Directions are in character
// space (+X is her left, +Z is forward), measured from the crossed-stance FBX.
func bakePeace(_ values: inout [Float], _ clip: Clip) {
    let stride = count * 10
    let middle = clip.offset + (clip.frames / 2) * stride
    var pose = Array(values[middle..<middle+stride])
    var world = Array(repeating: matrix_identity_float4x4, count: count)
    func worldPoint(_ role: String) -> SIMD3<Float> {
        let p = world[joint(role)][3]
        return SIMD3(p.x, p.y, p.z)
    }
    func updateWorld() {
        for i in joints.indices {
            let local = trs(pose, i * 10), parent = joints[i].parent
            world[i] = parent < 0 ? local : world[parent] * local
        }
    }
    func orientation(_ m: simd_float4x4) -> simd_quatf {
        // The Mixamo root carries a centimetre-to-metre scale.
        func axis(_ column: SIMD4<Float>) -> SIMD3<Float> {
            simd_normalize(SIMD3(column.x, column.y, column.z))
        }
        return simd_quatf(simd_float3x3(columns: (axis(m[0]), axis(m[1]), axis(m[2]))))
    }
    func turn(_ i: Int, _ rotation: simd_quatf) {
        let parent = joints[i].parent
        let parentRotation = parent < 0 ? simd_quatf(real: 1, imag: .zero) : orientation(world[parent])
        let local = simd_normalize(parentRotation.inverse * rotation * orientation(world[i])).vector
        for c in 0..<4 { pose[i*10+3+c] = local[c] }
        updateWorld()
    }
    func aim(_ role: String, _ child: String, _ direction: SIMD3<Float>) {
        let from = simd_normalize(worldPoint(child) - worldPoint(role))
        turn(joint(role), simd_quatf(from: from, to: simd_normalize(direction)))
    }
    func palm(_ side: String, along: SIMD3<Float>, across: SIMD3<Float>) {
        let hand = side + "Hand", axis = simd_normalize(along)
        aim(hand, hand + "Middle1", axis)
        let width = worldPoint(hand + "Index1") - worldPoint(hand + "Pinky1")
        let a = simd_normalize(width - axis * simd_dot(width, axis))
        let b = simd_normalize(across - axis * simd_dot(across, axis))
        turn(joint(hand), simd_quatf(angle: atan2(simd_dot(axis, simd_cross(a,b)), simd_dot(a,b)), axis: axis))
    }

    updateWorld()
    aim("RightArm", "RightForeArm", [-0.052,-0.141,0.012])
    aim("RightForeArm", "RightHand", [-0.074,0.088,0.012])
    palm("Right", along: [-0.70,0.68,0.18], across: [0.70,0.70,0.08])
    aim("RightHandIndex1", "RightHandIndex2", [-0.41,0.90,0.12])
    aim("RightHandMiddle1", "RightHandMiddle2", [-0.73,0.67,0.09])
    aim("LeftArm", "LeftForeArm", [0.100,-0.100,-0.024])
    aim("LeftForeArm", "LeftHand", [-0.081,-0.072,0.047])
    palm("Left", along: [-0.10,-0.96,-0.26], across: [-0.32,-0.30,0.88])
    for finger in ["Index", "Middle", "Ring", "Pinky"] {
        let name = "LeftHand" + finger
        aim(name+"1", name+"2", [-0.28,-0.83,-0.48])
        aim(name+"2", name+"3", [-0.75,-0.18,-0.64])
        aim(name+"3", name+"4", [-0.72,0.49,-0.50])
    }

    // The supporting knee stays under the hip. The rear knee is beside it
    // in front view, with the bent calf and raised heel visible in profile.
    aim("RightUpLeg", "RightLeg", [0.028,-0.30,0.025])
    aim("RightLeg", "RightFoot", [0.035,-0.32,0.037])
    aim("LeftUpLeg", "LeftLeg", [-0.013,-0.30,0.008])
    aim("LeftLeg", "LeftFoot", [-0.037,-0.29,-0.14])
    for side in ["Right", "Left"] {
        let foot = joint(side+"Foot")
        let pitch: Float = side == "Left" ? 0.58 : 0
        let footRotation = simd_quatf(angle: pitch, axis: SIMD3(1,0,0)) * orientation(newBind[foot])
        turn(foot, footRotation * orientation(world[foot]).inverse)
        let toe = joint(side+"ToeBase")
        let toeRotation = orientation(newBind[toe])
        turn(toe, toeRotation * orientation(world[toe]).inverse)
    }
    let restToe = newBind[joint("RightToeBase")][3].y
    pose[hips*10+1] += restToe - worldPoint("RightToeBase").y

    // Player handles entering and leaving. Pinning loops breathing only,
    // so neither hand drops and neither foot takes the step a second time.
    let chest = joint("Spine2") * 10 + 3
    let resting = simd_quatf(vector: SIMD4(pose[chest],pose[chest+1],pose[chest+2],pose[chest+3]))
    for frame in 0..<clip.frames {
        let offset = clip.offset + frame * stride
        values.replaceSubrange(offset..<offset+stride, with: pose)
        let phase = 2 * Float.pi * Float(frame) / Float(clip.frames-1)
        let breath = simd_quatf(angle: 0.008 * sin(phase), axis: SIMD3(1,0,0))
        let rotation = (resting * breath).vector
        for c in 0..<4 { values[offset+chest+c] = rotation[c] }
    }
}
func bake(_ values:inout [Float],_ clip:Clip) {
    var oldWorld=Array(repeating:matrix_identity_float4x4,count:count),newWorld=oldWorld
    var clearance=[Float]()
    let cloth = joints.indices.filter { joints[$0].name.hasPrefix("SkirtFollow_") || joints[$0].name.hasPrefix("SkirtBack_") }
    let followsHand = clip.name == "CoinFlick"
    let guides = clip.name == "SideSit" ? cloth : (followsHand ? [coin] : [])
    let anchor = followsHand ? joint("RightHand") : hips
    let evaluated = guides.isEmpty ? legs : Array(joints.indices)
    for frame in 0..<clip.frames {
        let base=clip.offset+frame*count*10
        for i in evaluated {
            let p=joints[i].parent, local=trs(values,base+i*10)
            oldWorld[i]=p<0 ? local:oldWorld[p]*local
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
    if clip.name == "CrossPeace" { bakePeace(&values, clip) }
    if let low=clearance.min(),let high=clearance.max(),high>low,
       let index=rig.clips.firstIndex(where:{$0.name==clip.name}) {
        rig.clips[index].lift=clearance.map{($0-low)/(high-low)}
    }
}
// Compose the toss after both source clips have been fitted. Keep its entire
// throwing arm, including the thumb flick and the closing fingers on the catch.
func bakeToss(_ values: inout [Float], stance: Clip, toss: Clip) {
    let stride = count * 10
    let shoulder = joint("RightShoulder"), arm = joint("RightArm"), thumb = joint("RightHandThumb4")
    var throwing = Set([shoulder])
    for i in joints.indices where throwing.contains(joints[i].parent) { throwing.insert(i) }
    let body = joints.indices.filter { !throwing.contains($0) && $0 != coin }
    let release = Int((Float(toss.frames-1) * 0.30).rounded())
    let caught = Int((Float(toss.frames-1) * 0.77).rounded())
    let openArm = simd_quatf(angle: 0.20, axis: SIMD3(0,0,1)) *
                  simd_quatf(angle: -0.48, axis: SIMD3(0,1,0))
    let presentForearm = simd_quatf(angle: -0.6, axis: SIMD3(0,0,1)) *
                         simd_quatf(angle: -0.90, axis: SIMD3(0,1,0))
    let adjustments = [arm: openArm, joint("RightForeArm"): presentForearm]
    var handContacts: [SIMD3<Float>] = []
    var world = Array(repeating: matrix_identity_float4x4, count: count)
    var orientations = Array(repeating: simd_quatf(real: 1, imag: .zero), count: count)
    for frame in 0..<toss.frames {
        let base = toss.offset + frame * stride
        let stanceFrame = frame * (stance.frames-1) / (toss.frames-1)
        for i in body {
            let source = stance.offset + stanceFrame * stride + i*10
            let target = base + i*10
            for k in 0..<10 { values[target+k] = values[source+k] }
        }
        for i in joints.indices {
            let k = base+i*10, parent = joints[i].parent
            let rotation = simd_quatf(ix: values[k+3], iy: values[k+4], iz: values[k+5], r: values[k+6])
            let parentRotation = parent < 0 ? simd_quatf(real: 1, imag: .zero) : orientations[parent]
            var localRotation = rotation
            if let adjustment = adjustments[i] {
                localRotation = simd_normalize(parentRotation.inverse * adjustment * parentRotation * rotation)
                for c in 0..<4 { values[k+3+c] = localRotation.vector[c] }
            }
            orientations[i] = parentRotation * localRotation
            let local = trs(values,k)
            world[i] = parent < 0 ? local : world[parent] * local
        }
        let tip = world[thumb][3]
        handContacts.append(SIMD3(tip.x, tip.y+0.004, tip.z))
    }

    // The shaped coin's vertices are offset from its bone pivot. Rotate it
    // about its visible centre so the spin cannot introduce a second arc.
    precondition(joints[coin].parent < 0)
    var center = SIMD3<Float>.zero
    for i in Swift.stride(from: 0, to: token.count, by: 8) { center += vec(token,i) }
    center /= Float(token.count/8)
    let pivotOffset = newBind[coin].inverse * SIMD4(center,1)
    for frame in 0..<toss.frames {
        let k = toss.offset + frame*stride + coin*10
        let t = max(0, min(1, Float(frame-release)/Float(caught-release)))
        var position = handContacts[frame]
        if frame > release && frame < caught {
            position = handContacts[release]*(1-t) + handContacts[caught]*t
            position.y += 4*t*(1-t)*0.30
        }
        let spin = simd_quatf(angle: 0.55 + 4 * Float.pi * t, axis: SIMD3(1,0,0))
        let offset = SIMD3(pivotOffset.x,pivotOffset.y,pivotOffset.z) * vec(values,k+7)
        put(position - spin.act(offset), &values, k)
        for c in 0..<4 { values[k+3+c] = spin.vector[c] }
    }
}
var motion=try floats("motion.bin")
for clip in rig.clips {bake(&motion,clip)}
guard let stance = rig.clips.first(where: { $0.name == "CrossPeace" }),
      let toss = rig.clips.first(where: { $0.name == "CoinToss" }) else { fatalError("缺少交叉步或抛硬币动作") }
bakeToss(&motion, stance: stance, toss: toss)
try write(motion,"motion.bin")
for url in try FileManager.default.contentsOfDirectory(at:file("Motions"),includingPropertiesForKeys:nil) where url.pathExtension=="clip" {
    let name="Motions/"+url.lastPathComponent
    var data=try floats(name)
    bake(&data,Clip(name:url.deletingPathExtension().lastPathComponent,offset:0,frames:data.count/(count*10)))
    try write(data,name)
}
try JSONEncoder().encode(rig).write(to:file("pet.json"),options:.atomic)
