import Foundation
import simd

/// Small, clip-local rotations from Tools/bake_denim_feet.py. The goal is to
/// separate the wider shoe silhouettes during crossings without stretching a
/// bone or changing the motion of the pelvis. Apply after fitting the ankles.
final class DenimFeet {
    private let joints: [Int]
    private let tracks: [String: Data]
    private static func load(_ resource:String) -> [String:Data] {
        let url = BuiltinClothing.folder.appendingPathComponent(resource)
        guard let data = try? Data(contentsOf:url) else { return [:] }
        return (try? PropertyListDecoder().decode([String:Data].self,from:data)) ?? [:]
    }
    private static let knees = load("knees.bin")
    private static let feet = load("feet.bin")

    init(_ character: Character, knees:Bool = false) {
        tracks = knees ? Self.knees : Self.feet
        joints = ["Left","Right"].flatMap { side in
            ["UpLeg","Leg","Foot"].compactMap { part in
                character.info.bones.firstIndex { $0.name == "mixamorig:"+side+part }
            }
        }
    }

    func fit(_ pose: inout [Transform], action: PetAction, time: Double) {
        guard joints.count == 6, let data = tracks[action.rawValue],
              !data.isEmpty, data.count % 36 == 0 else { return }
        let last = data.count/36-1
        let sample = max(0,min(time*30,Double(last)))
        let lo = Int(sample), hi = min(lo+1,last)
        let fraction = Float(sample-Double(lo))
        // Interpolate the vector part in the hemisphere containing identity.
        // A zero entry passes the original pose through unchanged.
        data.withUnsafeBytes { raw in
            func vector(_ index: Int) -> SIMD3<Float> {
                func read(_ offset: Int) -> Float {
                    Float(Int16(littleEndian:raw.loadUnaligned(fromByteOffset:offset,as:Int16.self))) / 32767
                }
                return SIMD3(read(index),read(index+2),read(index+4))
            }
            for (j,bone) in joints.enumerated() {
                let a = vector(lo*36+j*6), b = vector(hi*36+j*6)
                let v = a+(b-a)*fraction
                let square = simd_length_squared(v)
                guard square > 0, square < 1 else {continue}
                let delta = simd_quatf(real:sqrt(1-square),imag:v)
                pose[bone].rotation = delta*pose[bone].rotation
            }
        }
    }
}
