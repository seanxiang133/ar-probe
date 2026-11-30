// ============================================================
// AR 办公室小游戏 · M0 探针（真 Xcode 构建版）
//
// 与 Swift Playgrounds 版的差异：
//   · 去掉了显式 environment.background 设置（默认就是相机画面，
//     显式设置反而可能因 SDK 版本不同而编译失败）
//   · 走真实的 App 生命周期与 Info.plist，相机权限是正规声明的
// ============================================================

import SwiftUI
import UIKit
import ARKit
import RealityKit

// MARK: - App 入口

@main
struct ProbeApp: App {
    // 必须写 SwiftUI.Scene：RealityKit 里也有 Scene，同时 import 两库会歧义
    var body: some SwiftUI.Scene {
        WindowGroup {
            ProbeHost()
                .ignoresSafeArea()
        }
    }
}

struct ProbeHost: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> MinimalProbeVC {
        MinimalProbeVC()
    }
    func updateUIViewController(_ vc: MinimalProbeVC, context: Context) {}
}

// MARK: - 唯一的 AR 控制器

final class MinimalProbeVC: UIViewController {

    private let arView = ARView(frame: .zero)
    private let status = UILabel()
    private let row = UIStackView()

    private var meshDebugOn = false
    private var occlusionOn = true

    private var worldMapURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("office.arexperience")
    }

    override var prefersStatusBarHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        buildLayout()
        startSession()
        buildButtons()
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
        status.text = "启动中…"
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

    // MARK: 会话（全程只启动一次）

    private func startSession() {
        arView.session.delegate = self

        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal, .vertical]
        config.environmentTexturing = .automatic

        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            config.sceneReconstruction = .mesh
            arView.environment.sceneUnderstanding.options.insert(.occlusion)
        }
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            config.frameSemantics.insert(.sceneDepth)
        }

        arView.session.run(config, options: [.resetTracking, .removeExistingAnchors])

        // 正前方方块：确认渲染
        let anchor = AnchorEntity(.camera)
        let box = ModelEntity(
            mesh: .generateBox(width: 0.12, height: 0.12, depth: 0.12, cornerRadius: 0.012),
            materials: [SimpleMaterial(color: .systemTeal, isMetallic: false)]
        )
        box.position = SIMD3<Float>(0, 0, -1.2)
        anchor.addChild(box)
        arView.scene.addAnchor(anchor)

        // 地面大方块：确认遮挡
        let floorAnchor = AnchorEntity(world: SIMD3<Float>(0, -0.5, -2.0))
        let slab = ModelEntity(
            mesh: .generateBox(width: 0.8, height: 0.8, depth: 0.8, cornerRadius: 0.02),
            materials: [SimpleMaterial(color: .systemPink, isMetallic: false)]
        )
        floorAnchor.addChild(slab)
        arView.scene.addAnchor(floorAnchor)

        updateBanner()
    }

    // MARK: 按钮

    private func buildButtons() {
        addButton("保存地图") { [weak self] in self?.saveWorldMap() }
        addButton("重定位") { [weak self] in self?.loadWorldMap() }
        addButton("网格") { [weak self] in self?.toggleMesh() }
        addButton("遮挡") { [weak self] in self?.toggleOcclusion() }
    }

    private func addButton(_ title: String, _ action: @escaping () -> Void) {
        let b = UIButton(type: .system)
        b.setTitle(title, for: .normal)
        b.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        b.backgroundColor = UIColor.systemTeal.withAlphaComponent(0.85)
        b.setTitleColor(.black, for: .normal)
        b.layer.cornerRadius = 10
        b.addAction(UIAction { _ in action() }, for: .touchUpInside)
        row.addArrangedSubview(b)
    }

    private func toggleMesh() {
        meshDebugOn.toggle()
        var options: ARView.DebugOptions = []
        if meshDebugOn { options.insert(.showSceneUnderstanding) }
        arView.debugOptions = options
        status.text = meshDebugOn
            ? "网格：开 —— 找找有没有彩色网格面贴在真实表面上"
            : "网格：关"
    }

    private func toggleOcclusion() {
        occlusionOn.toggle()
        if occlusionOn {
            arView.environment.sceneUnderstanding.options.insert(.occlusion)
            status.text = "遮挡：开 —— 粉色方块应被真实物体挡住"
        } else {
            arView.environment.sceneUnderstanding.options.remove(.occlusion)
            status.text = "遮挡：关 —— 粉色方块应永远浮在最前"
        }
    }

    // MARK: 世界地图

    private func saveWorldMap() {
        status.text = "正在抓取世界地图…"
        arView.session.getCurrentWorldMap { [weak self] map, error in
            guard let self = self else { return }
            guard let map = map else {
                self.status.text = "❌ 取地图失败：\(error?.localizedDescription ?? "未知")"
                return
            }
            do {
                let data = try NSKeyedArchiver.archivedData(
                    withRootObject: map,
                    requiringSecureCoding: true
                )
                try data.write(to: self.worldMapURL)
                let kb = Double(data.count) / 1024.0
                self.status.text = String(format: "✅ 保存成功 %.1f KB", kb)
                    + " ｜ 锚点 \(map.anchors.count)\n再点「重定位」看能否回到 normal"
            } catch {
                self.status.text = "❌ 写入失败：\(error.localizedDescription)"
            }
        }
    }

    private func loadWorldMap() {
        do {
            let data = try Data(contentsOf: worldMapURL)
            guard let map = try NSKeyedUnarchiver.unarchivedObject(
                ofClass: ARWorldMap.self,
                from: data
            ) else {
                status.text = "❌ 反序列化失败"
                return
            }
            let config = ARWorldTrackingConfiguration()
            config.planeDetection = [.horizontal, .vertical]
            config.environmentTexturing = .automatic
            config.initialWorldMap = map
            if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
                config.sceneReconstruction = .mesh
            }
            arView.session.run(config, options: [.resetTracking, .removeExistingAnchors])
            status.text = "已用存档重定位…\n看 tracking 能否回到 normal"
        } catch {
            status.text = "❌ 读取失败：\(error.localizedDescription)"
        }
    }

    // MARK: 能力提示

    private func updateBanner() {
        let mesh = ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh)
        let depth = ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth)
        let people = ARWorldTrackingConfiguration.supportsFrameSemantics(.personSegmentationWithDepth)
        let lidar = mesh ? "✅" : "❌"
        let dep = depth ? "✅" : "❌"
        let ppl = people ? "✅" : "❌"
        status.text = "设备能力：LiDAR \(lidar)  深度 \(dep)  人物遮挡 \(ppl)\n等待 tracking…"
    }
}

// MARK: - 追踪状态

extension MinimalProbeVC: ARSessionDelegate {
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
