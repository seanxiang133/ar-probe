// ============================================================
// AR 办公室小游戏 · M1b「玩法1：唱片与留声机」
//
// 玩法：
//   布置阶段（一次性）
//     · 点「留声机」→ 点桌面  → 放一台留声机
//     · 点「唱片」  → 点桌面  → 放一张唱片（可放多张，颜色/曲子各不同）
//   游玩阶段（默认）
//     · 点唱片      → 拾取，唱片浮在屏幕前
//     · 走近留声机点它 → 放上去并播放对应音乐
//   「保存」「清空」照旧
// ============================================================

import SwiftUI
import UIKit
import ARKit
import RealityKit
import simd

// MARK: - App 入口

@main
struct GameApp: App {
    var body: some SwiftUI.Scene {
        WindowGroup {
            GameHost()
                .ignoresSafeArea()
        }
    }
}

struct GameHost: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> GameViewController {
        GameViewController()
    }
    func updateUIViewController(_ vc: GameViewController, context: Context) {}
}

// MARK: - 程序化音乐

final class MusicSynth {

    static let shared = MusicSynth()
    private var cache: [Int: URL] = [:]

    private let melodies: [[(Double, Double)]] = [
        [(261.63, 0.45), (329.63, 0.45), (392.00, 0.45), (523.25, 0.90),
         (392.00, 0.45), (329.63, 0.45), (261.63, 0.90)],
        [(523.25, 0.22), (587.33, 0.22), (659.25, 0.22), (783.99, 0.44),
         (659.25, 0.22), (587.33, 0.22), (523.25, 0.44)],
        [(196.00, 0.55), (233.08, 0.55), (261.63, 0.55), (311.13, 0.55),
         (261.63, 1.10)]
    ]

    func wavURL(for index: Int) throws -> URL {
        if let cached = cache[index] { return cached }

        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = docs.appendingPathComponent("melody\(index).wav")
        if FileManager.default.fileExists(atPath: url.path) {
            cache[index] = url
            return url
        }

        let melody = melodies[index % melodies.count]
        let sampleRate = 44_100
        var samples: [Float] = []

        for (freq, dur) in melody {
            let count = Int(Double(sampleRate) * dur)
            let attack = Double(sampleRate) * 0.012
            let release = Double(sampleRate) * 0.10
            for i in 0..<count {
                let t = Double(i) / Double(sampleRate)
                var v = sin(2 * .pi * freq * t)
                v += 0.35 * sin(2 * .pi * freq * 2 * t)
                v += 0.15 * sin(2 * .pi * freq * 3 * t)
                var env = 1.0
                if Double(i) < attack { env = Double(i) / attack }
                let remaining = Double(count - i)
                if remaining < release { env *= remaining / release }
                samples.append(Float(v * env * 0.22))
            }
            samples.append(contentsOf: Array(repeating: 0, count: Int(Double(sampleRate) * 0.05)))
        }

        let data = MusicSynth.makeWAV(samples: samples, sampleRate: sampleRate)
        try data.write(to: url)
        cache[index] = url
        return url
    }

    private static func makeWAV(samples: [Float], sampleRate: Int) -> Data {
        var d = Data()
        let dataSize = samples.count * 2
        let byteRate = sampleRate * 2

        d.append(contentsOf: Array("RIFF".utf8))
        d.append(u32(UInt32(36 + dataSize)))
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8))
        d.append(u32(16))
        d.append(u16(1))
        d.append(u16(1))
        d.append(u32(UInt32(sampleRate)))
        d.append(u32(UInt32(byteRate)))
        d.append(u16(2))
        d.append(u16(16))
        d.append(contentsOf: Array("data".utf8))
        d.append(u32(UInt32(dataSize)))

        for s in samples {
            let clamped = max(-1.0, min(1.0, Double(s)))
            let v = Int16(clamped * 32_767.0)
            d.append(u16(UInt16(bitPattern: v)))
        }
        return d
    }

    private static func u16(_ v: UInt16) -> Data {
        var x = v.littleEndian
        return Data(bytes: &x, count: 2)
    }

    private static func u32(_ v: UInt32) -> Data {
        var x = v.littleEndian
        return Data(bytes: &x, count: 4)
    }
}

// MARK: - 数据模型

struct PlacedObject: Codable {
    var id: String
    var kind: String          // "gramophone" | "record"
    var x: Float
    var y: Float
    var z: Float
    var melodyIndex: Int
}

struct SceneSpec: Codable {
    var objects: [PlacedObject]
}

// MARK: - 程序化几何

