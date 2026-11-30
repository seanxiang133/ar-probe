// ============================================================
// AR 办公室小游戏 · M1c「锚点持久化修正」
//
// 相对 M1b 的关键修正：
//   物体不再用 AnchorEntity(world:) 钉在场景坐标里，
//   而是使用 ARAnchor —— 锚点会随 ARWorldMap 一起保存，
//   重定位完成后由 ARKit 以原存档位姿归还，坐标系保持一致。
//
// 这样解决了「杀掉重开，模型整体抬高 20~30cm」的问题。
// ============================================================

import SwiftUI
import UIKit
import ARKit
import RealityKit
import AVFoundation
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
         (261.63, 1.10)],
        // 3：八音盒专用的清脆琶音（循环用）
        [(783.99, 0.28), (659.25, 0.28), (523.25, 0.28), (587.33, 0.28),
         (659.25, 0.28), (523.25, 0.56), (0.0, 0.30)]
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
        var loopSamples: [Float] = []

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
                // 八音盒比唱片响一点，方便外放时听清
                let amp = (index == 3) ? 0.34 : 0.22
                loopSamples.append(Float(v * env * amp))
            }
            loopSamples.append(contentsOf: Array(repeating: 0, count: Int(Double(sampleRate) * 0.05)))
        }

        // 八音盒的曲子重复 8 遍，做成约 20 秒的循环，减少重播次数
        let repeats = (index == 3) ? 8 : 1
        var samples: [Float] = []
        samples.reserveCapacity(loopSamples.count * repeats)
        for _ in 0..<repeats {
            samples.append(contentsOf: loopSamples)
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

    // MARK: 音效（全部代码合成，无素材依赖）

    enum Sfx: Int {
        case pickup = 0
        case place = 1
        case collect = 2
        case deny = 3
    }

    private var sfxCache: [Int: URL] = [:]

    func sfxURL(_ kind: Sfx) throws -> URL {
        if let cached = sfxCache[kind.rawValue] { return cached }

        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = docs.appendingPathComponent("sfx\(kind.rawValue).wav")
        if FileManager.default.fileExists(atPath: url.path) {
            sfxCache[kind.rawValue] = url
            return url
        }

        let samples = makeSfxSamples(kind)
        let data = MusicSynth.makeWAV(samples: samples, sampleRate: 44_100)
        try data.write(to: url)
        sfxCache[kind.rawValue] = url
        return url
    }

    private func makeSfxSamples(_ kind: Sfx) -> [Float] {
        let sr = 44_100.0
        var out: [Float] = []

        /// 一个带包络的滑音
        func tone(_ f0: Double, _ f1: Double, _ dur: Double, _ amp: Double) {
            let n = max(1, Int(sr * dur))
            for i in 0..<n {
                let p = Double(i) / Double(n)
                let f = f0 + (f1 - f0) * p
                let t = Double(i) / sr
                let env = sin(Double.pi * p)          // 0 → 1 → 0
                out.append(Float(sin(2 * .pi * f * t) * env * amp))
            }
        }

        func gap(_ dur: Double) {
            out.append(contentsOf: Array(repeating: 0, count: Int(sr * dur)))
        }

        switch kind {
        case .pickup:
            tone(880, 1320, 0.12, 0.38)
        case .place:
            tone(320, 180, 0.10, 0.42)
            gap(0.015)
            tone(520, 520, 0.07, 0.20)
        case .collect:
            tone(523.25, 523.25, 0.09, 0.30); gap(0.02)
            tone(659.25, 659.25, 0.09, 0.30); gap(0.02)
            tone(783.99, 783.99, 0.09, 0.30); gap(0.02)
            tone(1046.5, 1046.5, 0.22, 0.32)
        case .deny:
            tone(300, 190, 0.18, 0.30)
        }
        return out
    }
}

// MARK: - 数据模型

