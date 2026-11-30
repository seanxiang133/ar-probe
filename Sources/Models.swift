// 数据模型 + 程序化几何（车削体 / 环面 / PBR 材质）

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
    static let gold       = UIColor(red: 1.00, green: 0.82, blue: 0.40, alpha: 1)
    static let roseGold   = UIColor(red: 0.96, green: 0.68, blue: 0.50, alpha: 1)
    static let navy       = UIColor(red: 0.22, green: 0.25, blue: 0.40, alpha: 1)
    static let charcoal   = UIColor(red: 0.22, green: 0.22, blue: 0.26, alpha: 1)
    static let lavender   = UIColor(red: 0.78, green: 0.72, blue: 0.99, alpha: 1)
    static let skyBlue    = UIColor(red: 0.55, green: 0.70, blue: 0.99, alpha: 1)
    static let mint       = UIColor(red: 0.66, green: 0.93, blue: 0.83, alpha: 1)
    static let pink       = UIColor(red: 0.99, green: 0.76, blue: 0.80, alpha: 1)
    static let teal       = UIColor(red: 0.35, green: 0.85, blue: 0.82, alpha: 1)
    static let ruby       = UIColor(red: 0.98, green: 0.42, blue: 0.42, alpha: 1)
    static let amber      = UIColor(red: 1.00, green: 0.72, blue: 0.28, alpha: 1)
    static let violet     = UIColor(red: 0.66, green: 0.50, blue: 0.96, alpha: 1)

    static let recordColors: [UIColor] = [ruby, skyBlue, violet]

    /// 卡通质感：高光强、金属度克制、粗糙度低
    static func material(_ c: UIColor,
                         metallic: Float = 0.15,
                         roughness: Float = 0.32,
                         emissive: UIColor? = nil) -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: c)
        m.metallic = .init(floatLiteral: metallic)
        m.roughness = .init(floatLiteral: roughness)
        m.clearcoat = .init(floatLiteral: 0.55)
        m.clearcoatRoughness = .init(floatLiteral: 0.25)
        if let e = emissive {
            m.emissiveColor = .init(color: e)
            m.emissiveIntensity = 1.4
        }
        return m
    }

    static func metal(_ c: UIColor) -> PhysicallyBasedMaterial {
        material(c, metallic: 0.85, roughness: 0.22)
    }

    static func gloss(_ c: UIColor) -> PhysicallyBasedMaterial {
        material(c, metallic: 0.0, roughness: 0.25)
    }
}

// MARK: - 自定义网格

enum MeshFactory {

    /// 车削体：把 (半径, 高度) 轮廓绕 Y 轴旋转
    static func lathe(profile: [SIMD2<Float>], segments: Int = 64) -> MeshDescriptor? {
        guard profile.count >= 2, segments >= 3 else { return nil }

        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [UInt32] = []

        let n = profile.count

        // 每个轮廓点的 2D 法线（在 r-y 平面内）
        var norm2D: [SIMD2<Float>] = []
        for k in 0..<n {
            let a = profile[max(0, k - 1)]
            let b = profile[min(n - 1, k + 1)]
            let t = b - a
            var nv = SIMD2<Float>(t.y, -t.x)
            let len = simd_length(nv)
            nv = len > 1e-6 ? nv / len : SIMD2<Float>(1, 0)
            norm2D.append(nv)
        }

        for i in 0..<segments {
            let ang = Float(i) / Float(segments) * 2 * .pi
            let ca = cos(ang), sa = sin(ang)
            for k in 0..<n {
                let p = profile[k]
                positions.append(SIMD3<Float>(p.x * ca, p.y, p.x * sa))
                let nv = norm2D[k]
                normals.append(simd_normalize(SIMD3<Float>(nv.x * ca, nv.y, nv.x * sa)))
            }
        }

        for i in 0..<segments {
            let j = (i + 1) % segments
            for k in 0..<(n - 1) {
                let a = UInt32(i * n + k)
                let b = UInt32(i * n + k + 1)
                let c = UInt32(j * n + k)
                let d = UInt32(j * n + k + 1)
                indices.append(contentsOf: [a, c, d, a, d, b])
            }
        }

        var desc = MeshDescriptor(name: "lathe")
        desc.positions = MeshBuffers.Positions(positions)
        desc.normals = MeshBuffers.Normals(normals)
        desc.primitives = .triangles(indices)
        return desc
    }