enum SceneBuilder {

    static let recordColors: [UIColor] = [
        UIColor(red: 0.95, green: 0.36, blue: 0.32, alpha: 1),   // 珊瑚红
        UIColor(red: 0.32, green: 0.72, blue: 0.95, alpha: 1),   // 天蓝
        UIColor(red: 0.62, green: 0.45, blue: 0.92, alpha: 1)    // 紫罗兰
    ]

    static func makeGramophone() -> Entity {
        let root = Entity()
        root.name = "gramophoneRoot"

        let dark = SimpleMaterial(color: UIColor(red: 0.16, green: 0.13, blue: 0.11, alpha: 1), isMetallic: false)
        let brass = SimpleMaterial(color: UIColor(red: 0.85, green: 0.72, blue: 0.42, alpha: 1), isMetallic: true)

        let base = ModelEntity(mesh: .generateCylinder(height: 0.05, radius: 0.13), materials: [dark])
        base.position = SIMD3<Float>(0, 0.025, 0)
        root.addChild(base)

        let disc = ModelEntity(mesh: .generateCylinder(height: 0.012, radius: 0.10), materials: [brass])
        disc.position = SIMD3<Float>(0, 0.056, 0)
        disc.name = "turntable"
        root.addChild(disc)

        let post = ModelEntity(mesh: .generateCylinder(height: 0.20, radius: 0.018), materials: [brass])
        post.position = SIMD3<Float>(0.09, 0.12, 0)
        root.addChild(post)

        let horn = ModelEntity(mesh: .generateCone(height: 0.22, radius: 0.11), materials: [brass])
        horn.position = SIMD3<Float>(0.11, 0.30, 0)
        horn.orientation = simd_quatf(angle: .pi * 0.62, axis: SIMD3<Float>(0, 0, 1))
        root.addChild(horn)

        let ring = ModelEntity(
            mesh: .generateCylinder(height: 0.002, radius: 0.20),
            materials: [SimpleMaterial(color: UIColor.systemTeal.withAlphaComponent(0.30), isMetallic: false)]
        )
        ring.position = SIMD3<Float>(0, 0.002, 0)
        root.addChild(ring)

        return root
    }

    static func makeRecord(melodyIndex: Int) -> Entity {
        let root = Entity()
        root.name = "recordRoot"

        let color = recordColors[melodyIndex % recordColors.count]

        let body = ModelEntity(
            mesh: .generateCylinder(height: 0.012, radius: 0.095),
            materials: [SimpleMaterial(color: color, isMetallic: true)]
        )
        body.position = SIMD3<Float>(0, 0, 0)
        root.addChild(body)

        // 中心孔位的小圆点，视觉上更像唱片
        let hole = ModelEntity(
            mesh: .generateCylinder(height: 0.014, radius: 0.018),
            materials: [SimpleMaterial(color: UIColor(white: 0.15, alpha: 1), isMetallic: false)]
        )
        hole.position = SIMD3<Float>(0, 0.001, 0)
        root.addChild(hole)

        // 光环，方便在房间里找到
        let glow = ModelEntity(
            mesh: .generateCylinder(height: 0.002, radius: 0.145),
            materials: [SimpleMaterial(color: color.withAlphaComponent(0.35), isMetallic: false)]
        )
        glow.position = SIMD3<Float>(0, -0.008, 0)
        root.addChild(glow)

        return root
    }
}

// MARK: - 主控制器

final class GameViewController: UIViewController {

    private enum Pending { case gramophone, record }

    private let arView = ARView(frame: .zero)
    private let status = UILabel()
    private let row = UIStackView()
    private let crosshair = UIView()

    private var pending: Pending?
    private var holdingMelody: Int?

    private var placed: [PlacedObject] = []
    private var objectAnchors: [String: AnchorEntity] = [:]

    private let cameraAnchor = AnchorEntity(.camera)
    private var heldEntity: Entity?

