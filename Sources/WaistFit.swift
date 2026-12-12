import Foundation
import simd

/// The fitted waist is anchored to the pelvis. A deep bend can carry a
/// skinned hem through the belt or the chest into a raised thigh. Correct
/// the common spine parent, keeping the shoulders, hands and head together.
final class WaistFit {
    private let joints: [Int]
    private let bind: simd_quatf

    init(_ character: Character) {
        let names = ["Hips", "Spine", "LeftUpLeg", "LeftLeg", "RightUpLeg", "RightLeg"]
        let indices = names.compactMap { part in
            character.info.bones.firstIndex { $0.name == "mixamorig:" + part }
        }
        joints = indices
        bind = indices.count == names.count ? character.rest[indices[1]].rotation : simd_quatf(real: 1, imag: .zero)
    }

    func fit(_ pose: inout [Transform], action: PetAction, time: Double, denim: Bool, tee: Bool) {
        guard joints.count == 6 else { return }
        let hips = joints[0], spine = joints[1]
        let up = SIMD3<Float>(0, 1, 0)
        let axis = (pose[spine].rotation * bind.inverse).act(up)
        let rad = Float.pi / 180
        let angle = acos(min(1, max(-1, axis.y))) / rad
        guard angle > 18 else { return }
        let turn = simd_normalize(simd_cross(axis, up))
        // The sides of the hem are wider and reach the waistband earlier.
        // Both outfits share this envelope so a change of top is continuous.
        let limit = 27 + 7 * turn.x * turn.x
        func pressure(_ overlap: Float, _ width: Float) -> Float {
            let d = max(0, overlap + width)
            return d - width * tanh(d / width)
        }
        var correction = pressure(angle - limit, 6)
        for i in [2, 4] {
            let leg = pose[joints[i]], shin = pose[joints[i+1]]
            let offset = leg.position + leg.rotation.act(leg.scale * shin.position) - pose[spine].position
            let knee = pose[hips].scale * offset
            let elevation = simd_smoothstep(Float(-0.105), 0.035, knee.y)
            guard elevation > 0 else { continue }
            let separation = acos(min(1, max(-1, simd_dot(axis, simd_normalize(knee))))) / rad
            let weight = elevation * simd_smoothstep(Float(18), 27, angle)
            correction = max(correction, pressure(69 - separation, 5) * weight)
        }
        var lift = simd_quatf(angle: correction * rad, axis: turn)
        // In the floor sweep the raised right knee passes directly under
        // the sleeve. Anticipate it with the upper body and settle back
        // after the sweep, leaving both frame endpoints unchanged.
        if action.rawValue == "Northern_Soul_Floor_Combo" {
            let frame = Float(time * 30)
            let weight = simd_smoothstep(Float(187), 195, frame) * (1 - simd_smoothstep(Float(199), 209, frame))
            let lean = SIMD3<Float>(-10, 0, -6)
            lift = simd_quatf(angle: simd_length(lean) * rad * weight, axis: simd_normalize(lean)) * lift
        } else if correction <= 0.0001 {
            return
        }
        pose[spine].rotation = simd_normalize(lift * pose[spine].rotation)
    }
}
