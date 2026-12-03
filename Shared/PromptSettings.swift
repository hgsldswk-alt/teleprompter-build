import Foundation
import Combine

enum ScrollMode: String, Codable, CaseIterable { case voice, constant, manual }
enum PromptColor: String, Codable, CaseIterable { case warmWhite, white, amber, green }

struct PromptSettings: Codable, Equatable {
    var fontSize: Double = 34
    var lineSpacing: Double = 12
    var heightRatio: Double = 0.48
    var margin: Double = 24
    var textColor: PromptColor = .warmWhite
    var backgroundOpacity: Double = 0.72
    var mirrorHorizontal = false
    var mirrorVertical = false
    var countdown = true
    var scrollMode: ScrollMode = .voice
    var speed: Double = 1
    var chineseRate: Double = 220
    var englishRate: Double = 140
    var recognitionLanguage: String = "auto"
    var cameraMode = false
    var recordingQuality = "hd30"
    var remoteEnabled = true
    var targetSeconds = 0
    var paged = false
    var recordingCountdown = 3
    var stopAtEnd = false
    var guide: ReadingGuide = .line
    var guidePosition = 0.25
    var leftMargin: Double?
    var rightMargin: Double?
    var externalMirror = false
    var grid = "off"

    func readingPosition(mirrored: Bool) -> Double { mirrored ? 1 - guidePosition : guidePosition }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case fontSize, lineSpacing, heightRatio, margin, textColor, backgroundOpacity
        case mirrorHorizontal, mirrorVertical, countdown, scrollMode, speed
        case chineseRate, englishRate, recognitionLanguage, cameraMode, recordingQuality, remoteEnabled
        case targetSeconds, paged, recordingCountdown, stopAtEnd, guide, guidePosition
        case leftMargin, rightMargin, externalMirror, grid
    }

    init() {}

    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fontSize = try c.decodeIfPresent(Double.self, forKey: .fontSize) ?? fontSize
        lineSpacing = try c.decodeIfPresent(Double.self, forKey: .lineSpacing) ?? lineSpacing
        heightRatio = try c.decodeIfPresent(Double.self, forKey: .heightRatio) ?? heightRatio
        margin = try c.decodeIfPresent(Double.self, forKey: .margin) ?? margin
        textColor = try c.decodeIfPresent(PromptColor.self, forKey: .textColor) ?? textColor
        backgroundOpacity = try c.decodeIfPresent(Double.self, forKey: .backgroundOpacity) ?? backgroundOpacity
        mirrorHorizontal = try c.decodeIfPresent(Bool.self, forKey: .mirrorHorizontal) ?? mirrorHorizontal
        mirrorVertical = try c.decodeIfPresent(Bool.self, forKey: .mirrorVertical) ?? mirrorVertical
        countdown = try c.decodeIfPresent(Bool.self, forKey: .countdown) ?? countdown
        scrollMode = try c.decodeIfPresent(ScrollMode.self, forKey: .scrollMode) ?? scrollMode
        speed = try c.decodeIfPresent(Double.self, forKey: .speed) ?? speed
        chineseRate = try c.decodeIfPresent(Double.self, forKey: .chineseRate) ?? chineseRate
        englishRate = try c.decodeIfPresent(Double.self, forKey: .englishRate) ?? englishRate
        recognitionLanguage = try c.decodeIfPresent(String.self, forKey: .recognitionLanguage) ?? recognitionLanguage
        cameraMode = try c.decodeIfPresent(Bool.self, forKey: .cameraMode) ?? cameraMode
        recordingQuality = try c.decodeIfPresent(String.self, forKey: .recordingQuality) ?? recordingQuality
        remoteEnabled = try c.decodeIfPresent(Bool.self, forKey: .remoteEnabled) ?? remoteEnabled
        targetSeconds = try c.decodeIfPresent(Int.self, forKey: .targetSeconds) ?? 0
        paged = try c.decodeIfPresent(Bool.self, forKey: .paged) ?? false
        recordingCountdown = try c.decodeIfPresent(Int.self, forKey: .recordingCountdown) ?? (countdown ? 3 : 0)
        stopAtEnd = try c.decodeIfPresent(Bool.self, forKey: .stopAtEnd) ?? false
        guide = try c.decodeIfPresent(ReadingGuide.self, forKey: .guide) ?? .line
        guidePosition = try c.decodeIfPresent(Double.self, forKey: .guidePosition) ?? 0.25
        leftMargin = try c.decodeIfPresent(Double.self, forKey: .leftMargin)
        rightMargin = try c.decodeIfPresent(Double.self, forKey: .rightMargin)
        externalMirror = try c.decodeIfPresent(Bool.self, forKey: .externalMirror) ?? false
        grid = try c.decodeIfPresent(String.self, forKey: .grid) ?? "off"
        clamp()
    }

    mutating func clamp() {
        fontSize = finite(fontSize, 22...72, 34)
        lineSpacing = finite(lineSpacing, 0...36, 12)
        heightRatio = finite(heightRatio, 0.25...0.85, 0.48)
        margin = finite(margin, 8...80, 24)
        backgroundOpacity = finite(backgroundOpacity, 0...1, 0.72)
        speed = finite(speed, 0.5...2, 1)
        chineseRate = finite(chineseRate, 60...600, 220)
        englishRate = finite(englishRate, 60...350, 140)
        targetSeconds = min(7200, max(0, targetSeconds))
        recordingCountdown = min(10, max(0, recordingCountdown))
        guidePosition = finite(guidePosition, 0.12...0.75, 0.25)
        leftMargin = leftMargin.map { finite($0, 8...80, margin) }
        rightMargin = rightMargin.map { finite($0, 8...80, margin) }
    }

    private func finite(_ value: Double, _ range: ClosedRange<Double>, _ fallback: Double) -> Double {
        value.isFinite ? min(range.upperBound, max(range.lowerBound, value)) : fallback
    }
}

