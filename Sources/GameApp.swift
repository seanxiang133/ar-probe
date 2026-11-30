// ============================================================
// AR 办公室小游戏 · M1a「空间绑定」
//
// 目标（只验证两件事）：
//   1. 点桌面放一台留声机 → 保存场景 → 退出重进 → 它还在原位
//   2. 留声机能播放合成的旋律（无需任何音频素材）
//
// 操作：
//   对准桌面/地面点一下  → 放置留声机
//   「保存场景」        → 存 ARWorldMap + 物体位置
//   「加载场景」        → 重定位并复原
//   「清空」            → 移除所有锚点
// ============================================================

import SwiftUI
import UIKit
import ARKit
import RealityKit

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

    /// 五声音阶旋律，三首不同性格的曲子
    private let melodies: [[(Double, Double)]] = [
        // 0：舒缓，像老唱片
        [(261.63, 0.45), (329.63, 0.45), (392.00, 0.45), (523.25, 0.90),
         (392.00, 0.45), (329.63, 0.45), (261.63, 0.90)],
        // 1：跳跃，像八音盒
        [(523.25, 0.22), (587.33, 0.22), (659.25, 0.22), (783.99, 0.44),
         (659.25, 0.22), (587.33, 0.22), (523.25, 0.44)],
        // 2：低沉，像低音提琴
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
                // 基频 + 二次谐波，做出音乐盒/老唱片的音色
                var v = sin(2 * .pi * freq * t)
                v += 0.35 * sin(2 * .pi * freq * 2 * t)
                v += 0.15 * sin(2 * .pi * freq * 3 * t)
                // 包络
                var env = 1.0
                if Double(i) < attack { env = Double(i) / attack }
                let remaining = Double(count - i)
                if remaining < release { env *= remaining / release }
                samples.append(Float(v * env * 0.22))
            }
            // 音符之间留一点空隙
            samples.append(contentsOf: Array(repeating: 0, count: Int(Double(sampleRate) * 0.05)))
        }

        let data = MusicSynth.makeWAV(samples: samples, sampleRate: sampleRate)
        try data.write(to: url)
        cache[index] = url
        return url
    }

    // MARK: WAV 封装

    private static func makeWAV(samples: [Float], sampleRate: Int) -> Data {
        var d = Data()
        let dataSize = samples.count * 2
        let byteRate = sampleRate * 2

        d.append(contentsOf: Array("RIFF".utf8))
        d.append(u32(UInt32(36 + dataSize)))
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8))
        d.append(u32(16))
        d.append(u16(1))                      // PCM
        d.append(u16(1))                      // 单声道
        d.append(u32(UInt32(sampleRate)))
        d.append(u32(UInt32(byteRate)))
        d.append(u16(2))                      // block align
        d.append(u16(16))                     // bits per sample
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

// MARK: - 场景存档

struct PlacedObject: Codable {
    var id: String
    var x: Float
    var y: Float
    var z: Float
    var melodyIndex: Int
}

struct SceneSpec: Codable {
    var objects: [PlacedObject]
}

// MARK: - 程序化留声机

enum SceneBuilder {

    /// 一台极简风格的留声机：底座 + 立柱 + 唱盘 + 喇叭
    static func makeGramophone() -> Entity {
        let root = Entity()

        // 底座
        let baseMesh = MeshResource.generateCylinder(height: 0.05, radius: 0.13)
        let baseMat = SimpleMaterial(color: UIColor(red: 0.16, green: 0.13, blue: 0.11, alpha: 1), isMetallic: false)
        let base = ModelEntity(mesh: baseMesh, materials: [baseMat])
        base.position = SIMD3<Float>(0, 0.025, 0)
        root.addChild(base)

        // 唱盘（金属）
        let discMesh = MeshResource.generateCylinder(height: 0.012, radius: 0.10)
        let discMat = SimpleMaterial(color: UIColor(red: 0.78, green: 0.65, blue: 0.38, alpha: 1), isMetallic: true)
        let disc = ModelEntity(mesh: discMesh, materials: [discMat])
        disc.position = SIMD3<Float>(0, 0.056, 0)
        root.addChild(disc)

        // 立柱
        let postMesh = MeshResource.generateCylinder(height: 0.20, radius: 0.018)
        let post = ModelEntity(mesh: postMesh, materials: [discMat])
        post.position = SIMD3<Float>(0.09, 0.12, 0)
        root.addChild(post)

        // 喇叭
        let hornMesh = MeshResource.generateCone(height: 0.22, radius: 0.11)
        let hornMat = SimpleMaterial(color: UIColor(red: 0.85, green: 0.72, blue: 0.42, alpha: 1), isMetallic: true)
        let horn = ModelEntity(mesh: hornMesh, materials: [hornMat])
        horn.position = SIMD3<Float>(0.11, 0.30, 0)
        // 让喇叭口朝上偏外
        horn.orientation = simd_quatf(angle: .pi * 0.62, axis: SIMD3<Float>(0, 0, 1))
        root.addChild(horn)

        // 一个微弱的光环，方便在房间里找到
        let ringMesh = MeshResource.generateCylinder(height: 0.002, radius: 0.20)
        let ringMat = SimpleMaterial(color: UIColor.systemTeal.withAlphaComponent(0.35), isMetallic: false)
        let ring = ModelEntity(mesh: ringMesh, materials: [ringMat])
        ring.position = SIMD3<Float>(0, 0.002, 0)
        root.addChild(ring)

        return root
    }
}

