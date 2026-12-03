import SwiftUI

struct CameraGrid: View {
    let mode: String
    var body: some View {
        Canvas { context, size in
            var path = Path()
            switch mode {
            case "thirds":
                for fraction in [1.0 / 3, 2.0 / 3] {
                    path.move(to: CGPoint(x: size.width * fraction, y: 0))
                    path.addLine(to: CGPoint(x: size.width * fraction, y: size.height))
                    path.move(to: CGPoint(x: 0, y: size.height * fraction))
                    path.addLine(to: CGPoint(x: size.width, y: size.height * fraction))
                }
            case "center":
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                path.move(to: CGPoint(x: center.x - 24, y: center.y))
                path.addLine(to: CGPoint(x: center.x + 24, y: center.y))
                path.move(to: CGPoint(x: center.x, y: center.y - 24))
                path.addLine(to: CGPoint(x: center.x, y: center.y + 24))
            case "safe":
                path.addRect(CGRect(origin: .zero, size: size).insetBy(dx: size.width * 0.08, dy: size.height * 0.12))
            default: break
            }
            context.stroke(path, with: .color(.white.opacity(0.55)), lineWidth: 1)
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
