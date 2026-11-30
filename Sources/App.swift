import SwiftUI
import UIKit

@main
struct GameApp: App {
    // 必须写 SwiftUI.Scene：RealityKit 里也有 Scene，同时 import 两库会歧义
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
