// 特效构件：全部使用自发光不透明几何，避免依赖透明混合 API

import UIKit
import RealityKit
import simd

enum Effects {

    /// 自发光材质
    static func emissive(_ c: UIColor,
                         intensity: Float = 2.2,
                         metallic: Float = 0.2,
                         roughness: Float = 0.35) -> PhysicallyBasedMaterial {
        var m = Palette.material(c, metallic: metallic, roughness: roughness)
        m.emissiveColor = .init(color: c)
        m.emissiveIntensity = intensity
        return m
    }

    /// 细光环（用于五线谱）
    static func ring(radius: Float, tube: Float, color: UIColor,
                     intensity: Float = 1.6) -> ModelEntity {
        let mesh: MeshResource
        if let m = MeshFactory.resource([
            MeshFactory.torus(R: radius, r: tube, segU: 96, segV: 8)
        ]) {
            mesh = m
        } else {
            mesh = MeshResource.generateCylinder(height: tube, radius: radius)
        }
        let e = ModelEntity(mesh: mesh, materials: [emissive(color, intensity: intensity)])
        e.name = "fxRing"
        return e
    }

    /// 星尘粒子
    static func spark(color: UIColor, size: Float = 0.012) -> ModelEntity {
        let e = ModelEntity(
            mesh: .generateSphere(radius: size),
            materials: [emissive(color, intensity: 3.0, metallic: 0.0, roughness: 0.2)]
        )
        e.name = "fxSpark"
        return e
    }

    /// 光束（细长发光杆）
    static func ray(length: Float, radius: Float, color: UIColor) -> ModelEntity {
        let e = ModelEntity(
            mesh: .generateCylinder(height: length, radius: radius),
            materials: [emissive(color, intensity: 2.6, metallic: 0.0, roughness: 0.25)]
        )
        e.name = "fxRay"
        return e
    }
}
