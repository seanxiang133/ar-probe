// 数据模型 + 卡通风格程序化几何

import UIKit
import RealityKit
import simd

// MARK: - 数据

struct PlacedObject: Codable {
    var id: String            // ARAnchor.identifier 的 uuidString
    var kind: String          // "gramophone" | "record" | "musicbox"
    var x: Float
    var y: Float
    var z: Float
    var melodyIndex: Int
}

/// 玩家已收集的一张唱片
struct OwnedRecord: Codable {
    var id: String
    var melody: Int
}

struct SceneSpec: Codable {
    var objects: [PlacedObject]
    var collected: [OwnedRecord]?
    var playingID: String?
}

// MARK: - 配色

enum Palette {
    static let cream      = UIColor(red: 0.99, green: 0.96, blue: 0.90, alpha: 1)
    static let gold       = UIColor(red: 1.00, green: 0.84, blue: 0.46, alpha: 1)
    static let roseGold   = UIColor(red: 0.96, green: 0.72, blue: 0.55, alpha: 1)
    static let navy       = UIColor(red: 0.22, green: 0.25, blue: 0.40, alpha: 1)
    static let charcoal   = UIColor(red: 0.24, green: 0.24, blue: 0.28, alpha: 1)
    static let lavender   = UIColor(red: 0.78, green: 0.72, blue: 0.99, alpha: 1)
    static let skyBlue    = UIColor(red: 0.58, green: 0.72, blue: 0.99, alpha: 1)
    static let mint       = UIColor(red: 0.66, green: 0.93, blue: 0.83, alpha: 1)
    static let pink       = UIColor(red: 0.99, green: 0.76, blue: 0.80, alpha: 1)
    static let teal       = UIColor(red: 0.35, green: 0.85, blue: 0.82, alpha: 1)
    static let ruby       = UIColor(red: 0.98, green: 0.46, blue: 0.45, alpha: 1)
    static let amber      = UIColor(red: 1.00, green: 0.72, blue: 0.28, alpha: 1)
    static let violet     = UIColor(red: 0.66, green: 0.50, blue: 0.96, alpha: 1)

    static let recordColors: [UIColor] = [ruby, skyBlue, violet]

    static func base(_ c: UIColor) -> SimpleMaterial {
        SimpleMaterial(color: c, isMetallic: false)
    }
    static func metal(_ c: UIColor) -> SimpleMaterial {
        SimpleMaterial(color: c, isMetallic: true)
    }
}

// MARK: - 构建器

enum SceneBuilder {

    private static func box(_ w: Float, _ h: Float, _ d: Float, _ r: Float,
                            _ m: Material) -> ModelEntity {
        let e = ModelEntity(
            mesh: .generateBox(width: w, height: h, depth: d, cornerRadius: r),
            materials: [m]
        )
        return e
    }

    private static func cyl(_ h: Float, _ r: Float, _ m: Material) -> ModelEntity {
        ModelEntity(mesh: .generateCylinder(height: h, radius: r), materials: [m])
    }

    private static func ball(_ r: Float, _ m: Material) -> ModelEntity {
        ModelEntity(mesh: .generateSphere(radius: r), materials: [m])
    }

    // MARK: 留声机

    /// 返回整台留声机。子节点命名：
    ///  "turntable" —— 唱盘（会转）
    ///  "gramophoneHorn" —— 喇叭组（播放时发光）
    ///  "gramophoneRing" —— 地面光环（播放时脉动）
    static func makeGramophone() -> Entity {
        let root = Entity()
        root.name = "gramophoneRoot"

        // 底座
        let base = box(0.30, 0.12, 0.24, 0.045, Palette.metal(Palette.cream))
        base.position = SIMD3<Float>(0, 0.07, 0)
        root.addChild(base)

        // 金色腰线
        let belt = box(0.305, 0.018, 0.245, 0.045, Palette.metal(Palette.gold))
        belt.position = SIMD3<Float>(0, 0.125, 0)
        root.addChild(belt)

        // 四个小脚
        for (sx, sz) in [(-1, -1), (1, -1), (-1, 1), (1, 1)] as [(Float, Float)] {
            let foot = ball(0.021, Palette.metal(Palette.roseGold))
            foot.position = SIMD3<Float>(sx * 0.11, 0.021, sz * 0.085)
            root.addChild(foot)
        }

        // 唱盘
        let disc = cyl(0.014, 0.105, Palette.base(Palette.charcoal))
        disc.position = SIMD3<Float>(0, 0.141, 0)
        disc.name = "turntable"
        root.addChild(disc)

        // 唱盘中心标签
        let label = cyl(0.016, 0.032, Palette.metal(Palette.gold))
        label.position = SIMD3<Float>(0, 0.148, 0)
        root.addChild(label)

        // 立柱
        let post = cyl(0.22, 0.017, Palette.metal(Palette.gold))
        post.position = SIMD3<Float>(0.105, 0.24, 0)
        root.addChild(post)

        // 喇叭组（锥体 + 口环 + 宝石）
        let horn = Entity()
        horn.name = "gramophoneHorn"
        horn.position = SIMD3<Float>(0.105, 0.36, 0)
        horn.orientation = simd_quatf(angle: -1.15, axis: SIMD3<Float>(0, 0, 1))

        let coneMat = Palette.metal(Palette.skyBlue)
        let cone = ModelEntity(
            mesh: .generateCone(height: 0.24, radius: 0.13),
            materials: [coneMat]
        )
        cone.name = "hornCone"
        cone.position = SIMD3<Float>(0, 0.12, 0)
        horn.addChild(cone)

        let lip = cyl(0.012, 0.132, Palette.metal(Palette.gold))
        lip.position = SIMD3<Float>(0, 0.0, 0)
        horn.addChild(lip)

        let gem = ball(0.026, Palette.metal(Palette.violet))
        gem.position = SIMD3<Float>(0.0, 0.12, 0.125)
        horn.addChild(gem)

        root.addChild(horn)

        // 摇柄
        let crank = cyl(0.06, 0.008, Palette.metal(Palette.gold))
        crank.position = SIMD3<Float>(-0.16, 0.09, 0)
        crank.orientation = simd_quatf(angle: .pi * 0.5, axis: SIMD3<Float>(0, 0, 1))
        root.addChild(crank)

        let knob = ball(0.016, Palette.metal(Palette.roseGold))
        knob.position = SIMD3<Float>(-0.19, 0.09, 0)
        root.addChild(knob)

        // 地面光环
        let ring = cyl(0.003, 0.23, Palette.metal(Palette.teal))
        ring.position = SIMD3<Float>(0, 0.002, 0)
        ring.name = "gramophoneRing"
        root.addChild(ring)

        // 正面宝石装饰
        let frontGem = ball(0.028, Palette.metal(Palette.teal))
        frontGem.scale = SIMD3<Float>(1.0, 1.25, 0.55)
        frontGem.position = SIMD3<Float>(0, 0.075, 0.125)
        root.addChild(frontGem)

        return root
    }