// MARK: - 主控制器

final class GameViewController: UIViewController {

    private let arView = ARView(frame: .zero)
    private let status = UILabel()
    private let row = UIStackView()

    private var placed: [PlacedObject] = []
    private var objectAnchors: [String: AnchorEntity] = [:]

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
        status.text = "对准桌面点一下放置留声机"
        status.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(status)

        row.axis = .horizontal
        row.spacing = 8
        row.distribution = .fillEqually
        row.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(row)

        NSLayoutConstraint.activate([
            arView.topAnchor.constraint(equalTo: view.topAnchor),
            arView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            arView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            arView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            status.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            status.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            status.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),

            row.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            row.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            row.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16),
            row.heightAnchor.constraint(equalToConstant: 48)
        ])
    }

    private func buildButtons() {
        addButton("保存场景") { [weak self] in self?.saveScene() }
        addButton("加载场景") { [weak self] in self?.loadScene() }
        addButton("清空") { [weak self] in self?.clearAll() }
    }

    private func addButton(_ title: String, _ action: @escaping () -> Void) {
        let b = UIButton(type: .system)
        b.setTitle(title, for: .normal)
        b.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        b.backgroundColor = UIColor.systemTeal.withAlphaComponent(0.9)
        b.setTitleColor(.black, for: .normal)
        b.layer.cornerRadius = 10
        b.addAction(UIAction { _ in action() }, for: .touchUpInside)
        row.addArrangedSubview(b)
    }

    // MARK: 会话

    private func startSession() {
        arView.session.delegate = self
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

    // MARK: 放置

    private func addTapGesture() {
        let tap = UITapGestureRecognizer(target: self, action: #selector(onTap))
        arView.addGestureRecognizer(tap)
    }

    @objc private func onTap(_ g: UITapGestureRecognizer) {
        let results = arView.raycast(
            from: g.location(in: arView),
            allowing: .estimatedPlane,
            alignment: .any
        )
        guard let hit = results.first else {
            status.text = "没打到平面 —— 先把设备对着桌面扫一扫"
            return
        }

        let t = hit.worldTransform
        let pos = SIMD3<Float>(t.columns.3.x, t.columns.3.y, t.columns.3.z)

        // 如果点到了已有留声机，就让它唱歌
        if let existing = gramophoneNear(pos, within: 0.25) {
            playMelody(on: existing.anchor, index: existing.spec.melodyIndex)
            return
        }

        placeGramophone(at: pos, rotationY: 0, melodyIndex: placed.count % 3)
    }

    private func gramophoneNear(_ p: SIMD3<Float>, within r: Float) -> (anchor: AnchorEntity, spec: PlacedObject)? {
        for spec in placed {
            let q = SIMD3<Float>(spec.x, spec.y, spec.z)
            if distance(p, q) < r, let anchor = objectAnchors[spec.id] {
                return (anchor, spec)
            }
        }
        return nil
    }

    private func placeGramophone(at pos: SIMD3<Float>, rotationY: Float, melodyIndex: Int, id: String? = nil) {
        let uid = id ?? UUID().uuidString

        let anchor = AnchorEntity(world: pos)
        let entity = SceneBuilder.makeGramophone()
        anchor.addChild(entity)
        arView.scene.addAnchor(anchor)

        let spec = PlacedObject(
            id: uid,
            x: pos.x, y: pos.y, z: pos.z,
            melodyIndex: melodyIndex
        )
        if let idx = placed.firstIndex(where: { $0.id == uid }) {
            placed[idx] = spec
        } else {
            placed.append(spec)
        }
        objectAnchors[uid] = anchor

        status.text = "已放置留声机（共 \(placed.count) 台）。再点它一下让它唱歌。"
    }

    // MARK: 播放音乐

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
            status.text = "▶︎ 正在播放第 \(index + 1) 首"
        } catch {
            status.text = "❌ 音频加载失败：\(error.localizedDescription)"
        }
    }

    // MARK: 存档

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
                    withRootObject: map,
                    requiringSecureCoding: true
                )
                try mapData.write(to: self.mapURL)

                let spec = SceneSpec(objects: self.placed)
                let json = try JSONEncoder().encode(spec)
                try json.write(to: self.specURL)

                let kb = Double(mapData.count) / 1024.0
                self.status.text = String(format: "✅ 已保存：地图 %.1f KB，物体 %d 个", kb, self.placed.count)
                    + "\n现在杀掉 App 再打开，点「加载场景」验证。"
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
                ofClass: ARWorldMap.self,
                from: mapData
            ) else {
                status.text = "❌ 世界地图反序列化失败"
                return
            }
            let json = try Data(contentsOf: specURL)
            let spec = try JSONDecoder().decode(SceneSpec.self, from: json)

            clearAll()
            placed = spec.objects
            for obj in placed {
                let pos = SIMD3<Float>(obj.x, obj.y, obj.z)
                let anchor = AnchorEntity(world: pos)
                anchor.addChild(SceneBuilder.makeGramophone())
                arView.scene.addAnchor(anchor)
                objectAnchors[obj.id] = anchor
            }

            runSession(initialMap: map)
            status.text = "已加载 \(placed.count) 个物体，正在重定位…\n对准保存时的区域，等 tracking 回到 normal。"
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