    /// 环面（轴为 Y）
    static func torus(R: Float, r: Float, segU: Int = 56, segV: Int = 16) -> MeshDescriptor? {
        guard segU >= 3, segV >= 3, R > r, r > 0 else { return nil }

        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [UInt32] = []

        for i in 0..<segU {
            let u = Float(i) / Float(segU) * 2 * .pi
            let cu = cos(u), su = sin(u)
            for j in 0..<segV {
                let v = Float(j) / Float(segV) * 2 * .pi
                let cv = cos(v), sv = sin(v)
                positions.append(SIMD3<Float>((R + r * cv) * cu, r * sv, (R + r * cv) * su))
                normals.append(simd_normalize(SIMD3<Float>(cv * cu, sv, cv * su)))
            }
        }
        for i in 0..<segU {
            let i2 = (i + 1) % segU
            for j in 0..<segV {
                let j2 = (j + 1) % segV
                let a = UInt32(i * segV + j)
                let b = UInt32(i2 * segV + j)
                let c = UInt32(i2 * segV + j2)
                let d = UInt32(i * segV + j2)
                indices.append(contentsOf: [a, b, c, a, c, d])
            }
        }

        var desc = MeshDescriptor(name: "torus")
        desc.positions = MeshBuffers.Positions(positions)
        desc.normals = MeshBuffers.Normals(normals)
        desc.primitives = .triangles(indices)
        return desc
    }

    static func resource(_ descriptors: [MeshDescriptor?]) -> MeshResource? {
        let list = descriptors.compactMap { $0 }
        guard !list.isEmpty else { return nil }
        return try? MeshResource.generate(from: list)
    }
}

// MARK: - 构建器

enum SceneBuilder {

    private static func box(_ w: Float, _ h: Float, _ d: Float, _ r: Float,
                            _ m: Material) -> ModelEntity {
        ModelEntity(
            mesh: .generateBox(width: w, height: h, depth: d, cornerRadius: r),
            materials: [m]
        )
    }

    private static func cyl(_ h: Float, _ r: Float, _ m: Material) -> ModelEntity {
        ModelEntity(mesh: .generateCylinder(height: h, radius: r), materials: [m])
    }

    private static func ball(_ r: Float, _ m: Material) -> ModelEntity {
        ModelEntity(mesh: .generateSphere(radius: r), materials: [m])
    }

    private static func torusEntity(R: Float, r: Float, _ m: Material,
                                    segU: Int = 56) -> ModelEntity? {
        guard let mesh = MeshFactory.resource([MeshFactory.torus(R: R, r: r, segU: segU)]) else {
            return nil
        }
        return ModelEntity(mesh: mesh, materials: [m])
    }

    // MARK: 资源加载（Blender 导出的 usdz 优先，失败回退程序化几何）

    private static func loadAsset(_ name: String) -> Entity? {
        guard Bundle.main.url(forResource: name, withExtension: "usdz") != nil else { return nil }
        return try? Entity.load(named: name)
    }

    static func makeGramophone() -> Entity {
        if let e = loadAsset("gramophone") {
            e.name = "gramophoneRoot"
            return e
        }
        return makeGramophoneProcedural()
    }

    static func makeMusicBox() -> Entity {
        if let e = loadAsset("musicbox") {
            e.name = "musicBoxRoot"
            return e
        }
        return makeMusicBoxProcedural()
    }

    // MARK: 留声机（程序化回退版）

