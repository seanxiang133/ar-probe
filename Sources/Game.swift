// 主控制器：空间锚定 + 唱片袋 + 留声机播放状态 + 音符特效

import UIKit
import ARKit
import RealityKit
import AVFoundation
import simd

final class GameViewController: UIViewController {

    private enum Pending { case gramophone, record, musicBox }

    // MARK: 视图

    private let arView = ARView(frame: .zero)
    private let status = UILabel()
    private let hud = UILabel()
    private let inventoryStrip = UIStackView()
    private let emptyHint = UILabel()
    private let row = UIStackView()
    private let crosshair = UIView()

    // MARK: 状态

    private var pending: Pending?

    private var placed: [PlacedObject] = []
    private var specByID: [UUID: PlacedObject] = [:]
    private var arAnchors: [UUID: ARAnchor] = [:]
    private var entityAnchors: [UUID: AnchorEntity] = [:]

    private var collected: [OwnedRecord] = []
    private var playingID: String?
    private var gramophoneID: UUID?

    // 留声机节点
    private var turntable: Entity?
    private var hornEntity: Entity?
    private var ringEntity: Entity?
    private var recordOnDisc: Entity?
    private var gramophoneController: AudioPlaybackController?
    private var gramophoneStartedAt: Date?

    // 八音盒
    private var boxControllers: [UUID: AudioPlaybackController] = [:]
    private var boxModels: [UUID: Entity] = [:]
    private var boxTargetScale: [UUID: Float] = [:]
    private var recordEntities: [UUID: Entity] = [:]

    // 特效
    private struct Particle {
        let anchor: AnchorEntity
        let entity: Entity
        var age: Float
        let life: Float
        var velocity: SIMD3<Float>
        let spin: Float
    }
    private var particles: [Particle] = []
    private var staffRings: [Entity] = []
    private var sparksAccum: Float = 0
    private var rays: [Entity] = []
    private var boxAudible: [UUID: Bool] = [:]
    private var boxRestartAt: [UUID: Date] = [:]
    private var collectedBoxes = 0

    // 特效与动画
    private struct NoteFx {
        let anchor: AnchorEntity
        var age: Float
        let phase: Float
        let origin: SIMD3<Float>
    }
    private var notes: [NoteFx] = []
    private var noteAccum: Float = 0
    private var timeAccum: Float = 0
    private var frameSub: Any?
    private var tickAccum: Float = 0
    private var crosshairActive = false
    private var lastHUDText = ""

    private let cameraAnchor = AnchorEntity(.camera)

