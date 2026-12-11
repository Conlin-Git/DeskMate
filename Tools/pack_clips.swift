import Foundation

// Usage: pack_clips RESOURCES DIRECTORY...
// Replaces every raw .clip in each directory with a packed .mclip and checks the round trip.
struct Rig: Decodable { struct Bone: Decodable { let name: String }; let bones: [Bone] }
@main enum PackClips { static func main() {
do {
    let args = CommandLine.arguments
    guard args.count >= 3 else { throw ClipCodec.Failure.corrupt }
    let resources = URL(fileURLWithPath:args[1])
    let bones = try JSONDecoder().decode(Rig.self,from:Data(contentsOf:resources.appendingPathComponent("pet.json"))).bones.count
    var before = 0, after = 0, count = 0
    var worstRotation: Float = 0
    for folder in args.dropFirst(2).map({ URL(fileURLWithPath:$0) }) {
        let files = try FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil)
        for url in files where url.pathExtension == "clip" {
            let raw = try ClipCodec.load(url,bones:bones)
            let packed = try ClipCodec.encode(raw,bones:bones)
            let decoded = try ClipCodec.decode(packed,bones:bones)
            guard decoded.count == raw.count else { throw ClipCodec.Failure.corrupt }
            for i in raw.indices {
                let channel = i % 10
                let error = abs(decoded[i]-raw[i])
                if (3..<7).contains(channel) { worstRotation = max(worstRotation,error) }
                else if error > 1e-6 { throw ClipCodec.Failure.corrupt }
            }
            let target = url.deletingPathExtension().appendingPathExtension(ClipCodec.packedExtension)
            try packed.write(to:target,options:.atomic)
            try FileManager.default.removeItem(at:url)
            before += raw.count*4; after += packed.count; count += 1
        }
    }
    guard worstRotation < 1e-4 else { throw ClipCodec.Failure.corrupt }
    let mb = { (n: Int) in String(format:"%.1f MB",Double(n)/1_048_576) }
    print("压缩 \(count) 个动作：\(mb(before)) → \(mb(after))，旋转最大误差 \(worstRotation)")
} catch {
    fputs("动作压缩失败：\(error)\n",stderr)
    exit(1)
}
} }
