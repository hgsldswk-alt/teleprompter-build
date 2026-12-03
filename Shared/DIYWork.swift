import Foundation
import Combine

enum DIYKind: String, Codable, CaseIterable { case template, style }

struct PortablePromptStyle: Codable, Equatable {
    private var parameters: PromptSettings

    init(_ settings: PromptSettings) {
        var portable = Self.copy(settings, into: PromptSettings())
        portable.clamp()
        parameters = portable
    }

    func applied(to settings: PromptSettings) -> PromptSettings {
        var sanitized = parameters
        sanitized.clamp()
        return Self.copy(sanitized, into: settings)
    }

    private static func copy(_ value: PromptSettings, into settings: PromptSettings) -> PromptSettings {
        var result = settings
        result.fontSize = value.fontSize
        result.lineSpacing = value.lineSpacing
        result.heightRatio = value.heightRatio
        result.margin = value.margin
        result.leftMargin = value.leftMargin
        result.rightMargin = value.rightMargin
        result.textColor = value.textColor
        result.backgroundOpacity = value.backgroundOpacity
        result.mirrorHorizontal = value.mirrorHorizontal
        result.mirrorVertical = value.mirrorVertical
        result.speed = value.speed
        result.targetSeconds = value.targetSeconds
        result.paged = value.paged
        result.countdown = value.countdown
        result.recordingCountdown = value.recordingCountdown
        result.guide = value.guide
        result.guidePosition = value.guidePosition
        return result
    }

    init(from decoder: Decoder) throws { self.init(try PromptSettings(from: decoder)) }
    func encode(to encoder: Encoder) throws { try parameters.encode(to: encoder) }
}

struct DIYWork: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var kind: DIYKind
    var body: String?
    var cues: [ScriptCue]?
    var targetSeconds: Int?
    var style: PortablePromptStyle?
    var received = false

    func shareCopy(publicName: String, includeText: Bool) -> Self {
        var copy = self
        copy.name = publicName
        if kind == .template, !includeText {
            let count = body.map { ReadingPlan.paragraphs($0).count } ?? 0
            copy.body = (0..<count).map { "{{\($0 + 1)}}" }.joined(separator: "\n\n")
            copy.cues = cues?.map { ScriptCue(paragraph: $0.paragraph, kind: $0.kind, text: "") }
        }
        copy.received = false
        return copy
    }

    func newScript() -> Script {
        var script = Script(title: name, body: body ?? "")
        script.cues = cues ?? []
        return script
    }
}

enum DIYTransferError: LocalizedError {
    case invalid, newer, tooLarge

    var errorDescription: String? {
        switch self {
        case .invalid: return L("无法打开作品，请重新获取文件或完整口令。")
        case .newer: return L("这个作品需要更新提词器后导入。")
        case .tooLarge: return L("作品文件过大。")
        }
    }
}

enum DIYTransfer {
    static let fileExtension = "ticiprompt"
    static let fileType = "com.hgsldswk.teleprompter.work"
    static let marker = "TICIWORK1."
    static let maxBytes = 128 * 1024

    private struct Header: Decodable { let version: Int }
    private struct Package: Codable { let version: Int; let work: DIYWork }

    static func encode(_ work: DIYWork) throws -> Data {
        let data = try JSONEncoder().encode(Package(version: 1, work: work))
        guard data.count <= maxBytes else { throw DIYTransferError.tooLarge }
        return data
    }

    static func decode(_ data: Data) throws -> DIYWork {
        guard data.count <= maxBytes else { throw DIYTransferError.tooLarge }
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(Header.self, from: data), header.version >= 1 else { throw DIYTransferError.invalid }
        guard header.version == 1 else { throw DIYTransferError.newer }
        guard var work = try? decoder.decode(Package.self, from: data).work else { throw DIYTransferError.invalid }
        work.name = String(work.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        guard !work.name.isEmpty else { throw DIYTransferError.invalid }
        if work.kind == .template {
            guard let body = work.body, !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw DIYTransferError.invalid }
            let count = ReadingPlan.paragraphs(body).count
            work.cues = work.cues?.filter { (0..<count).contains($0.paragraph) }
            work.targetSeconds = work.targetSeconds.map { min(7200, max(0, $0)) }
            work.style = nil
        } else {
            guard work.style != nil else { throw DIYTransferError.invalid }
            work.body = nil
            work.cues = nil
            work.targetSeconds = nil
        }
        work.id = UUID()
        work.received = true
        return work
    }

    static func code(_ data: Data) -> String? {
        guard let packed = ShareCode.pack(data) else { return nil }
        let value = packed.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        let code = marker + value
        return code.count <= 1400 ? code : nil
    }

    static func decodeCode(in text: String) throws -> DIYWork? {
        guard let markerRange = text.range(of: marker) else { return nil }
        let token = text[markerRange.upperBound...].prefix { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
        guard !token.isEmpty, token.count <= maxBytes * 2 else { throw DIYTransferError.invalid }
        var base64 = token.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let packed = Data(base64Encoded: base64), let data = ShareCode.unpack(packed) else { throw DIYTransferError.invalid }
        return try decode(data)
    }

    static func read(_ url: URL) throws -> DIYWork {
        if url.scheme == "ticiprompt", url.host == "import" {
            guard let work = try decodeCode(in: url.lastPathComponent) else { throw DIYTransferError.invalid }
            return work
        }
        guard url.isFileURL, url.pathExtension.lowercased() == fileExtension else { throw DIYTransferError.invalid }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= maxBytes else { throw DIYTransferError.tooLarge }
        return try decode(Data(contentsOf: url, options: .mappedIfSafe))
    }
}

@MainActor
final class DIYStore: ObservableObject {
    @Published private(set) var works: [DIYWork]
    private let file: URL
    let loadIssue: Error?

    init(directory: URL) {
        file = directory.appendingPathComponent("works.json")
        do {
            works = FileManager.default.fileExists(atPath: file.path) ? try JSONDecoder().decode([DIYWork].self, from: Data(contentsOf: file)) : []
            loadIssue = nil
        } catch {
            works = []
            loadIssue = error
        }
    }

    func add(_ work: DIYWork) throws {
        var work = work
        if works.contains(where: { $0.id == work.id }) { work.id = UUID() }
        try commit([work] + works)
    }

    func remove(_ work: DIYWork) throws { try commit(works.filter { $0.id != work.id }) }

    private func commit(_ next: [DIYWork]) throws {
        if let loadIssue { throw loadIssue }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(next).write(to: file, options: .atomic)
        works = next
    }
}
