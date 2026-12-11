import Foundation

/// Compact motion clips. A raw clip stores ten float32 values per bone and frame
/// (position, rotation, scale). Most channels never change, and rotations need
/// far less than float32 precision, so the packed file keeps constant channels
/// once, quantizes animated rotations to int16 deltas and compresses the result.
enum ClipCodec {
    static let packedExtension = "mclip"
    private static let magic = Array("MCZ1".utf8)
    private static let tolerance: Float = 1e-6
    private static let rotationScale: Float = 32767

    enum Failure: Error { case corrupt }

    static func encode(_ values: [Float], bones: Int) throws -> Data {
        let stride = bones*10
        guard bones > 0, values.count >= stride, values.count % stride == 0 else { throw Failure.corrupt }
        let frames = values.count/stride
        func value(_ frame: Int, _ bone: Int, _ channel: Int) -> Float { values[frame*stride+bone*10+channel] }
        func animated(_ bone: Int, _ channels: Range<Int>) -> Bool {
            for frame in 1..<frames {
                for c in channels where abs(value(frame,bone,c)-value(0,bone,c)) > tolerance { return true }
            }
            return false
        }
        var body = Data()
        func append<T>(_ x: T) { withUnsafeBytes(of:x) { body.append(contentsOf:$0) } }
        append(UInt32(bones)); append(UInt32(frames))
        let groups = [0..<3, 3..<7, 7..<10]
        let masks: [UInt8] = (0..<bones).map { bone in
            groups.enumerated().reduce(0) { mask, group in animated(bone,group.element) ? mask | (1 << group.offset) : mask }
        }
        body.append(contentsOf:masks)
        for bone in 0..<bones {
            for (g,group) in groups.enumerated() where masks[bone] & (1 << g) == 0 {
                for c in group { append(value(0,bone,c).bitPattern.littleEndian) }
            }
        }
        for bone in 0..<bones {
            for (g,group) in groups.enumerated() where masks[bone] & (1 << g) != 0 {
                for c in group {
                    if g == 1 {
                        var previous: Int16 = 0
                        for frame in 0..<frames {
                            let q = Int16(max(-rotationScale,min(rotationScale,(value(frame,bone,c)*rotationScale).rounded())))
                            append((q &- previous).littleEndian)
                            previous = q
                        }
                    } else {
                        for frame in 0..<frames { append(value(frame,bone,c).bitPattern.littleEndian) }
                    }
                }
            }
        }
        let packed = try (body as NSData).compressed(using:.lzfse) as Data
        return Data(magic) + packed
    }

    static func decode(_ file: Data, bones expected: Int) throws -> [Float] {
        guard file.count > magic.count, Array(file.prefix(magic.count)) == magic else { throw Failure.corrupt }
        let body = try (file.dropFirst(magic.count) as NSData).decompressed(using:.lzfse) as Data
        return try body.withUnsafeBytes { raw -> [Float] in
            var offset = 0
            func read<T: FixedWidthInteger>(_: T.Type) throws -> T {
                guard offset+MemoryLayout<T>.size <= raw.count else { throw Failure.corrupt }
                let x = raw.loadUnaligned(fromByteOffset:offset,as:T.self)
                offset += MemoryLayout<T>.size
                return T(littleEndian:x)
            }
            func float() throws -> Float { Float(bitPattern:try read(UInt32.self)) }
            let bones = Int(try read(UInt32.self)), frames = Int(try read(UInt32.self))
            guard bones == expected, frames >= 2, raw.count-offset >= bones else { throw Failure.corrupt }
            let masks = (0..<bones).map { raw[offset+$0] }
            offset += bones
            let stride = bones*10
            var out = [Float](repeating:0,count:frames*stride)
            let groups = [0..<3, 3..<7, 7..<10]
            for bone in 0..<bones {
                for (g,group) in groups.enumerated() where masks[bone] & (1 << g) == 0 {
                    for c in group {
                        let v = try float()
                        for frame in 0..<frames { out[frame*stride+bone*10+c] = v }
                    }
                }
            }
            for bone in 0..<bones {
                for (g,group) in groups.enumerated() where masks[bone] & (1 << g) != 0 {
                    for c in group {
                        if g == 1 {
                            var q: Int16 = 0
                            for frame in 0..<frames {
                                q = q &+ (try read(Int16.self))
                                out[frame*stride+bone*10+c] = Float(q)/rotationScale
                            }
                        } else {
                            for frame in 0..<frames { out[frame*stride+bone*10+c] = try float() }
                        }
                    }
                }
            }
            guard offset == raw.count else { throw Failure.corrupt }
            return out
        }
    }

    /// Reads a packed clip, or a raw float32 clip from an older build.
    static func load(_ url: URL, bones: Int) throws -> [Float] {
        let data = try Data(contentsOf:url,options:.mappedIfSafe)
        if url.pathExtension == packedExtension { return try decode(data,bones:bones) }
        let stride = bones*10*MemoryLayout<Float>.stride
        guard data.count >= stride*2, data.count % stride == 0 else { throw Failure.corrupt }
        return data.withUnsafeBytes { Array($0.bindMemory(to:Float.self)) }
    }
}
