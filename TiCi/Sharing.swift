import SwiftUI
import UIKit
import CoreImage.CIFilterBuiltins

struct ShareItems: Identifiable {
    let id = UUID()
    let items: [Any]
}

struct ActivitySheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

enum AppSharing {
    static var storeURL: URL? {
        guard let id = Bundle.main.object(forInfoDictionaryKey: "APP_STORE_ID") as? String,
              !id.isEmpty, id.allSatisfy(\.isNumber) else { return nil }
        return URL(string: "https://apps.apple.com/app/id" + id)
    }
    static func exportFile(name: String, ext: String, data: Data) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("TiCiExports", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let allowed = name.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) && !"/\\:".unicodeScalars.contains($0) }
        let name = String(String.UnicodeScalarView(allowed)).prefix(60)
        let url = directory.appendingPathComponent(name.isEmpty ? L("稿件") : String(name)).appendingPathExtension(ext)
        try data.write(to: url, options: .atomic)
        return url
    }

    static func textFile(_ script: Script, rich: Bool = false) throws -> URL {
        let data = rich ? try RichScriptText.rtf(RichScriptText.attributed(script)) : Data(script.body.utf8)
        return try exportFile(name: script.title, ext: rich ? "rtf" : "txt", data: data)
    }

    static func caption(_ topics: String, code: String? = nil) -> String {
        [topics, code, storeURL?.absoluteString].compactMap { $0 }.joined(separator: "\n")
    }

    static func qrCode(_ url: URL) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(url.absoluteString.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage,
              let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: image)
    }
}

struct ShareArtwork: View {
    let title: String
    let detail: String
    let symbol: String
    let topics: String
    var importURL: URL?
    var metric: Int?
    var style: PortablePromptStyle?

    var body: some View {
        GeometryReader { geometry in
            let scale = geometry.size.width / 360
            VStack(alignment: .leading, spacing: 16 * scale) {
                Label(L("提词器"), systemImage: symbol)
                    .font(.system(size: 17 * scale, weight: .semibold)).foregroundStyle(Design.amber)
                Text(title).font(.system(size: 30 * scale, weight: .bold)).lineLimit(2)
                Text(detail).font(.system(size: 17 * scale)).lineLimit(4)
                    .foregroundStyle(Design.warmWhite.opacity(0.8))
                if let metric {
                    HStack(alignment: .firstTextBaseline, spacing: 8 * scale) {
                        Text(String(metric)).font(.system(size: 62 * scale, weight: .bold, design: .rounded)).monospacedDigit()
                        Text(L("分钟")).font(.system(size: 17 * scale))
                    }.foregroundStyle(Design.amber)
                }
                if let style {
                    let preview = style.applied(to: PromptSettings())
                    Text(L("让表达\n更自然")).font(.system(size: preview.fontSize * 0.7 * scale, weight: .semibold))
                        .lineSpacing(preview.lineSpacing * 0.5 * scale)
                        .scaleEffect(x: preview.mirrorHorizontal ? -1 : 1, y: preview.mirrorVertical ? -1 : 1)
                        .foregroundStyle(Color(uiColor: Design.promptColor(preview.textColor)))
                }
                Spacer(minLength: 0)
                Text(topics).font(.system(size: 13 * scale)).foregroundStyle(Design.amber).lineLimit(2)
                Rectangle().fill(LinearGradient(colors: [Design.amber, .white.opacity(0.1)], startPoint: .leading, endPoint: .trailing))
                    .frame(height: scale)
                HStack(spacing: 18 * scale) {
                    if let url = AppSharing.storeURL { qr(url, title: L("下载"), scale: scale) }
                    if let importURL { qr(importURL, title: L("导入作品"), scale: scale) }
                }
            }
            .padding(27 * scale).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .foregroundStyle(Design.warmWhite)
            .background(LinearGradient(colors: [Color(hex: 0x402F20), Design.ink], startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(Rectangle().strokeBorder(Design.amber.opacity(0.6), lineWidth: scale))
        }.aspectRatio(0.8, contentMode: .fit)
    }

    private func qr(_ url: URL, title: String, scale: Double) -> some View {
        VStack(spacing: 5 * scale) {
            if let image = AppSharing.qrCode(url) {
                Image(uiImage: image).interpolation(.none).resizable().frame(width: 80 * scale, height: 80 * scale)
                    .padding(8 * scale).background(.white)
            }
            Text(title).font(.system(size: 11 * scale))
        }
    }

    @MainActor func render() -> UIImage? {
        let renderer = ImageRenderer(content: frame(width: 1080, height: 1350))
        renderer.scale = 1
        return renderer.uiImage
    }
}