    static func makeGramophoneProcedural() -> Entity {
        let root = Entity()
        root.name = "gramophoneRoot"

        // 底座
        let base = box(0.28, 0.13, 0.22, 0.055, Palette.material(Palette.cream, metallic: 0.05, roughness: 0.35))
        base.position = SIMD3<Float>(0, 0.075, 0)
        root.addChild(base)

        // 金色腰线
        let belt = box(0.286, 0.014, 0.226, 0.055, Palette.metal(Palette.gold))
        belt.position = SIMD3<Float>(0, 0.134, 0)
        root.addChild(belt)

        // 底座装饰环
        if let ring = torusEntity(R: 0.146, r: 0.007, Palette.metal(Palette.gold)) {
            ring.position = SIMD3<Float>(0, 0.145, 0)
            root.addChild(ring)
        }

        // 四颗小脚
        for (sx, sz) in [(-1, -1), (1, -1), (-1, 1), (1, 1)] as [(Float, Float)] {
            let foot = ball(0.020, Palette.metal(Palette.roseGold))
            foot.position = SIMD3<Float>(sx * 0.10, 0.020, sz * 0.078)
            root.addChild(foot)
        }

        // 唱盘
        let disc = cyl(0.014, 0.098, Palette.gloss(Palette.charcoal))
        disc.position = SIMD3<Float>(0, 0.152, 0)
        disc.name = "turntable"
        root.addChild(disc)

        let label = cyl(0.016, 0.030, Palette.metal(Palette.gold))
        label.position = SIMD3<Float>(0, 0.159, 0)
        root.addChild(label)

        // 立柱 + 柱头环
        let post = cyl(0.20, 0.016, Palette.metal(Palette.gold))
        post.position = SIMD3<Float>(0.10, 0.245, 0)
        root.addChild(post)

        if let cap = torusEntity(R: 0.023, r: 0.006, Palette.metal(Palette.gold), segU: 40) {
            cap.position = SIMD3<Float>(0.10, 0.340, 0)
            root.addChild(cap)
        }

        // 喇叭：车削体（外壁下行 → 卷边 → 内壁上行）
        let horn = Entity()
        horn.name = "gramophoneHorn"
        horn.position = SIMD3<Float>(0.10, 0.335, 0)
        horn.orientation = simd_quatf(angle: 2.29, axis: SIMD3<Float>(0, 0, 1))

        let profile: [SIMD2<Float>] = [
            .init(0.020,  0.000), .init(0.038, -0.030), .init(0.060, -0.070),
            .init(0.086, -0.120), .init(0.112, -0.172), .init(0.132, -0.218),
            .init(0.142, -0.252), .init(0.136, -0.263),
            .init(0.121, -0.256), .init(0.106, -0.212), .init(0.086, -0.166),
            .init(0.062, -0.116), .init(0.040, -0.066), .init(0.020, -0.028)
        ]

        if let hornMesh = MeshFactory.resource([MeshFactory.lathe(profile: profile, segments: 72)]) {
            let cone = ModelEntity(mesh: hornMesh, materials: [Palette.metal(Palette.skyBlue)])
            cone.name = "hornCone"
            horn.addChild(cone)
        }

        // 口沿卷边金环
        if let lip = torusEntity(R: 0.139, r: 0.008, Palette.metal(Palette.gold), segU: 72) {
            lip.position = SIMD3<Float>(0, -0.256, 0)
            horn.addChild(lip)
        }

        root.addChild(horn)

        // 摇柄
        let crank = cyl(0.06, 0.008, Palette.metal(Palette.gold))
        crank.position = SIMD3<Float>(-0.15, 0.10, 0)
        crank.orientation = simd_quatf(angle: .pi * 0.5, axis: SIMD3<Float>(0, 0, 1))
        root.addChild(crank)

        let knob = ball(0.015, Palette.metal(Palette.roseGold))
        knob.position = SIMD3<Float>(-0.18, 0.10, 0)
        root.addChild(knob)

        // 地面光环
        let ring = cyl(0.003, 0.155, Palette.material(Palette.teal.withAlphaComponent(0.55), metallic: 0, roughness: 0.5))
        ring.position = SIMD3<Float>(0, 0.002, 0)
        ring.name = "gramophoneRing"
        root.addChild(ring)

        // 正面宝石（双锥切面）
        let gem = ModelEntity(
            mesh: .generateSphere(radius: 0.026),
            materials: [Palette.metal(Palette.teal)]
        )
        gem.scale = SIMD3<Float>(1.0, 1.2, 0.45)
        gem.position = SIMD3<Float>(0, 0.082, 0.114)
        root.addChild(gem)

        return root
    }

    // MARK: 唱片

    /// 递归替换实体上的材质（用于给唱片换颜色）
    private static func tint(_ e: Entity, _ m: Material) {
        if var model = e.components[ModelComponent.self] {
            model.materials = model.materials.map { _ in m }
            e.components[ModelComponent.self] = model
        }
        for c in e.children { tint(c, m) }
    }

    static func makeRecord(melodyIndex: Int, floating: Bool = true) -> Entity {
        // 优先用 HD 唱片模型（已从留声机中分离），按曲目染色
        if let hd = loadAsset("record") {
            let color = Palette.recordColors[melodyIndex % Palette.recordColors.count]
            tint(hd, Palette.material(color, metallic: 0.45, roughness: 0.16))
            if floating {
                hd.position = SIMD3<Float>(0, 0.09, 0)
            }
            return hd
        }

        let root = Entity()
        root.name = "recordRoot"

        let color = Palette.recordColors[melodyIndex % Palette.recordColors.count]

        let body = cyl(0.012, 0.095, Palette.material(color, metallic: 0.55, roughness: 0.18))
        root.addChild(body)

        let label = cyl(0.014, 0.033, Palette.material(Palette.cream, metallic: 0.1, roughness: 0.4))
        label.position = SIMD3<Float>(0, 0.002, 0)
        root.addChild(label)

        let hole = cyl(0.016, 0.009, Palette.gloss(Palette.charcoal))
        hole.position = SIMD3<Float>(0, 0.003, 0)
        root.addChild(hole)

        let glow = cyl(0.002, 0.108, Palette.material(color.withAlphaComponent(0.30), metallic: 0, roughness: 0.6))
        glow.position = SIMD3<Float>(0, -0.020, 0)
        root.addChild(glow)

        if floating {
            root.position = SIMD3<Float>(0, 0.09, 0)
        }
        return root
    }

