import SwiftUI
import StoreKit
import UIKit

@MainActor
final class CoreReview: ObservableObject {
    static let shared = CoreReview()

    @Published private(set) var pending: Bool
    private let gate: ReviewGate

    private init() {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let gate = ReviewGate(version: version, isSimulated: Demo.enabled)
        self.gate = gate
        pending = gate.isReady
    }

    func record(id: String, at date: Date = .now) {
        gate.record(id: id, at: date)
        pending = gate.isReady
    }

    func requestIfReady(when idle: Bool) {
        let active = UIApplication.shared.applicationState == .active
        let requested = gate.requestIfReady(when: idle && active) {
            guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.session.role == .windowApplication && $0.activationState == .foregroundActive }),
                  let root = scene.windows.first(where: \.isKeyWindow)?.rootViewController,
                  root.presentedViewController == nil else { return false }
            SKStoreReviewController.requestReview(in: scene)
            return true
        }
        if requested { pending = false }
    }
}

@MainActor
private struct CoreReviewModifier: ViewModifier {
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var review = CoreReview.shared
    let eligible: Bool

    private var ready: Bool { eligible && phase == .active && review.pending }

    func body(content: Content) -> some View {
        content.task(id: ready) {
            guard ready else { return }
            do { try await Task.sleep(for: .milliseconds(800)) } catch { return }
            guard !Task.isCancelled, ready else { return }
            review.requestIfReady(when: ready)
        }
    }
}

extension View {
    @MainActor
    func reviewAfterCoreAction(when eligible: Bool) -> some View {
        modifier(CoreReviewModifier(eligible: eligible))
    }
}