struct PlacedObject: Codable {
    var id: String            // ARAnchor.identifier 的 uuidString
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
        UIColor(red: 0.95, green: 0.36, blue: 0.32, alpha: 1),
        UIColor(red: 0.32, green: 0.72, blue: 0.95, alpha: 1),
        UIColor(red: 0.62, green: 0.45, blue: 0.92, alpha: 1)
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
        root.addChild(body)

        let hole = ModelEntity(
            mesh: .generateCylinder(height: 0.014, radius: 0.018),
            materials: [SimpleMaterial(color: UIColor(white: 0.15, alpha: 1), isMetallic: false)]
        )
        hole.position = SIMD3<Float>(0, 0.001, 0)
        root.addChild(hole)

        let glow = ModelEntity(
            mesh: .generateCylinder(height: 0.002, radius: 0.145),
            materials: [SimpleMaterial(color: color.withAlphaComponent(0.35), isMetallic: false)]
        )
        glow.position = SIMD3<Float>(0, -0.008, 0)
        root.addChild(glow)

        return root
    }

    /// 八音盒：小木箱 + 摇柄 + 微弱光环
    static func makeMusicBox() -> Entity {
        let root = Entity()
        root.name = "musicBoxRoot"

        let wood = SimpleMaterial(color: UIColor(red: 0.55, green: 0.36, blue: 0.22, alpha: 1), isMetallic: false)
        let gold = SimpleMaterial(color: UIColor(red: 0.90, green: 0.78, blue: 0.45, alpha: 1), isMetallic: true)

        let body = ModelEntity(
            mesh: .generateBox(width: 0.13, height: 0.08, depth: 0.13, cornerRadius: 0.008),
            materials: [wood]
        )
        body.position = SIMD3<Float>(0, 0.04, 0)
        root.addChild(body)

        let lid = ModelEntity(
            mesh: .generateBox(width: 0.135, height: 0.012, depth: 0.135, cornerRadius: 0.004),
            materials: [gold]
        )
        lid.position = SIMD3<Float>(0, 0.086, 0)
        root.addChild(lid)

        let crank = ModelEntity(
            mesh: .generateCylinder(height: 0.05, radius: 0.006),
            materials: [gold]
        )
        crank.position = SIMD3<Float>(0.085, 0.05, 0)
        crank.orientation = simd_quatf(angle: .pi * 0.5, axis: SIMD3<Float>(0, 0, 1))
        root.addChild(crank)

        let glow = ModelEntity(
            mesh: .generateCylinder(height: 0.002, radius: 0.16),
            materials: [SimpleMaterial(color: UIColor.systemYellow.withAlphaComponent(0.30), isMetallic: false)]
        )
        glow.position = SIMD3<Float>(0, 0.001, 0)
        root.addChild(glow)

        return root
    }

    /// 根据存档里的 kind 生成对应模型
    static func make(for spec: PlacedObject) -> Entity {
        switch spec.kind {
        case "gramophone":
            return makeGramophone()
        case "musicbox":
            return makeMusicBox()
        default:
            let rec = makeRecord(melodyIndex: spec.melodyIndex)
            rec.position = SIMD3<Float>(0, 0.09, 0)   // 稍微悬浮，好找
            return rec
        }
    }
}

// MARK: - 主控制器

final class GameViewController: UIViewController {

    private enum Pending { case gramophone, record, musicBox }

    private let arView = ARView(frame: .zero)
    private let status = UILabel()
    private let row = UIStackView()
    private let crosshair = UIView()

    private var pending: Pending?
    private var holdingMelody: Int?

    // ARAnchor 驱动的物体管理
    private var placed: [PlacedObject] = []
    private var specByID: [UUID: PlacedObject] = [:]
    private var arAnchors: [UUID: ARAnchor] = [:]
    private var entityAnchors: [UUID: AnchorEntity] = [:]

    private let cameraAnchor = AnchorEntity(.camera)
    private var heldEntity: Entity?