    // MARK: 唱片

    static func makeRecord(melodyIndex: Int, floating: Bool = true) -> Entity {
        let root = Entity()
        root.name = "recordRoot"

        let color = Palette.recordColors[melodyIndex % Palette.recordColors.count]

        let body = cyl(0.012, 0.095, Palette.metal(color))
        root.addChild(body)

        let label = cyl(0.014, 0.033, Palette.metal(Palette.cream))
        root.addChild(label)

        let hole = cyl(0.016, 0.009, Palette.base(Palette.charcoal))
        root.addChild(hole)

        let glow = cyl(0.002, 0.15, Palette.base(color.withAlphaComponent(0.35)))
        glow.position = SIMD3<Float>(0, -0.008, 0)
        root.addChild(glow)

        if floating {
            root.position = SIMD3<Float>(0, 0.09, 0)
        }
        return root
    }

    // MARK: 八音盒

    static func makeMusicBox() -> Entity {
        let root = Entity()
        root.name = "musicBoxRoot"

        let body = box(0.15, 0.10, 0.13, 0.022, Palette.metal(Palette.lavender))
        body.position = SIMD3<Float>(0, 0.05, 0)
        root.addChild(body)

        let rim = box(0.156, 0.014, 0.136, 0.022, Palette.metal(Palette.gold))
        rim.position = SIMD3<Float>(0, 0.104, 0)
        root.addChild(rim)

        // 开着的盖子（铰链在后侧）
        let lid = box(0.15, 0.012, 0.13, 0.02, Palette.metal(Palette.lavender))
        lid.position = SIMD3<Float>(0, 0.012, -0.065)
        lid.orientation = simd_quatf(angle: -0.62, axis: SIMD3<Float>(1, 0, 0))
        root.addChild(lid)

        let lidRim = box(0.156, 0.014, 0.136, 0.02, Palette.metal(Palette.gold))
        lidRim.position = SIMD3<Float>(0, -0.001, -0.002)
        lid.addChild(lidRim)

        // 内部滚筒
        let roller = cyl(0.085, 0.022, Palette.metal(Palette.roseGold))
        roller.position = SIMD3<Float>(0, 0.072, 0)
        roller.orientation = simd_quatf(angle: .pi * 0.5, axis: SIMD3<Float>(0, 0, 1))
        root.addChild(roller)

        // 摇柄
        let crank = cyl(0.045, 0.006, Palette.metal(Palette.gold))
        crank.position = SIMD3<Float>(0.095, 0.06, 0)
        crank.orientation = simd_quatf(angle: .pi * 0.5, axis: SIMD3<Float>(0, 0, 1))
        root.addChild(crank)

        let knob = ball(0.013, Palette.metal(Palette.roseGold))
        knob.position = SIMD3<Float>(0.12, 0.06, 0)
        root.addChild(knob)

        // 正面宝石
        let gem = ball(0.026, Palette.metal(Palette.ruby))
        gem.scale = SIMD3<Float>(1.0, 1.3, 0.5)
        gem.position = SIMD3<Float>(0, 0.055, 0.068)
        root.addChild(gem)

        // 光环
        let ring = cyl(0.002, 0.17, Palette.base(Palette.amber.withAlphaComponent(0.35)))
        ring.position = SIMD3<Float>(0, 0.001, 0)
        root.addChild(ring)

        return root
    }

    // MARK: 音符（飘动特效）

    static func makeNote(color: UIColor) -> Entity {
        let root = Entity()
        root.name = "noteRoot"

        let mat = Palette.metal(color)

        let head = ball(0.016, mat)
        head.scale = SIMD3<Float>(1.25, 0.9, 1.0)
        root.addChild(head)

        let stem = cyl(0.075, 0.0045, mat)
        stem.position = SIMD3<Float>(0.019, 0.037, 0)
        root.addChild(stem)

        let flag = box(0.026, 0.012, 0.006, 0.003, mat)
        flag.position = SIMD3<Float>(0.032, 0.072, 0)
        root.addChild(flag)

        return root
    }

    // MARK: 按存档类型生成

    static func make(for spec: PlacedObject) -> Entity {
        switch spec.kind {
        case "gramophone": return makeGramophone()
        case "musicbox":   return makeMusicBox()
        default:           return makeRecord(melodyIndex: spec.melodyIndex)
        }
    }
}