    private var mapURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("scene.arexperience")
    }
    private var specURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("scene.json")
    }

    override var prefersStatusBarHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        buildLayout()
        startSession()
        buildButtons()
        addTapGesture()
        autoLoadIfNeeded()
    }

    // MARK: 布局

    private func buildLayout() {
        arView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(arView)

        status.textColor = .white
        status.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
        status.numberOfLines = 0
        status.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        status.layer.cornerRadius = 8
        status.clipsToBounds = true
        status.text = "对准桌面点一下放置"
        status.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(status)

        row.axis = .horizontal
        row.spacing = 8
        row.distribution = .fillEqually
        row.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(row)

        crosshair.backgroundColor = UIColor.white.withAlphaComponent(0.75)
        crosshair.layer.cornerRadius = 3
        crosshair.isUserInteractionEnabled = false
        crosshair.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(crosshair)

        NSLayoutConstraint.activate([
            arView.topAnchor.constraint(equalTo: view.topAnchor),
            arView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            arView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            arView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            status.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            status.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            status.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),

            crosshair.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            crosshair.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            crosshair.widthAnchor.constraint(equalToConstant: 6),
            crosshair.heightAnchor.constraint(equalToConstant: 6),

            row.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            row.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            row.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16),
            row.heightAnchor.constraint(equalToConstant: 48)
        ])
    }

    private func buildButtons() {
        addButton("留声机") { [weak self] in
            self?.pending = .gramophone
            self?.status.text = "点桌面放一台留声机"
        }
        addButton("唱片") { [weak self] in
            self?.pending = .record
            self?.status.text = "点桌面放一张唱片"
        }
        addButton("保存") { [weak self] in self?.saveScene() }
        addButton("清空") { [weak self] in self?.clearAll() }
    }

    private func addButton(_ title: String, _ action: @escaping () -> Void) {
        let b = UIButton(type: .system)
        b.setTitle(title, for: .normal)
        b.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        b.backgroundColor = UIColor.systemTeal.withAlphaComponent(0.9)
        b.setTitleColor(.black, for: .normal)
        b.layer.cornerRadius = 10
        b.addAction(UIAction { _ in action() }, for: .touchUpInside)
        row.addArrangedSubview(b)
    }

    // MARK: 会话

    private func startSession() {
        arView.session.delegate = self
        arView.scene.addAnchor(cameraAnchor)
        runSession(initialMap: nil)
    }

    private func runSession(initialMap: ARWorldMap?) {
        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal, .vertical]
        config.environmentTexturing = .automatic
        if let map = initialMap { config.initialWorldMap = map }
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            config.sceneReconstruction = .mesh
            arView.environment.sceneUnderstanding.options.insert(.occlusion)
        }
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            config.frameSemantics.insert(.sceneDepth)
        }
        arView.session.run(config, options: [.resetTracking, .removeExistingAnchors])
    }

    // MARK: 交互

    private func addTapGesture() {
        let tap = UITapGestureRecognizer(target: self, action: #selector(onTap))
        arView.addGestureRecognizer(tap)
    }

    @objc private func onTap(_ g: UITapGestureRecognizer) {
        let point = g.location(in: arView)

        // 1. 布置模式：先看有没有打到平面
        if let mode = pending {
            guard let hit = firstPlaneHit(at: point) else {
                status.text = "没打到平面 —— 先把设备对着桌面扫一扫"
                return
            }
            switch mode {
            case .gramophone:
                placeGramophone(at: hit)
            case .record:
                placeRecord(at: hit)
            }
            pending = nil
            return
        }

        // 2. 游玩模式：先看点到什么
        if let hitEntity = arView.entity(at: point), let id = objectID(for: hitEntity),
           let spec = placed.first(where: { $0.id == id }) {

            if spec.kind == "record" {
                pickUpRecord(spec: spec)
            } else {
                if let melody = holdingMelody {
                    putOnGramophone(spec: spec, melodyIndex: melody)
                } else {
                    status.text = "手上没有唱片 —— 先去找一张"
                }
            }
            return
        }

        // 3. 兜底：不依赖精确命中，按 3D 距离判定（走近就能交互）
        guard let frame = arView.session.currentFrame else { return }
        let c = frame.camera.transform.columns.3
        let cameraPos = SIMD3<Float>(c.x, c.y, c.z)

        // 3.1 手上有唱片，附近有留声机 → 放上去
        if let melody = holdingMelody {
            let nearest = placed
                .filter { $0.kind == "gramophone" }
                .map { (spec: $0, dist: simd_distance(cameraPos, SIMD3<Float>($0.x, $0.y, $0.z))) }
                .filter { $0.dist < 2.0 }
                .min { $0.dist < $1.dist }
            if let hit = nearest {
                putOnGramophone(spec: hit.spec, melodyIndex: melody)
            } else {
                status.text = "离留声机太远了，走近到 2 米内再点"
            }
            return
        }

        // 3.2 附近有唱片 → 拾取最近那张
        let nearestRecord = placed
            .filter { $0.kind == "record" }
            .map { (spec: $0, dist: simd_distance(cameraPos, SIMD3<Float>($0.x, $0.y, $0.z))) }
            .filter { $0.dist < 1.5 }
            .min { $0.dist < $1.dist }
        if let hit = nearestRecord {
            pickUpRecord(spec: hit.spec)
            return
        }

        status.text = "附近没有可交互的物件：唱片要走近到 1.5 米内"
    }

    private func firstPlaneHit(at point: CGPoint) -> SIMD3<Float>? {
        let results = arView.raycast(from: point, allowing: .estimatedPlane, alignment: .any)
        guard let hit = results.first else { return nil }
        let t = hit.worldTransform
        return SIMD3<Float>(t.columns.3.x, t.columns.3.y, t.columns.3.z)
    }

    // MARK: 放置

    private func placeGramophone(at pos: SIMD3<Float>) {
        if placed.contains(where: { $0.kind == "gramophone" }) {
            status.text = "已经有一台留声机了（先点「清空」重来）"
            return
        }
        let uid = addObject(kind: "gramophone", at: pos, melodyIndex: 0)
        if let anchor = objectAnchors[uid] {
            let g = SceneBuilder.makeGramophone()
            g.generateCollisionShapes(recursive: true)
            anchor.addChild(g)
        }
        status.text = "留声机已放好。现在点「唱片」放几张唱片。"
    }

    private func placeRecord(at pos: SIMD3<Float>) {
        let count = placed.filter { $0.kind == "record" }.count
        let melody = count % 3
        let uid = addObject(kind: "record", at: pos, melodyIndex: melody)
        if let anchor = objectAnchors[uid] {
            let rec = SceneBuilder.makeRecord(melodyIndex: melody)
            rec.position = SIMD3<Float>(0, 0.09, 0)   // 稍微悬浮，好找
            rec.generateCollisionShapes(recursive: true)
            anchor.addChild(rec)
        }
        status.text = "唱片 \(count + 1) 已放好（第 \(melody + 1) 首）。继续放或直接去试。"
    }

    @discardableResult
    private func addObject(kind: String, at pos: SIMD3<Float>, melodyIndex: Int) -> String {
        let uid = UUID().uuidString
        let anchor = AnchorEntity(world: pos)
        arView.scene.addAnchor(anchor)
        objectAnchors[uid] = anchor
        placed.append(PlacedObject(
            id: uid, kind: kind,
            x: pos.x, y: pos.y, z: pos.z,
            melodyIndex: melodyIndex
        ))
        return uid
    }

    // MARK: 拾取与放置

    private func pickUpRecord(spec: PlacedObject) {
        if holdingMelody != nil {
            status.text = "手上已经有一张唱片了"
            return
        }
        guard let anchor = objectAnchors[spec.id] else { return }

        arView.scene.removeAnchor(anchor)
        objectAnchors.removeValue(forKey: spec.id)
        placed.removeAll { $0.id == spec.id }

        let held = SceneBuilder.makeRecord(melodyIndex: spec.melodyIndex)
        held.position = SIMD3<Float>(0, -0.13, -0.38)
        held.scale = SIMD3<Float>(repeating: 0.8)
        cameraAnchor.addChild(held)
        heldEntity = held
        holdingMelody = spec.melodyIndex

        status.text = "已拾取唱片（第 \(spec.melodyIndex + 1) 首）。走到留声机旁点它。"
    }

    private func putOnGramophone(spec: PlacedObject, melodyIndex: Int) {
        guard let anchor = objectAnchors[spec.id] else { return }

        if let held = heldEntity {
            held.removeFromParent()
            heldEntity = nil
        }
        holdingMelody = nil

        // 唱片落到唱盘上
        let disc = SceneBuilder.makeRecord(melodyIndex: melodyIndex)
        disc.scale = SIMD3<Float>(repeating: 0.9)
        disc.position = SIMD3<Float>(0, 0.07, 0)
        anchor.addChild(disc)

        playMelody(on: anchor, index: melodyIndex)
    }

    private func playMelody(on anchor: AnchorEntity, index: Int) {
        do {
            let url = try MusicSynth.shared.wavURL(for: index)
            let resource = try AudioFileResource.load(
                contentsOf: url,
                withName: "melody\(index)",
                inputMode: .spatial,
                loadingStrategy: .preload
            )
            anchor.playAudio(resource)
            status.text = "▶︎ 留声机开始播放第 \(index + 1) 首"
        } catch {
            status.text = "❌ 音频加载失败：\(error.localizedDescription)"
        }
    }

    // MARK: 命中对象反查

    private func objectID(for entity: Entity?) -> String? {
        var current: Entity? = entity
        while let e = current {
            for (id, anchor) in objectAnchors where anchor === e {
                return id
            }
            current = e.parent
        }
        return nil
    }

    // MARK: 存档

    /// 启动时如果已有存档，自动恢复（真实游戏的行为）
    private func autoLoadIfNeeded() {
        guard FileManager.default.fileExists(atPath: mapURL.path),
              FileManager.default.fileExists(atPath: specURL.path) else {
            status.text = "首次运行：点「留声机」→ 点桌面开始布置"
            return
        }
        loadScene()
    }

    private func saveScene() {
        status.text = "正在保存…"
        arView.session.getCurrentWorldMap { [weak self] map, error in
            guard let self = self else { return }
            guard let map = map else {
                self.status.text = "❌ 取世界地图失败：\(error?.localizedDescription ?? "未知")"
                return
            }
            do {
                let mapData = try NSKeyedArchiver.archivedData(
                    withRootObject: map, requiringSecureCoding: true
                )
                try mapData.write(to: self.mapURL)
                let json = try JSONEncoder().encode(SceneSpec(objects: self.placed))
                try json.write(to: self.specURL)

                let g = self.placed.filter { $0.kind == "gramophone" }.count
                let r = self.placed.filter { $0.kind == "record" }.count
                self.status.text = String(
                    format: "✅ 已保存 %.1f KB ｜ 留声机 %d 台 · 唱片 %d 张",
                    Double(mapData.count) / 1024.0, g, r
                ) + "\n杀掉 App 重开 → 点「加载」验证。"
            } catch {
                self.status.text = "❌ 写入失败：\(error.localizedDescription)"
            }
        }
    }

    private func loadScene() {
        status.text = "正在读取存档…"
        do {
            let mapData = try Data(contentsOf: mapURL)
            guard let map = try NSKeyedUnarchiver.unarchivedObject(
                ofClass: ARWorldMap.self, from: mapData
            ) else {
                status.text = "❌ 世界地图反序列化失败"
                return
            }
            let json = try Data(contentsOf: specURL)
            let spec = try JSONDecoder().decode(SceneSpec.self, from: json)

            clearAll()
            placed = spec.objects
            for obj in placed {
                let anchor = AnchorEntity(world: SIMD3<Float>(obj.x, obj.y, obj.z))
                if obj.kind == "gramophone" {
                    let g = SceneBuilder.makeGramophone()
                    g.generateCollisionShapes(recursive: true)
                    anchor.addChild(g)
                } else {
                    let rec = SceneBuilder.makeRecord(melodyIndex: obj.melodyIndex)
                    rec.position = SIMD3<Float>(0, 0.09, 0)
                    rec.generateCollisionShapes(recursive: true)
                    anchor.addChild(rec)
                }
                arView.scene.addAnchor(anchor)
                objectAnchors[obj.id] = anchor
            }

            runSession(initialMap: map)

            let g = placed.filter { $0.kind == "gramophone" }.count
            let r = placed.filter { $0.kind == "record" }.count
            status.text = "已加载：留声机 \(g) 台 · 唱片 \(r) 张，正在重定位…"
        } catch {
            status.text = "❌ 读取失败：\(error.localizedDescription)"
        }
    }

    private func clearAll() {
        for (_, anchor) in objectAnchors {
            arView.scene.removeAnchor(anchor)
        }
        objectAnchors.removeAll()
        placed.removeAll()
        if let held = heldEntity {
            held.removeFromParent()
            heldEntity = nil
        }
        holdingMelody = nil
        pending = nil
        status.text = "已清空"
    }
}

// MARK: - 追踪状态

extension GameViewController: ARSessionDelegate {
    func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
        let text: String
        switch camera.trackingState {
        case .normal:
            text = "tracking: ✅ normal"
        case .notAvailable:
            text = "tracking: ❌ notAvailable"
        case .limited(let reason):
            switch reason {
            case .initializing:
                text = "tracking: ⏳ initializing（晃一晃设备）"
            case .excessiveMotion:
                text = "tracking: ⚠️ 移动太快"
            case .insufficientFeatures:
                text = "tracking: ⚠️ 特征点不足（别对着白墙）"
            case .relocalizing:
                text = "tracking: ⚠️ 正在重定位"
            @unknown default:
                text = "tracking: ⚠️ \(reason)"
            }
        @unknown default:
            text = "tracking: 未知"
        }
        DispatchQueue.main.async { [weak self] in
            self?.status.text = text
        }
    }
}
