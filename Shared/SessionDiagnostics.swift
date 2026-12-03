import Foundation

struct RecordingAudioReport: Codable {
    enum Status: String, Codable, Equatable {
        case awaitingSamples, captured, silent, failed
    }
    enum Failure: String, Codable {
        case noSamples, noSignal, cannotAddTrack, appendFailed, samplesStopped, missingTrack
    }

    var status: Status
    var route: [String] = []
    var firstSampleSeconds: Double?
    var failure: Failure?

    static func allowsSettlement(_ report: Self?, hasAudioTrack: Bool) -> Bool {
        guard let report else { return true }
        switch report.status {
        case .silent: return true
        case .captured:
            guard let first = report.firstSampleSeconds else { return false }
            return hasAudioTrack && first.isFinite && first >= 0
        case .awaitingSamples, .failed: return false
        }
    }

    mutating func fail(_ reason: Failure) {
        status = .failed
        if failure == nil { failure = reason }
    }
}

enum RecordingSpace {
    static let reserve: Int64 = 128 * 1_024 * 1_024

    static func bytesPerMinute(videoBitrate: Int) -> Int64 {
        Int64(Double(videoBitrate + 128_000) / 8 * 60 * 1.15)
    }

    static func minutes(available: Int64, videoBitrate: Int, watermark: Bool) -> Int {
        let copies: Int64 = watermark ? 3 : 2
        return Int(max(0, available - reserve) / (bytesPerMinute(videoBitrate: videoBitrate) * copies))
    }

    static func exportBytes(sourceBytes: Int64, estimatedBytes: Int64 = 0) -> Int64 {
        max(sourceBytes, estimatedBytes) + reserve
    }

    static func exportShortfall(available: Int64, required: Int64, savingToPhotos: Bool) -> Int64 {
        let export = required - reserve
        return max(0, export * (savingToPhotos ? 2 : 1) + reserve - available)
    }
}

struct VoiceProgressMonitor {
    enum Issue: Equatable { case noTranscript, noAlignment }
    private var activityBegan: TimeInterval?
    private(set) var lastActivity: TimeInterval?
    private(set) var lastTranscript: TimeInterval?
    private(set) var lastProgress: TimeInterval

    init(now: TimeInterval) { lastProgress = now }

    mutating func heard(at time: TimeInterval) {
        guard time > (lastActivity ?? -Double.infinity) else { return }
        if lastActivity.map({ time - $0 > 1.25 }) ?? true { activityBegan = time }
        lastActivity = time
    }

    mutating func transcribed(at time: TimeInterval) { lastTranscript = time }
    mutating func advanced(at time: TimeInterval) { lastProgress = time }

    func issue(at now: TimeInterval) -> Issue? {
        guard let lastActivity, now - lastActivity <= 1.25,
              let activityBegan, now - max(activityBegan, lastProgress) >= 6 else { return nil }
        if let lastTranscript, now - lastTranscript <= 6 { return .noAlignment }
        return .noTranscript
    }
}
