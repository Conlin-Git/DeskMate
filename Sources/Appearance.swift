import SceneKit
import simd

// The face has baked irises. Blend each eye's central surface into a head-relative
// driver, feathering to zero at the eyelids so the original eye artwork follows the gaze.
func bindEyes(vertices: Data, weights: inout Data, indices: inout Data, head: Int, driver: Int) {
    vertices.withUnsafeBytes { vRaw in weights.withUnsafeMutableBytes { wRaw in indices.withUnsafeMutableBytes { iRaw in
        let v = vRaw.bindMemory(to: Float.self), w = wRaw.bindMemory(to: Float.self)
        let ids = iRaw.bindMemory(to: UInt16.self)
        for i in 0 ..< v.count / 8 {
            let x=v[8*i], y=v[8*i+1], z=v[8*i+2]
            guard z > 0.029, z < 0.052, y > 1.033, y < 1.063 else { continue }
            let center: SIMD2<Float> = x < 0 ? SIMD2(-0.034,1.0473) : SIMD2(0.0332,1.0493)
            let radius = simd_length((SIMD2(x,y)-center) / SIMD2<Float>(0.015,0.0118))
            guard radius < 1 else { continue }
            let t = min(1,(1-radius)/0.38), influence=t*t*(3-2*t)
            let slots = 4*i ..< 4*i+4
            guard let h = slots.first(where: { Int(ids[$0]) == head && w[$0] > 0 }),
                  let free = slots.first(where: { w[$0] == 0 }) else { continue }
            let part = w[h]*influence
            w[h] -= part; w[free]=part; ids[free]=UInt16(driver)
        }
    } } }
}
