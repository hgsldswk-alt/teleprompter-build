import SwiftUI
import UIKit

@MainActor
final class ExternalPrompt: ObservableObject {
    static let shared = ExternalPrompt()
    struct Snapshot {
        let text: String
        let offset: Int
        let settings: PromptSettings
    }
    @Published var snapshot: Snapshot?
    @Published private(set) var screens: Set<String> = []

    func connect(_ scene: UIScene) { screens.insert(scene.session.persistentIdentifier) }
    func disconnect(_ scene: UIScene) { screens.remove(scene.session.persistentIdentifier) }
}

@MainActor
final class PromptDisplayDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: ExternalPromptView(output: .shared))
        self.window = window
        window.makeKeyAndVisible()
        ExternalPrompt.shared.connect(scene)
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        window = nil
        ExternalPrompt.shared.disconnect(scene)
    }
}

#if compiler(>=6.4)
@available(iOS 27.0, *)
struct ExternalPromptAccessory: UIViewControllerRepresentable {
    final class Controller: UIViewController {
        var registration: UISceneAccessoryRegistration?
        override func viewDidLoad() {
            super.viewDidLoad()
            let configuration = UISceneConfiguration()
            configuration.delegateClass = PromptDisplayDelegate.self
            registration = registerSceneAccessory(.externalNonInteractive(sceneConfiguration: configuration))
            view.isUserInteractionEnabled = false
        }
    }

    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}
}
#endif

struct ExternalPromptView: View {
    @ObservedObject var output: ExternalPrompt
    var body: some View {
        ZStack {
            Design.ink.ignoresSafeArea()
            if let snapshot = output.snapshot {
                PrompterTextView(text: snapshot.text, tokens: [], settings: snapshot.settings, running: false, targetOffset: snapshot.offset,
                                 onManualSeek: { _ in }, onProgress: { _ in }, onTap: {})
                    .allowsHitTesting(false)
            }
        }
    }
}