    // MARK: 八音盒

    static func makeMusicBoxProcedural() -> Entity {
        let root = Entity()
        root.name = "musicBoxRoot"

        let body = box(0.15, 0.10, 0.13, 0.022, Palette.material(Palette.lavender, metallic: 0.08, roughness: 0.3))
        body.position = SIMD3<Float>(0, 0.05, 0)
        root.addChild(body)

        // 箱口四条金边
        func rimBar(_ w: Float, _ d: Float, _ x: Float, _ z: Float) {
            let b = box(w, 0.014, d, 0.004, Palette.metal(Palette.gold))
            b.position = SIMD3<Float>(x, 0.101, z)
            root.addChild(b)
        }
        rimBar(0.156, 0.012, 0, 0.068)
        rimBar(0.156, 0.012, 0, -0.068)
        rimBar(0.012, 0.136, 0.072, 0)
        rimBar(0.012, 0.136, -0.072, 0)

        // 箱体装饰环
        if let band = torusEntity(R: 0.078, r: 0.006, Palette.metal(Palette.gold), segU: 48) {
            band.scale = SIMD3<Float>(1.0, 1.0, 0.9)
            band.position = SIMD3<Float>(0, 0.032, 0)
            root.addChild(band)
        }

        // 盖子：绕后侧铰链翻开
        let hinge = Entity()
        hinge.position = SIMD3<Float>(0, 0.108, -0.066)
        hinge.orientation = simd_quatf(angle: -1.15, axis: SIMD3<Float>(1, 0, 0))

        let lidPanel = box(0.15, 0.012, 0.13, 0.02, Palette.material(Palette.lavender, metallic: 0.08, roughness: 0.3))
        lidPanel.position = SIMD3<Float>(0, 0.006, 0.066)
        hinge.addChild(lidPanel)

        let lidInlay = box(0.10, 0.004, 0.085, 0.004, Palette.metal(Palette.gold))
        lidInlay.position = SIMD3<Float>(0, 0.008, 0)
        lidPanel.addChild(lidInlay)

        root.addChild(hinge)

        // 内部滚筒
        let roller = cyl(0.085, 0.020, Palette.metal(Palette.roseGold))
        roller.position = SIMD3<Float>(0, 0.070, 0)
        roller.orientation = simd_quatf(angle: .pi * 0.5, axis: SIMD3<Float>(0, 0, 1))
        root.addChild(roller)

        // 摇柄
        let crank = cyl(0.045, 0.006, Palette.metal(Palette.gold))
        crank.position = SIMD3<Float>(0.093, 0.055, 0)
        crank.orientation = simd_quatf(angle: .pi * 0.5, axis: SIMD3<Float>(0, 0, 1))
        root.addChild(crank)

        let knob = ball(0.012, Palette.metal(Palette.roseGold))
        knob.position = SIMD3<Float>(0.117, 0.055, 0)
        root.addChild(knob)

        // 正面宝石
        let gem = ModelEntity(
            mesh: .generateSphere(radius: 0.022),
            materials: [Palette.metal(Palette.ruby)]
        )
        gem.scale = SIMD3<Float>(1.0, 1.2, 0.4)
        gem.position = SIMD3<Float>(0, 0.052, 0.066)
        root.addChild(gem)

        // 光环
        let ring = cyl(0.002, 0.135, Palette.material(Palette.amber.withAlphaComponent(0.25), metallic: 0, roughness: 0.6))
        ring.position = SIMD3<Float>(0, 0.001, 0)
        root.addChild(ring)

        return root
    }

    // MARK: 音符

    static func makeNote(color: UIColor) -> Entity {
        let root = Entity()
        root.name = "noteRoot"

        let mat = Palette.material(color, metallic: 0.3, roughness: 0.3, emissive: color)

        let head = ModelEntity(mesh: .generateSphere(radius: 0.016), materials: [mat])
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
