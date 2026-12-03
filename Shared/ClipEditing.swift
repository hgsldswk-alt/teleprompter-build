import Foundation
import CoreGraphics

enum ClipAspect: String, CaseIterable {
    case landscape = "16:9", portrait = "9:16", square = "1:1"

    private var units: CGSize {
        switch self {
        case .landscape: return CGSize(width: 16, height: 9)
        case .portrait: return CGSize(width: 9, height: 16)
        case .square: return CGSize(width: 1, height: 1)
        }
    }

    func centered(in source: CGSize) -> CGRect {
        let scale = floor(min(source.width / units.width, source.height / units.height) / 2) * 2
        let width = units.width * scale
        let height = units.height * scale
        return CGRect(x: (source.width - width) / 2, y: (source.height - height) / 2, width: width, height: height)
    }
}

struct ClipEdit: Equatable {
    var start: Double
    var end: Double
    var aspect: ClipAspect

    func bounded(by duration: Double) -> ClosedRange<Double>? {
        guard duration.isFinite, start.isFinite, end.isFinite,
              duration > 0, start >= 0, end <= duration + 0.05, end > start,
              min(end, duration) - start >= min(0.2, duration) else { return nil }
        return start...min(end, duration)
    }
}

struct CaptionCue: Equatable, Identifiable {
    let start: Double
    let end: Double
    let text: String
    var id: Double { start }

    static func srt(_ cues: [Self]) -> String {
        let valid = cues.filter { $0.start.isFinite && $0.end.isFinite && $0.start >= 0 && $0.end > $0.start && $0.end < 86400 * 7 }
            .sorted { $0.start < $1.start }
        return valid.enumerated().map { index, cue in
            let text = cue.text.components(separatedBy: .newlines).filter { !$0.isEmpty }.joined(separator: "\n")
            return "\(index + 1)\n\(timestamp(cue.start)) --> \(timestamp(cue.end))\n\(text)\n"
        }.joined(separator: "\n")
    }

    private static func timestamp(_ seconds: Double) -> String {
        let value = Int((seconds * 1000).rounded())
        return String(format: "%02d:%02d:%02d,%03d", value / 3600000, value / 60000 % 60, value / 1000 % 60, value % 1000)
    }
}
