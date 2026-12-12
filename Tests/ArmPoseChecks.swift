import simd

/// Check the sampled skeleton, including clothing corrections. A wrist
/// rotation around the forearm and an actual bend have separate limits.
func checkArmPoses(_ character: Character) throws {
    let indices=Dictionary(uniqueKeysWithValues: character.info.bones.enumerated().map { ($0.element.name,$0.offset) })
    let rest=character.rest
    func joint(_ name: String) throws -> Int {
        guard let i=indices["mixamorig:"+name] else { throw PetError("缺少骨骼 "+name) }
        return i
    }
    struct Arm {
        let upper, elbow, wrist: Int
        let fingers: [Int]
    }
    let arms=try ["Left","Right"].map { side in
        let fingers=try ["Thumb","Index","Middle","Ring","Pinky"].flatMap { name in
            try (1...3).map { try joint(side+"Hand"+name+String($0)) }
        }
        return try Arm(upper:joint(side+"Arm"),elbow:joint(side+"ForeArm"),wrist:joint(side+"Hand"),fingers:fingers)
    }
    let outfits = [false,true].flatMap { jeans in
        [false,true].compactMap { tee in WardrobePose(character,denim:jeans,tee:tee) }
    }
    try check(outfits.count==4,"四种上衣和下装组合可进行手部检查")
    let degree=Float.pi/180
    var frames=0
    for action in PetAction.allCases {
        try character.prepare(action)
        let last=Int((character.duration(action)*30).rounded())
        var previous=Array(repeating:SIMD4<Float>.zero,count:outfits.count*arms.count)
        for frame in 0...last {
            let time=Double(frame)/30
            let base=character.sample(action,time)
            for (look,outfit) in outfits.enumerated() {
                var pose=base
                outfit.fit(&pose,action:action,time:time)
                for (side,arm) in arms.enumerated() {
                    // The salsa wrist once crossed the quaternion branch cut
                    // and jumped over 100° in one sampled frame.
                    let slot=look*arms.count+side
                    let wrist=pose[arm.wrist].rotation.vector
                    if frame>0 && abs(simd_dot(previous[slot],wrist)) < cos(35*degree) {
                        throw PetError("手腕瞬间翻转 \(action.rawValue) 第 \(frame) 帧")
                    }
                    previous[slot]=wrist
                    func valid(_ joint:Int, _ bend:Float, _ twist:Float)->Bool {
                        let q=pose[joint].rotation*rest[joint].rotation.inverse
                        let axis=simd_normalize(rest[joint].position)
                        return simd_dot(axis,q.act(axis)) >= cos(bend*degree)
                            && 2*atan2(abs(simd_dot(q.imag,axis)),abs(q.real)) <= twist*degree
                    }
                    let rigid = [arm.upper,arm.elbow,arm.wrist].allSatisfy { i in
                        pose[i].position==base[i].position && pose[i].scale==base[i].scale &&
                        abs(simd_length_squared(pose[i].rotation.vector)-1)<0.0001
                    }
                    let fingers=arm.fingers.allSatisfy { i in
                        pose[i].position==base[i].position && pose[i].scale==base[i].scale &&
                        abs(simd_dot(rest[i].rotation.vector,pose[i].rotation.vector)) >= cos(50*degree)
                    }
                    if !rigid || !fingers || !valid(arm.wrist,85,54) || !valid(arm.elbow,151,100) {
                        throw PetError("手臂或手指关节超限 \(action.rawValue) 第 \(frame) 帧，腕骨 \(arm.wrist)")
                    }
                }
            }
            frames+=1
        }
    }
    print("手部回归通过，\(PetAction.allCases.count) 个动作，\(frames) 帧，\(outfits.count) 种衣物组合")
}