final class SettingsStore: ObservableObject {
    private let defaults: UserDefaults
    @Published var remoteBindings: RemoteBindings {
        didSet {
            if let data = try? JSONEncoder().encode(remoteBindings) { defaults.set(data, forKey: "remoteBindings") }
        }
    }
    @Published var value: PromptSettings {
        didSet {
            if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: "promptSettings") }
        }
    }
    @Published private(set) var sharedStyle: PortablePromptStyle?

    func applyPortableStyle(_ style: PortablePromptStyle) {
        if let data = try? JSONEncoder().encode(style) { defaults.set(data, forKey: "appliedSharedStyle") }
        sharedStyle = style
        value = style.applied(to: value)
    }

    var showMilestonePrompts: Bool {
        get { defaults.object(forKey: "showMilestonePrompts") as? Bool ?? true }
        set { objectWillChange.send(); defaults.set(newValue, forKey: "showMilestonePrompts") }
    }

    var firstPromptCardPending: Bool {
        get { defaults.bool(forKey: "firstPromptCardPending") }
        set { defaults.set(newValue, forKey: "firstPromptCardPending") }
    }

    func completeFirstPrompt() {
        guard !defaults.bool(forKey: "didCompletePrompt") else { return }
        defaults.set(true, forKey: "didCompletePrompt")
        firstPromptCardPending = showMilestonePrompts
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        remoteBindings = defaults.data(forKey: "remoteBindings").flatMap { try? JSONDecoder().decode(RemoteBindings.self, from: $0) } ?? RemoteBindings()
        sharedStyle = defaults.data(forKey: "appliedSharedStyle").flatMap { try? JSONDecoder().decode(PortablePromptStyle.self, from: $0) }
        value = defaults.data(forKey: "promptSettings").flatMap { try? JSONDecoder().decode(PromptSettings.self, from: $0) } ?? PromptSettings()
    }
}
