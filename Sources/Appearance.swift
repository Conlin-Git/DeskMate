import SceneKit
import simd

enum Appearance {
    // Rest-space coordinates keep material boundaries attached to the animated mesh.
    static func bindCoordinates(vertices: Data) -> SCNGeometrySource {
        let values: [SIMD4<Float>] = vertices.withUnsafeBytes { raw in
            let v = raw.bindMemory(to: Float.self)
            return stride(from: 0, to: v.count, by: 8).map { i in
                SIMD4(v[i] + 0.5, v[i+1] / 1.3, v[i+2] + 0.5, 1)
            }
        }
        return SCNGeometrySource(data: values.withUnsafeBytes { Data($0) }, semantic: .color,
            vectorCount: values.count, usesFloatComponents: true, componentsPerVector: 4,
            bytesPerComponent: 4, dataOffset: 0, dataStride: 16)
    }

    static let colors: [SCNShaderModifierEntryPoint: String] = [
        .geometry: """
        #pragma varyings
        float3 bindPoint;
        #pragma body
        out.bindPoint = _geometry.color.xyz * float3(1, 1.3, 1) - float3(0.5, 0, 0.5);
        _geometry.color = float4(1.0);
        """,
        .surface: """
        #pragma body
        float3 p = in.bindPoint;
        float3 src = pow(max(_surface.diffuse.rgb, float3(0.0001)), float3(1.0/2.2));
        float lum = dot(src, float3(0.299,0.587,0.114));
        float x = abs(p.x);
        float skirt = smoothstep(0.475,0.49,p.y) * (1.0-smoothstep(0.635,0.66,p.y))
            * (1.0-smoothstep(0.145,0.16,x)) * (1.0-smoothstep(0.30,0.48,src.r));
        float sock = smoothstep(0.041,0.09,p.y) * (1.0-smoothstep(0.22,0.263,p.y))
            * smoothstep(0.35,0.55,lum);
        float torso = smoothstep(0.60,0.645,p.y) * (1.0-smoothstep(0.925,0.951,p.y));
        float sleeve = smoothstep(0.085,0.137,x) * (1.0-smoothstep(0.17,0.215,x))
            * smoothstep(0.775,0.815,p.y);
        float collar = smoothstep(0.815,0.87,p.y) * (1.0-smoothstep(0.02,0.075,x));
        float shirt = torso * max(sleeve,collar) * (1.0-smoothstep(0.16,0.245,src.r-src.b));
        float vest = torso * (1.0-smoothstep(0.089,0.122,x)) * (1.0-shirt);
        float hair = smoothstep(0.929,0.96,p.y) * (1.0-smoothstep(0.47,0.615,src.r));
        float faceDetail = smoothstep(0.96,0.99,p.y) * (1.0-smoothstep(0.34,0.55,src.r));
        float3 skin = src * float3(0.98,0.96,0.98) + float3(0.235,0.242,0.245);
        float3 result = mix(skin, src * 1.16 + float3(0.10,0.077,0.065), hair);
        result = mix(result, src * 1.12, faceDetail * (1.0-smoothstep(0.048,0.077,x))
                     * (1.0-smoothstep(1.087,1.11,p.y)));
        result = mix(result, float3(0.765,0.695,0.665) + (lum-0.435)*1.05, vest);
        float crest = step(0.026,p.x) * (1.0-smoothstep(0.07,0.08,p.x))
            * smoothstep(0.81,0.83,p.y) * (1.0-smoothstep(0.855,0.88,p.y))
            * smoothstep(0.12,0.22,src.r-src.g) * (1.0-smoothstep(0.32,0.42,lum));
        result = mix(result, src*1.2 + 0.04, vest*crest);
        result = mix(result, float3(0.90,0.905,0.925) + (lum-0.56)*0.9, shirt);
        result = mix(result, float3(0.47,0.45,0.515) + (lum-0.15)*1.17, skirt);
        result = mix(result, float3(0.91,0.91,0.93) + (lum-0.55), sock);
        float shoe = (1.0-smoothstep(0.039,0.055,p.y)) +
            (1.0-smoothstep(0.048,0.070,p.y)) * (1.0-smoothstep(0.36,0.56,lum));
        float3 leather = float3(0.32,0.202,0.155) + clamp(lum-0.22,-0.09,0.22)*0.68;
        float sole = 1.0-smoothstep(0.008,0.014,p.y);
        result = mix(result, mix(leather,leather*0.58,sole), clamp(shoe,0.0,1.0));
        _surface.diffuse.rgb = pow(clamp(result,0.0,1.0),float3(2.2));
        """
    ]
}

// The face has baked irises. Blend each eye's central surface into a head-relative
// driver, feathering to zero at the eyelids so the original eye artwork follows the gaze.
func bindEyes(vertices: Data, weights: inout Data, indices: inout Data, head: Int, driver: Int) {
    vertices.withUnsafeBytes { vRaw in weights.withUnsafeMutableBytes { wRaw in indices.withUnsafeMutableBytes { iRaw in
        let v = vRaw.bindMemory(to: Float.self), w = wRaw.bindMemory(to: Float.self)
        let ids = iRaw.bindMemory(to: UInt16.self)
        for i in 0 ..< v.count / 8 {
            let x=v[8*i], y=v[8*i+1], z=v[8*i+2]
            guard z > 0.034, z < 0.054, y > 1.036, y < 1.068 else { continue }
            let center: SIMD2<Float> = x < 0 ? SIMD2(-0.0317,1.0525) : SIMD2(0.0333,1.051)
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