    private var mapURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("scene.arexperience")
    }
    private var specURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("scene.json")
    }

    override var prefersStatusBarHidden: Bool { true }

    // MARK: 生命周期

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        buildLayout()
        configureAudioSession()
        startSession()
        buildButtons()
        addTapGesture()
        rebuildInventory()
        autoLoadIfNeeded()
    }

    // MARK: 音频会话

    private func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
        } catch {
            status.text = "⚠️ 音频会话配置失败：\(error.localizedDescription)"
        }
    }

    private func audioRouteDescription() -> String {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        let headset: [AVAudioSession.Port] = [
            .headphones, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP, .usbAudio
        ]
        let has = outputs.contains { headset.contains($0.portType) }
        return has ? "🎧 耳机：可听出左右方位" : "🔊 外放：只有远近变化"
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

        hud.textColor = Palette.teal
        hud.font = .monospacedSystemFont(ofSize: 13, weight: .semibold)
        hud.textAlignment = .center
        hud.numberOfLines = 1
        hud.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        hud.layer.cornerRadius = 8
        hud.clipsToBounds = true
        hud.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hud)

        inventoryStrip.axis = .horizontal
        inventoryStrip.spacing = 10
        inventoryStrip.alignment = .center
        inventoryStrip.distribution = .fill
        inventoryStrip.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(inventoryStrip)

        emptyHint.text = "唱片袋是空的 —— 去房间里找唱片"
        emptyHint.textColor = UIColor.white.withAlphaComponent(0.6)
        emptyHint.font = .systemFont(ofSize: 13)
        emptyHint.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(emptyHint)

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

            inventoryStrip.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            inventoryStrip.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -20),
            inventoryStrip.bottomAnchor.constraint(equalTo: row.topAnchor, constant: -10),
            inventoryStrip.heightAnchor.constraint(equalToConstant: 52),

            emptyHint.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 22),
            emptyHint.centerYAnchor.constraint(equalTo: inventoryStrip.centerYAnchor),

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
            self?.status.text = "点桌面放一张唱片（散远一点）"
        }
        addButton("八音盒") { [weak self] in
            self?.pending = .musicBox
            self?.status.text = "点桌面放八音盒（最多 8 个）\n" + (self?.audioRouteDescription() ?? "")
        }
        addButton("保存") { [weak self] in self?.saveScene() }
        addButton("清空") { [weak self] in self?.clearAll() }
    }

    private func addButton(_ title: String, _ action: @escaping () -> Void) {
        let b = UIButton(type: .system)
        b.setTitle(title, for: .normal)
        b.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        b.backgroundColor = Palette.teal.withAlphaComponent(0.92)
        b.setTitleColor(.black, for: .normal)
        b.layer.cornerRadius = 10
        b.addAction(UIAction { _ in action() }, for: .touchUpInside)
        row.addArrangedSubview(b)
    }

    // MARK: 唱片袋 UI

    private func rebuildInventory() {
        inventoryStrip.arrangedSubviews.forEach {
            inventoryStrip.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        emptyHint.isHidden = !collected.isEmpty

        for rec in collected {
            let color = Palette.recordColors[rec.melody % Palette.recordColors.count]
            let b = UIButton(type: .custom)
            b.backgroundColor = color
            b.layer.cornerRadius = 22
            b.layer.borderWidth = (rec.id == playingID) ? 4 : 2
            b.layer.borderColor = (rec.id == playingID)
                ? Palette.gold.cgColor
                : UIColor.white.withAlphaComponent(0.7).cgColor
            b.widthAnchor.constraint(equalToConstant: 44).isActive = true
            b.heightAnchor.constraint(equalToConstant: 44).isActive = true
            b.addAction(UIAction { [weak self] _ in
                self?.onInventoryTap(rec)
            }, for: .touchUpInside)
            inventoryStrip.addArrangedSubview(b)
        }
        updateHUD()
    }

    private func onInventoryTap(_ rec: OwnedRecord) {
        guard let gid = gramophoneID, let gAnchor = entityAnchors[gid] else {
            playSFX(.deny)
            status.text = "还没有留声机 —— 先放一台"
            return
        }
        guard let frame = arView.session.currentFrame else { return }
        let c = frame.camera.transform.columns.3
        let cameraPos = SIMD3<Float>(c.x, c.y, c.z)
        guard let gSpec = specByID[gid] else { return }
        let d = simd_distance(cameraPos, SIMD3<Float>(gSpec.x, gSpec.y, gSpec.z))
        guard d < 2.6 else {
            playSFX(.deny)
            status.text = String(format: "离留声机 %.1f 米，走近到 2.6 米内再操作", d)
            return
        }

        if rec.id == playingID {
            // 取下
            stopGramophone()
            status.text = "已把唱片从留声机上取下，放回唱片袋"
            playSFX(.pickup)
        } else {
            // 换片（正在播放的那张自动回袋）
            playRecord(rec, on: gAnchor)
            status.text = "▶︎ 换上第 \(rec.melody + 1) 首"
            playSFX(.swap)
        }
        rebuildInventory()
    }

    // MARK: 留声机播放

    private func playRecord(_ rec: OwnedRecord, on gAnchor: AnchorEntity) {
        // 先停旧的
        gramophoneController?.stop()
        recordOnDisc?.removeFromParent()
        recordOnDisc = nil

        // 唱片落到唱盘上
        let disc = SceneBuilder.makeRecord(melodyIndex: rec.melody, floating: false)
        disc.scale = SIMD3<Float>(repeating: 1.0)
        disc.position = SIMD3<Float>(0, 0.4905, 0)
        gAnchor.addChild(disc)
        recordOnDisc = disc

        playingID = rec.id

        do {
            let url = try MusicSynth.shared.wavURL(for: rec.melody)
            let res = try AudioFileResource.load(
                contentsOf: url,
                withName: "melody\(rec.melody)",
                inputMode: .spatial,
                loadingStrategy: .preload
            )
            gramophoneController = gAnchor.playAudio(res)
            gramophoneStartedAt = Date()
        } catch {
            status.text = "❌ 音频加载失败：\(error.localizedDescription)"
        }

        setGramophonePlaying(true)
    }

    private func stopGramophone() {
        gramophoneController?.stop()
        gramophoneController = nil
        gramophoneStartedAt = nil
        recordOnDisc?.removeFromParent()
        recordOnDisc = nil
        playingID = nil
        setGramophonePlaying(false)
    }

    private func setGramophonePlaying(_ on: Bool) {
        if let ring = ringEntity {
            ring.scale = SIMD3<Float>(repeating: 1)
        }
    }

    // MARK: 会话

    private func startSession() {
        arView.session.delegate = self
        arView.scene.addAnchor(cameraAnchor)
        runSession(initialMap: nil)
        startFrameUpdates()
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

    // MARK: 逐帧

    private func startFrameUpdates() {
        guard frameSub == nil else { return }
        frameSub = arView.scene.subscribe(to: SceneEvents.Update.self) { [weak self] event in
            self?.frameUpdate(dt: Float(event.deltaTime))
        }
    }

    private func frameUpdate(dt: Float) {
        timeAccum += dt

        // 播放中的唱片持续旋转（usdz 模型是合并网格，用唱片本体当转速指示）
        if playingID != nil, let rec = recordOnDisc, dt > 0 {
            let delta = simd_quatf(angle: dt * 5.5, axis: SIMD3<Float>(0, 1, 0))
            rec.orientation = simd_mul(delta, rec.orientation)
        }

        // 光环脉动
        if let ring = ringEntity {
            let s: Float = (playingID != nil) ? (1.0 + 0.05 * sin(timeAccum * 3.2)) : 1.0
            ring.scale = SIMD3<Float>(repeating: s)
        }

        // 音符飘出（从留声机上方）
        if playingID != nil, let gid = gramophoneID, let gAnchor = entityAnchors[gid] {
            noteAccum += dt
            if noteAccum > 0.30 {
                noteAccum = 0
                var p = gAnchor.position(relativeTo: nil)
                p.y += 1.40
                spawnNote(at: p)
            }
        }
        updateNotes(dt: dt)

        // 房间里的唱片：缓慢上下浮动 + 缓慢自转
        for (uuid, ent) in recordEntities {
            let phase = Float(abs(uuid.hashValue % 628)) / 100.0
            ent.position.y = SceneBuilder.recordFloatHeight
                + sin((timeAccum + phase) * 0.9) * 0.06
            if dt > 0 {
                let delta = simd_quatf(angle: dt * 0.5, axis: SIMD3<Float>(0, 1, 0))
                ent.orientation = simd_mul(delta, ent.orientation)
            }
        }

        // ---- 特效 ----
        let playing = playingID != nil

        // 五线谱：交替旋转 + 起伏 + 呼吸
        if !staffRings.isEmpty {
            for (i, ring) in staffRings.enumerated() {
                let idx = Float(i)
                let dir: Float = i % 2 == 0 ? 1 : -1
                if dt > 0 {
                    let d = simd_quatf(angle: dt * (0.20 + idx * 0.05) * dir,
                                       axis: SIMD3<Float>(0, 1, 0))
                    ring.orientation = simd_mul(d, ring.orientation)
                }
                ring.position.y = 0.008 + sin((timeAccum + idx * 0.7) * 1.1) * 0.02
                let s: Float = playing ? (1.0 + 0.025 * sin(timeAccum * 2.0 + idx)) : 0.88
                ring.scale = SIMD3<Float>(repeating: s)
            }
        }

        // 光柱：只在播放时出现并缓慢旋转
        if !rays.isEmpty {
            let spin = simd_quatf(angle: dt * 0.7, axis: SIMD3<Float>(0, 1, 0))
            for ray in rays {
                ray.isEnabled = playing
                if playing, dt > 0 {
                    ray.orientation = simd_mul(spin, ray.orientation)
                }
            }
        }

        // 星尘
        if playing, let gid = gramophoneID, let gAnchor = entityAnchors[gid] {
            sparksAccum += dt
            if sparksAccum > 0.09 {
                sparksAccum = 0
                spawnSpark(around: gAnchor,
                           color: currentMelody.map { Palette.recordColors[$0 % 3] } ?? Palette.teal)
            }
        }
        updateParticles(dt: dt)

        // 八音盒缩放
        for (uuid, model) in boxModels {
            let target = boxTargetScale[uuid] ?? 0.001
            let cur = model.scale.x
            if abs(target - cur) > 0.001 {
                let next = cur + (target - cur) * min(1.0, dt * 11.0)
                model.scale = SIMD3<Float>(repeating: next)
            }
        }

        // 距离逻辑 10Hz
        tickAccum += dt
        if tickAccum >= 0.1 {
            tickAccum = 0
            tick()
        }
    }

    // MARK: 音符特效

    private func spawnNote(at p: SIMD3<Float>) {
        let anchor = AnchorEntity(world: p)
        let melody = currentMelody ?? 0
        let note = SceneBuilder.makeNote(color: Palette.recordColors[melody % Palette.recordColors.count])
        note.orientation = simd_quatf(angle: Float.random(in: 0...(2 * .pi)), axis: SIMD3<Float>(0, 1, 0))
        anchor.addChild(note)
        arView.scene.addAnchor(anchor)
        notes.append(NoteFx(anchor: anchor, age: 0, phase: Float.random(in: 0...(2 * .pi)), origin: p))
    }

    private var currentMelody: Int? {
        guard let pid = playingID else { return nil }
        return collected.first(where: { $0.id == pid })?.melody
    }

    private func updateNotes(dt: Float) {
        guard !notes.isEmpty else { return }
        var i = notes.count - 1
        while i >= 0 {
            var n = notes[i]
            n.age += dt
            var p = n.origin
            p.y += n.age * 0.26
            p.x += sin(n.age * 2.1 + n.phase) * 0.04
            p.z += cos(n.age * 1.6 + n.phase) * 0.04
            n.anchor.position = p
            let shrink = max(0.001, 1.0 - max(0, n.age - 1.1) / 1.0)
            n.anchor.scale = SIMD3<Float>(repeating: shrink)
            notes[i] = n

            if n.age > 2.1 {
                arView.scene.removeAnchor(n.anchor)
                notes.remove(at: i)
            }
            i -= 1
        }
    }

    // MARK: 距离逻辑

    private func tick() {
        guard let frame = arView.session.currentFrame else { return }
        let c = frame.camera.transform.columns.3
        let cameraPos = SIMD3<Float>(c.x, c.y, c.z)
        let now = Date()
        var nearest: Float = 999

        // 八音盒
        for (uuid, _) in boxModels {
            guard let spec = specByID[uuid] else { continue }
            let d = simd_distance(cameraPos, SIMD3<Float>(spec.x, spec.y, spec.z))
            let controller = boxControllers[uuid]
            let wasAudible = boxAudible[uuid] ?? false

            // 音量按二次曲线衰减：5 米处归零，近处变化更明显
            if let anchor = entityAnchors[uuid] {
                let raw = max(0.0, min(1.0, (5.0 - d) / 5.0))
                var comp = anchor.spatialAudio ?? SpatialAudioComponent()
                comp.gain = Double(raw * raw)
                anchor.spatialAudio = comp
            }

            if d > 5.0 {
                if wasAudible { controller?.stop(); boxAudible[uuid] = false }
            } else if d < 4.7 {
                if !wasAudible {
                    controller?.play()
                    boxAudible[uuid] = true
                    boxRestartAt[uuid] = now
                } else if let t = boxRestartAt[uuid], now.timeIntervalSince(t) > 19.0 {
                    controller?.stop(); controller?.play()
                    boxRestartAt[uuid] = now
                }
            }

            let reveal = d < 2.2
            boxTargetScale[uuid] = reveal ? 1.0 : 0.001
            if d < 0.9 { nearest = min(nearest, d) }
        }

        // 房间里的唱片
        for spec in placed where spec.kind == "record" {
            let d = simd_distance(cameraPos, SIMD3<Float>(spec.x, spec.y, spec.z))
            if d < 1.5 { nearest = min(nearest, d) }
        }

        // 留声机循环重播
        if playingID != nil, let started = gramophoneStartedAt,
           Date().timeIntervalSince(started) > 18.0 {
            gramophoneController?.stop()
            gramophoneController?.play()
            gramophoneStartedAt = Date()
        }

        updateCrosshair(active: nearest < 900)
        updateHUD()
    }

    private func updateCrosshair(active: Bool) {
        guard active != crosshairActive else { return }
        crosshairActive = active
        crosshair.backgroundColor = active ? Palette.teal : UIColor.white.withAlphaComponent(0.75)
        crosshair.transform = active ? CGAffineTransform(scaleX: 2.2, y: 2.2) : .identity
    }

    // MARK: 粒子

    private func spawnSpark(around anchor: Entity, color: UIColor) {
        guard particles.count < 140 else { return }
        let a = Float.random(in: 0...(2 * .pi))
        let r = Float.random(in: 0.40...0.88)
        var p = anchor.position(relativeTo: nil)
        p.x += r * cos(a)
        p.z += r * sin(a)
        p.y += Float.random(in: 0.01...0.08)

        let holder = AnchorEntity(world: p)
        let e = Effects.spark(color: color, size: Float.random(in: 0.008...0.018))
        holder.addChild(e)
        arView.scene.addAnchor(holder)

        particles.append(Particle(
            anchor: holder, entity: e, age: 0,
            life: Float.random(in: 1.4...2.6),
            velocity: SIMD3<Float>(Float.random(in: -0.06...0.06),
                                   Float.random(in: 0.18...0.38),
                                   Float.random(in: -0.06...0.06)),
            spin: Float.random(in: -2...2)))
    }

    private func burst(at pos: SIMD3<Float>, color: UIColor, count: Int = 20) {
        for _ in 0..<count {
            guard particles.count < 170 else { return }
            let a = Float.random(in: 0...(2 * .pi))
            let v = Float.random(in: 0.5...1.2)
            let holder = AnchorEntity(world: pos)
            let e = Effects.spark(color: color, size: Float.random(in: 0.010...0.022))
            holder.addChild(e)
            arView.scene.addAnchor(holder)
            particles.append(Particle(
                anchor: holder, entity: e, age: 0,
                life: Float.random(in: 0.6...1.2),
                velocity: SIMD3<Float>(v * cos(a), Float.random(in: 0.2...0.9), v * sin(a)),
                spin: Float.random(in: -4...4)))
        }
    }

    private func updateParticles(dt: Float) {
        guard !particles.isEmpty else { return }
        var i = particles.count - 1
        while i >= 0 {
            var p = particles[i]
            p.age += dt
            let t = p.age / p.life
            if t >= 1 {
                arView.scene.removeAnchor(p.anchor)
                particles.remove(at: i)
                i -= 1
                continue
            }
            p.velocity.y -= dt * 0.35
            p.anchor.position += p.velocity * dt
            let s = max(0.001, 1.0 - t)
            p.entity.scale = SIMD3<Float>(repeating: s)
            if dt > 0 {
                let d = simd_quatf(angle: dt * p.spin, axis: SIMD3<Float>(0, 1, 0))
                p.entity.orientation = simd_mul(d, p.entity.orientation)
            }
            particles[i] = p
            i -= 1
        }
    }

    private func updateHUD() {
        let rec = placed.filter { $0.kind == "record" }.count
        let box = placed.filter { $0.kind == "musicbox" }.count
        let play = playingID == nil ? "静音" : "播放中"
        let text = "房间 \(rec) 张唱片 · \(box) 个八音盒 ｜ 袋中 \(collected.count) 张 ｜ \(play)"
        if text != lastHUDText {
            lastHUDText = text
            hud.text = text
        }
    }

    // MARK: 点击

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
            if spec.kind == "record" {
                pickUpRecord(spec: spec)
            } else if spec.kind == "musicbox" {
                collectBox(spec: spec)
            } else {
                status.text = "点下方唱片袋里的唱片来播放或换片"
            }
            return
        }

        // 兜底：按 3D 距离
        guard let frame = arView.session.currentFrame else { return }
        let c = frame.camera.transform.columns.3
        let cameraPos = SIMD3<Float>(c.x, c.y, c.z)

        let nearestRecord = placed
            .filter { $0.kind == "record" }
            .map { (spec: $0, dist: simd_distance(cameraPos, SIMD3<Float>($0.x, $0.y, $0.z))) }
            .filter { $0.dist < 2.2 }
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
        if let box = nearestBox { collectBox(spec: box.spec); return }
        if let rec = nearestRecord { pickUpRecord(spec: rec.spec); return }

        playSFX(.deny)
        status.text = "附近没有可交互的物件"
    }

    private func firstPlaneHit(at point: CGPoint) -> simd_float4x4? {
        arView.raycast(from: point, allowing: .estimatedPlane, alignment: .any).first?.worldTransform
    }

    // MARK: 放置

    private func placeGramophone(transform: simd_float4x4) {
        if placed.contains(where: { $0.kind == "gramophone" }) {
            status.text = "已经有一台留声机了（先点「清空」重来）"
            return
        }
        addAnchorEntity(kind: "gramophone", transform: transform, melodyIndex: 0)
        status.text = "留声机已放好。现在点「唱片」往房间里撒几张。"
    }

    private func placeRecord(transform: simd_float4x4) {
        let count = placed.filter { $0.kind == "record" }.count
        let melody = count % 3
        addAnchorEntity(kind: "record", transform: transform, melodyIndex: melody)
        status.text = "第 \(count + 1) 张唱片已放好（第 \(melody + 1) 首）。"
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
        arView.session.add(anchor: anchor)
    }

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

        if spec.kind == "gramophone" {
            gramophoneID = anchor.identifier

            // 代码生成的地面光环：不依赖模型内部结构，usdz 与程序化版都适用
            let ring = ModelEntity(
                mesh: .generateCylinder(height: 0.004, radius: 0.45),
                materials: [Palette.material(Palette.teal.withAlphaComponent(0.5),
                                             metallic: 0, roughness: 0.5)]
            )
            ring.position = SIMD3<Float>(0, 0.003, 0)
            model.addChild(ring)
            ringEntity = ring

            // 五线谱：5 条同心发光环
            let baseRadius: Float = 0.46
            for i in 0..<5 {
                let r = baseRadius + Float(i) * 0.085
                let ring = Effects.ring(radius: r, tube: 0.006,
                                        color: i % 2 == 0 ? Palette.teal : Palette.gold,
                                        intensity: 1.5)
                ring.position = SIMD3<Float>(0, 0.008, 0)
                model.addChild(ring)
                staffRings.append(ring)
            }

            // 光柱：喇叭周围一圈放射细杆
            for i in 0..<8 {
                let a = Float(i) / 8.0 * 2 * .pi
                let ray = Effects.ray(length: 0.42, radius: 0.008,
                                      color: Palette.teal)
                ray.position = SIMD3<Float>(0.30 * cos(a), 1.18, 0.30 * sin(a))
                ray.orientation = simd_quatf(angle: 0.6, axis: SIMD3<Float>(cos(a), 0, sin(a)))
                ray.isEnabled = false
                model.addChild(ray)
                rays.append(ray)
            }

            // 恢复上次播放中的唱片
            if let pid = playingID, let rec = collected.first(where: { $0.id == pid }) {
                playRecord(rec, on: anchorEntity)
            }
        }

        if spec.kind == "record" {
            recordEntities[anchor.identifier] = model
        }

        if spec.kind == "musicbox" {
            model.scale = SIMD3<Float>(repeating: 0.001)
            boxModels[anchor.identifier] = model
            boxAudible[anchor.identifier] = false
            boxTargetScale[anchor.identifier] = 0.001
            startBoxAudio(uuid: anchor.identifier, anchorEntity: anchorEntity)
        }
    }

    // MARK: 拾取 / 收集

    private func pickUpRecord(spec: PlacedObject) {
        guard let uuid = UUID(uuidString: spec.id) else { return }
        let burstPos = entityAnchors[uuid]?.position(relativeTo: nil) ?? SIMD3<Float>(0, 0, 0)

        if let ea = entityAnchors[uuid] { arView.scene.removeAnchor(ea) }
        if let aa = arAnchors[uuid] { arView.session.remove(anchor: aa) }
        entityAnchors.removeValue(forKey: uuid)
        arAnchors.removeValue(forKey: uuid)
        specByID.removeValue(forKey: uuid)
        placed.removeAll { $0.id == spec.id }

        recordEntities.removeValue(forKey: uuid)
        burst(at: burstPos, color: Palette.recordColors[spec.melodyIndex % 3])
        collected.append(OwnedRecord(id: UUID().uuidString, melody: spec.melodyIndex))
        rebuildInventory()
        playSFX(.pickup)
        status.text = "拾取了一张唱片（第 \(spec.melodyIndex + 1) 首）→ 已放进唱片袋\n走到留声机旁，点唱片袋里的它来播放"
    }

    private func collectBox(spec: PlacedObject) {
        guard let uuid = UUID(uuidString: spec.id) else { return }

        if let ea = entityAnchors[uuid] { arView.scene.removeAnchor(ea) }
        if let aa = arAnchors[uuid] { arView.session.remove(anchor: aa) }
        entityAnchors.removeValue(forKey: uuid)
        arAnchors.removeValue(forKey: uuid)
        specByID.removeValue(forKey: uuid)
        boxControllers.removeValue(forKey: uuid)
        boxModels.removeValue(forKey: uuid)
        boxRecealCleanup(uuid)
        placed.removeAll { $0.id == spec.id }
        collectedBoxes += 1

        let remaining = placed.filter { $0.kind == "musicbox" }.count
        playSFX(.collect)
        if remaining == 0 {
            status.text = "🎉 全部八音盒都找到了！（共 \(collectedBoxes) 个）"
        } else {
            status.text = "找到一个八音盒，还剩 \(remaining) 个"
        }
        updateHUD()
    }

    private func boxRecealCleanup(_ uuid: UUID) {
        boxAudible.removeValue(forKey: uuid)
        boxRestartAt.removeValue(forKey: uuid)
        boxTargetScale.removeValue(forKey: uuid)
    }

    // MARK: 八音盒音频

    private func startBoxAudio(uuid: UUID, anchorEntity: AnchorEntity) {
        do {
            let url = try MusicSynth.shared.wavURL(for: 3)
            let res = try AudioFileResource.load(
                contentsOf: url,
                withName: "melody3",
                inputMode: .spatial,
                loadingStrategy: .preload
            )
            let ctrl = anchorEntity.playAudio(res)
            ctrl.stop()
            boxControllers[uuid] = ctrl
        } catch {
            status.text = "❌ 八音盒音频加载失败：\(error.localizedDescription)"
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
        } catch { }
    }

    // MARK: 对象反查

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

                let spec = SceneSpec(
                    objects: self.placed,
                    collected: self.collected,
                    playingID: self.playingID
                )
                try JSONEncoder().encode(spec).write(to: self.specURL)

                let g = self.placed.filter { $0.kind == "gramophone" }.count
                let r = self.placed.filter { $0.kind == "record" }.count
                let b = self.placed.filter { $0.kind == "musicbox" }.count
                self.status.text = String(
                    format: "✅ 已保存 %.1f KB ｜ 留声机 %d · 房间唱片 %d · 八音盒 %d · 袋中 %d · 锚点 %d",
                    Double(mapData.count) / 1024.0, g, r, b, self.collected.count, map.anchors.count
                )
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
            let spec = try JSONDecoder().decode(SceneSpec.self, from: Data(contentsOf: specURL))

            clearAll(silent: true)
            placed = spec.objects
            collected = spec.collected ?? []
            playingID = spec.playingID
            for obj in spec.objects {
                if let uuid = UUID(uuidString: obj.id) { specByID[uuid] = obj }
            }
            rebuildInventory()

            runSession(initialMap: map)

            let g = placed.filter { $0.kind == "gramophone" }.count
            let r = placed.filter { $0.kind == "record" }.count
            let b = placed.filter { $0.kind == "musicbox" }.count
            status.text = "已载入：留声机 \(g) · 房间唱片 \(r) · 八音盒 \(b) · 袋中 \(collected.count)\n等待重定位…"
        } catch {
            status.text = "❌ 读取失败：\(error.localizedDescription)"
        }
    }

    private func clearAll(silent: Bool = false) {
        for (_, ea) in entityAnchors { arView.scene.removeAnchor(ea) }
        for (_, aa) in arAnchors { arView.session.remove(anchor: aa) }
        for n in notes { arView.scene.removeAnchor(n.anchor) }
        notes.removeAll()

        entityAnchors.removeAll()
        arAnchors.removeAll()
        specByID.removeAll()
        placed.removeAll()

        for p in particles { arView.scene.removeAnchor(p.anchor) }
        particles.removeAll()
        staffRings.removeAll()
        rays.removeAll()
        sparksAccum = 0

        recordEntities.removeAll()
        boxControllers.removeAll()
        boxModels.removeAll()
        boxAudible.removeAll()
        boxRestartAt.removeAll()
        boxTargetScale.removeAll()

        gramophoneController?.stop()
        gramophoneController = nil
        gramophoneStartedAt = nil
        recordOnDisc?.removeFromParent()
        recordOnDisc = nil
        turntable = nil
        hornEntity = nil
        ringEntity = nil
        gramophoneID = nil

        collected.removeAll()
        playingID = nil
        collectedBoxes = 0
        pending = nil
        rebuildInventory()

        if !silent { status.text = "已清空" }
    }
}

// MARK: - 会话委托

extension GameViewController: ARSessionDelegate {

    func session(_ session: ARSession, didAdd anchors: [ARAnchor]) {
        for anchor in anchors where specByID[anchor.identifier] != nil {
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
            case .initializing:          text = "tracking: ⏳ initializing（晃一晃设备）"
            case .excessiveMotion:       text = "tracking: ⚠️ 移动太快"
            case .insufficientFeatures:  text = "tracking: ⚠️ 特征点不足（别对着白墙）"
            case .relocalizing:          text = "tracking: ⚠️ 正在重定位（对准上次保存的区域）"
            @unknown default:            text = "tracking: ⚠️ \(reason)"
            }
        @unknown default:
            text = "tracking: 未知"
        }
        DispatchQueue.main.async { [weak self] in
            self?.status.text = text
        }
    }
}