    // 逐帧动画
    private var frameSub: Any?
    private var tickAccum: Float = 0
    private var turntableByID: [UUID: Entity] = [:]
    private var boxTargetScale: [UUID: Float] = [:]
    private var crosshairActive = false
    private let hud = UILabel()

    // 八音盒专用
    private var boxControllers: [UUID: AudioPlaybackController] = [:]
    private var boxModels: [UUID: Entity] = [:]
    private var boxRevealed: [UUID: Bool] = [:]
    private var boxAudible: [UUID: Bool] = [:]
    private var boxRestartAt: [UUID: Date] = [:]
    private var collectedBoxes = 0

    private var restoreFallbackScheduled = false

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
        configureAudioSession()
        startSession()
        buildButtons()
        addTapGesture()
        autoLoadIfNeeded()
    }

    // MARK: 音频会话

    /// 关键：用 .playback 类别，声音才会走扬声器，且不受静音键影响。
    /// 默认的 ambient 类别在静音键打开时会直接静音，外放体验会很差。
    private func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
        } catch {
            status.text = "⚠️ 音频会话配置失败：\(error.localizedDescription)"
        }
    }

    /// 当前是耳机还是外放
    private func audioRouteDescription() -> String {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        let headsetPorts: [AVAudioSession.Port] = [
            .headphones, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP, .usbAudio
        ]
        let hasHeadset = outputs.contains { headsetPorts.contains($0.portType) }
        return hasHeadset
            ? "🎧 耳机：可听出左右方位"
            : "🔊 外放：只有远近变化（左右听不出，属正常）"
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

        hud.textColor = UIColor.systemTeal
        hud.font = .monospacedSystemFont(ofSize: 13, weight: .semibold)
        hud.textAlignment = .center
        hud.numberOfLines = 1
        hud.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        hud.layer.cornerRadius = 8
        hud.clipsToBounds = true
        hud.text = ""
        hud.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hud)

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

            hud.topAnchor.constraint(equalTo: status.bottomAnchor, constant: 6),
            hud.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            hud.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            hud.heightAnchor.constraint(equalToConstant: 26),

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
        addButton("八音盒") { [weak self] in
            self?.pending = .musicBox
            self?.status.text = "点桌面放一个八音盒（最多 8 个，越分散越好玩）"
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
        startFrameUpdates()
    }

    // MARK: 逐帧动画

    private func startFrameUpdates() {
        guard frameSub == nil else { return }
        frameSub = arView.scene.subscribe(to: SceneEvents.Update.self) { [weak self] event in
            self?.frameUpdate(dt: Float(event.deltaTime))
        }
    }

    private func frameUpdate(dt: Float) {
        // 唱盘旋转
        if dt > 0, !turntableByID.isEmpty {
            let delta = simd_quatf(angle: dt * 5.5, axis: SIMD3<Float>(0, 1, 0))
            for (_, disc) in turntableByID {
                disc.orientation = simd_mul(delta, disc.orientation)
            }
        }

        // 八音盒显形 / 隐身的缩放过渡
        for (uuid, model) in boxModels {
            let target = boxTargetScale[uuid] ?? 0.001
            let cur = model.scale.x
            if abs(target - cur) > 0.001 {
                let next = cur + (target - cur) * min(1.0, dt * 11.0)
                model.scale = SIMD3<Float>(repeating: next)
            }
        }

        // 距离逻辑节流到约 10Hz
        tickAccum += dt
        if tickAccum >= 0.1 {
            tickAccum = 0
            tick()
        }
    }

    // MARK: 音效

    private func playSFX(_ kind: MusicSynth.Sfx) {
        do {
            let url = try MusicSynth.shared.sfxURL(kind)
            let res = try AudioFileResource.load(
                contentsOf: url,
                withName: "sfx\(kind.rawValue)",
                inputMode: .nonSpatial,
                loadingStrategy: .preload
            )
            cameraAnchor.playAudio(res)
        } catch {
            // 音效失败不影响主流程
        }
    }

    // MARK: 准星与 HUD

    private func updateCrosshair(active: Bool) {
        guard active != crosshairActive else { return }
        crosshairActive = active
        crosshair.backgroundColor = active
            ? UIColor.systemTeal
            : UIColor.white.withAlphaComponent(0.75)
        crosshair.transform = active
            ? CGAffineTransform(scaleX: 2.2, y: 2.2)
            : .identity
    }

    private var lastHUDText = ""
    private func updateHUD() {
        let rec = placed.filter { $0.kind == "record" }.count
        let box = placed.filter { $0.kind == "musicbox" }.count
        let text = "房间内 唱片 \(rec) 张 ｜ 八音盒 \(box) 个 ｜ 已找到 \(collectedBoxes)"
        if text != lastHUDText {
            lastHUDText = text
            hud.text = text
        }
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

        if let mode = pending {
            guard let hit = firstPlaneHit(at: point) else {
                status.text = "没打到平面 —— 先把设备对着桌面扫一扫"
                return
            }
            switch mode {
            case .gramophone: placeGramophone(transform: hit)
            case .record:     placeRecord(transform: hit)
            case .musicBox:   placeMusicBox(transform: hit)
            }
            pending = nil
            return
        }

        if let hitEntity = arView.entity(at: point), let id = objectID(for: hitEntity),
           let spec = specByID[id] {
            switch spec.kind {
            case "record":
                pickUpRecord(spec: spec)
            case "musicbox":
                collectBox(spec: spec)
            default:
                if let melody = holdingMelody {
                    putOnGramophone(spec: spec, melodyIndex: melody)
                } else {
                    status.text = "手上没有唱片 —— 先去找一张"
                }
            }
            return
        }

        // 兜底：按 3D 距离判定
        guard let frame = arView.session.currentFrame else { return }
        let c = frame.camera.transform.columns.3
        let cameraPos = SIMD3<Float>(c.x, c.y, c.z)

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

        let nearestRecord = placed
            .filter { $0.kind == "record" }
            .map { (spec: $0, dist: simd_distance(cameraPos, SIMD3<Float>($0.x, $0.y, $0.z))) }
            .filter { $0.dist < 1.5 }
            .min { $0.dist < $1.dist }

        let nearestBox = placed
            .filter { $0.kind == "musicbox" }
            .map { (spec: $0, dist: simd_distance(cameraPos, SIMD3<Float>($0.x, $0.y, $0.z))) }
            .filter { $0.dist < 0.9 }
            .min { $0.dist < $1.dist }

        if let box = nearestBox, let rec = nearestRecord {
            if box.dist <= rec.dist { collectBox(spec: box.spec) } else { pickUpRecord(spec: rec.spec) }
            return
        }
        if let box = nearestBox {
            collectBox(spec: box.spec)
            return
        }
        if let rec = nearestRecord {
            pickUpRecord(spec: rec.spec)
            return
        }

        playSFX(.deny)
        status.text = "附近没有可交互的物件"
    }

    private func firstPlaneHit(at point: CGPoint) -> simd_float4x4? {
        let results = arView.raycast(from: point, allowing: .estimatedPlane, alignment: .any)
        return results.first?.worldTransform
    }

    // MARK: 放置

    private func placeGramophone(transform: simd_float4x4) {
        if placed.contains(where: { $0.kind == "gramophone" }) {
            status.text = "已经有一台留声机了（先点「清空」重来）"
            return
        }
        addAnchorEntity(kind: "gramophone", transform: transform, melodyIndex: 0)
        status.text = "留声机已放好。现在点「唱片」放几张唱片。"
    }

    private func placeRecord(transform: simd_float4x4) {
        let count = placed.filter { $0.kind == "record" }.count
        let melody = count % 3
        addAnchorEntity(kind: "record", transform: transform, melodyIndex: melody)
        status.text = "唱片 \(count + 1) 已放好（第 \(melody + 1) 首）。"
    }

    private func placeMusicBox(transform: simd_float4x4) {
        let count = placed.filter { $0.kind == "musicbox" }.count
        if count >= 8 {
            status.text = "已经有 8 个八音盒了"
            return
        }
        addAnchorEntity(kind: "musicbox", transform: transform, melodyIndex: 3)
        status.text = "八音盒 \(count + 1)/8 已放好 —— 隐身，只能靠听\n" + audioRouteDescription()
    }

    // MARK: 八音盒

    private func startBoxAudio(uuid: UUID, anchorEntity: AnchorEntity) {
        do {
            let url = try MusicSynth.shared.wavURL(for: 3)
            let resource = try AudioFileResource.load(
                contentsOf: url,
                withName: "melody3",
                inputMode: .spatial,
                loadingStrategy: .preload
            )
            let controller = anchorEntity.playAudio(resource)
            controller.stop()          // 先静音，走近 4.5 米内才由 tick 起播
            boxControllers[uuid] = controller
        } catch {
            status.text = "❌ 八音盒音频加载失败：\(error.localizedDescription)"
        }
    }

    private func collectBox(spec: PlacedObject) {
        guard let uuid = UUID(uuidString: spec.id) else { return }

        if let entityAnchor = entityAnchors[uuid] {
            arView.scene.removeAnchor(entityAnchor)
        }
        if let arAnchor = arAnchors[uuid] {
            arView.session.remove(anchor: arAnchor)
        }
        entityAnchors.removeValue(forKey: uuid)
        arAnchors.removeValue(forKey: uuid)
        specByID.removeValue(forKey: uuid)
        boxControllers.removeValue(forKey: uuid)
        boxModels.removeValue(forKey: uuid)
        boxRevealed.removeValue(forKey: uuid)
        placed.removeAll { $0.id == spec.id }
        collectedBoxes += 1

        let remaining = placed.filter { $0.kind == "musicbox" }.count
        playSFX(.collect)
        if remaining == 0 {
            status.text = "🎉 全部八音盒都找到了！（共 \(collectedBoxes) 个）"
        } else {
            status.text = "找到 1 个八音盒，还剩 \(remaining) 个"
        }
    }

    private func tick() {
        guard let frame = arView.session.currentFrame else { return }
        let c = frame.camera.transform.columns.3
        let cameraPos = SIMD3<Float>(c.x, c.y, c.z)
        let now = Date()
        var nearestInteract: Float = 999

        for (uuid, _) in boxModels {
            guard let spec = specByID[uuid] else { continue }
            let d = simd_distance(cameraPos, SIMD3<Float>(spec.x, spec.y, spec.z))
            let controller = boxControllers[uuid]
            let wasAudible = boxAudible[uuid] ?? false

            // 声音范围：2.7 米内起播，超过 3 米彻底静音（中间留滞后区避免抖动）
            if d > 3.0 {
                if wasAudible {
                    controller?.stop()
                    boxAudible[uuid] = false
                }
            } else if d < 2.7 {
                if !wasAudible {
                    controller?.play()
                    boxAudible[uuid] = true
                    boxRestartAt[uuid] = now
                } else if let t = boxRestartAt[uuid], now.timeIntervalSince(t) > 19.0 {
                    // 曲子约 20 秒，到点重播以维持循环
                    controller?.stop()
                    controller?.play()
                    boxRestartAt[uuid] = now
                }
            }

            // 显形半径 2.2 米，用缩放过渡代替硬开关
            let reveal = d < 2.2
            boxRevealed[uuid] = reveal
            boxTargetScale[uuid] = reveal ? 1.0 : 0.001
            if d < 0.9 { nearestInteract = min(nearestInteract, d) }
        }

        // 准星：附近有可交互物就点亮
        for spec in placed where spec.kind == "record" {
            let d = simd_distance(cameraPos, SIMD3<Float>(spec.x, spec.y, spec.z))
            if d < 1.5 { nearestInteract = min(nearestInteract, d) }
        }
        if holdingMelody != nil {
            for spec in placed where spec.kind == "gramophone" {
                let d = simd_distance(cameraPos, SIMD3<Float>(spec.x, spec.y, spec.z))
                if d < 2.0 { nearestInteract = min(nearestInteract, d) }
            }
        }

        updateCrosshair(active: nearestInteract < 900)
        updateHUD()
    }

    /// 创建 ARAnchor 并交给 session —— 锚点会自动进入世界地图
    private func addAnchorEntity(kind: String, transform: simd_float4x4, melodyIndex: Int) {
        let anchor = ARAnchor(transform: transform)
        let spec = PlacedObject(
            id: anchor.identifier.uuidString,
            kind: kind,
            x: transform.columns.3.x,
            y: transform.columns.3.y,
            z: transform.columns.3.z,
            melodyIndex: melodyIndex
        )
        specByID[anchor.identifier] = spec
        arAnchors[anchor.identifier] = anchor
        placed.append(spec)
        arView.session.add(anchor: anchor)   // 触发 didAdd，在那里建实体
    }

    /// 由 ARAnchor 生成 RealityKit 锚点与模型
    private func buildEntity(for anchor: ARAnchor) {
        guard let spec = specByID[anchor.identifier] else { return }
        guard entityAnchors[anchor.identifier] == nil else { return }

        let anchorEntity = AnchorEntity(anchor: anchor)
        let model = SceneBuilder.make(for: spec)
        model.generateCollisionShapes(recursive: true)
        anchorEntity.addChild(model)
        arView.scene.addAnchor(anchorEntity)

        entityAnchors[anchor.identifier] = anchorEntity
        arAnchors[anchor.identifier] = anchor

        // 留声机：找到唱盘，交给逐帧旋转
        if spec.kind == "gramophone", let disc = model.findEntity(named: "turntable") {
            turntableByID[anchor.identifier] = disc
        }

        // 八音盒：从极小开始（隐身）+ 起播
        if spec.kind == "musicbox" {
            model.scale = SIMD3<Float>(repeating: 0.001)
            boxModels[anchor.identifier] = model
            boxRevealed[anchor.identifier] = false
            boxAudible[anchor.identifier] = false
            boxTargetScale[anchor.identifier] = 0.001
            startBoxAudio(uuid: anchor.identifier, anchorEntity: anchorEntity)
        }
    }

    // MARK: 拾取与放置

    private func pickUpRecord(spec: PlacedObject) {
        if holdingMelody != nil {
            playSFX(.deny)
            status.text = "手上已经有一张唱片了"
            return
        }
        guard let uuid = UUID(uuidString: spec.id) else { return }

        if let entityAnchor = entityAnchors[uuid] {
            arView.scene.removeAnchor(entityAnchor)
        }
        if let arAnchor = arAnchors[uuid] {
            arView.session.remove(anchor: arAnchor)
        }
        entityAnchors.removeValue(forKey: uuid)
        arAnchors.removeValue(forKey: uuid)
        specByID.removeValue(forKey: uuid)
        placed.removeAll { $0.id == spec.id }

        let held = SceneBuilder.makeRecord(melodyIndex: spec.melodyIndex)
        held.position = SIMD3<Float>(0, -0.13, -0.38)
        held.scale = SIMD3<Float>(repeating: 0.8)
        cameraAnchor.addChild(held)
        heldEntity = held
        holdingMelody = spec.melodyIndex

        status.text = "已拾取唱片（第 \(spec.melodyIndex + 1) 首）。走到留声机旁点它。"
        playSFX(.pickup)
    }

    private func putOnGramophone(spec: PlacedObject, melodyIndex: Int) {
        guard let uuid = UUID(uuidString: spec.id), let anchorEntity = entityAnchors[uuid] else { return }

        if let held = heldEntity {
            held.removeFromParent()
            heldEntity = nil
        }
        holdingMelody = nil

        let disc = SceneBuilder.makeRecord(melodyIndex: melodyIndex)
        disc.scale = SIMD3<Float>(repeating: 0.9)
        disc.position = SIMD3<Float>(0, 0.07, 0)
        anchorEntity.addChild(disc)

        playMelody(on: anchorEntity, index: melodyIndex)
        playSFX(.place)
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

    private func objectID(for entity: Entity?) -> UUID? {
        var current: Entity? = entity
        while let e = current {
            for (uuid, anchorEntity) in entityAnchors where anchorEntity === e {
                return uuid
            }
            current = e.parent
        }
        return nil
    }

    // MARK: 存档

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
                    format: "✅ 已保存 %.1f KB ｜ 留声机 %d 台 · 唱片 %d 张 · 地图锚点 %d 个",
                    Double(mapData.count) / 1024.0, g, r, map.anchors.count
                ) + "\n杀掉 App 重开验证。"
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

            // 先清空，再把 spec 登记好，等 ARKit 把锚点还回来时据此重建
            clearAll(silent: true)
            placed = spec.objects
            specByID.removeAll()
            for obj in spec.objects {
                if let uuid = UUID(uuidString: obj.id) {
                    specByID[uuid] = obj
                }
            }

            runSession(initialMap: map)

            let g = placed.filter { $0.kind == "gramophone" }.count
            let r = placed.filter { $0.kind == "record" }.count
            status.text = "已载入：留声机 \(g) 台 · 唱片 \(r) 张\n等待 ARKit 重定位并归还锚点…"

            scheduleRestoreFallback()
        } catch {
            status.text = "❌ 读取失败：\(error.localizedDescription)"
        }
    }

    /// 兜底：若 4 秒后仍有锚点没被归还，就用存档坐标强行放出来（可能略有偏差，但不会消失）
    private func scheduleRestoreFallback() {
        guard !restoreFallbackScheduled else { return }
        restoreFallbackScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) { [weak self] in
            guard let self = self else { return }
            self.restoreFallbackScheduled = false

            var missing = 0
            for spec in self.placed {
                guard let uuid = UUID(uuidString: spec.id) else { continue }
                if self.entityAnchors[uuid] == nil {
                    missing += 1
                    let world = SIMD3<Float>(spec.x, spec.y, spec.z)
                    let anchorEntity = AnchorEntity(world: world)
                    let model = SceneBuilder.make(for: spec)
                    model.generateCollisionShapes(recursive: true)
                    anchorEntity.addChild(model)
                    self.arView.scene.addAnchor(anchorEntity)
                    self.entityAnchors[uuid] = anchorEntity
                }
            }
            if missing > 0 {
                self.status.text = "⚠️ \(missing) 个物体未从地图归还，已按存档坐标补放"
            }
        }
    }

    private func clearAll(silent: Bool = false) {
        boxControllers.removeAll()
        boxModels.removeAll()
        boxRevealed.removeAll()
        boxAudible.removeAll()
        boxRestartAt.removeAll()
        boxTargetScale.removeAll()
        turntableByID.removeAll()
        collectedBoxes = 0

        for (_, anchorEntity) in entityAnchors {
            arView.scene.removeAnchor(anchorEntity)
        }
        for (_, arAnchor) in arAnchors {
            arView.session.remove(anchor: arAnchor)
        }
        entityAnchors.removeAll()
        arAnchors.removeAll()
        specByID.removeAll()
        placed.removeAll()
        if let held = heldEntity {
            held.removeFromParent()
            heldEntity = nil
        }
        holdingMelody = nil
        pending = nil
        if !silent { status.text = "已清空" }
    }
}

// MARK: - 会话委托

extension GameViewController: ARSessionDelegate {

    func session(_ session: ARSession, didAdd anchors: [ARAnchor]) {
        for anchor in anchors {
            // 只处理我们自己创建的锚点（平面锚点由 RealityKit 自己管）
            guard specByID[anchor.identifier] != nil else { continue }
            buildEntity(for: anchor)
        }
    }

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
                text = "tracking: ⚠️ 正在重定位（对准上次保存的区域）"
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
