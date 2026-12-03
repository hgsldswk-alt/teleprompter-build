import Foundation

struct ReviewGate {
    private let defaults: UserDefaults
    private let version: String
    private let isSimulated: Bool
    private let progressKey = "review.coreProgress"
    private let versionKey = "reviewedVersion"

    init(defaults: UserDefaults = .standard, version: String, isSimulated: Bool = false) {
        self.defaults = defaults
        self.version = version
        self.isSimulated = isSimulated
    }

    private var progress: CoreReviewProgress? {
        defaults.data(forKey: progressKey)
            .flatMap { try? JSONDecoder().decode(CoreReviewProgress.self, from: $0) }
    }

    var isReady: Bool {
        !isSimulated && defaults.string(forKey: versionKey) != version && progress?.isEligible == true
    }

    func record(id: String = UUID().uuidString, at date: Date, calendar: Calendar = .current) {
        guard !isSimulated else { return }
        let updated = CoreReviewProgress.recording(progress, id: id, at: date, calendar: calendar)
        guard let data = try? JSONEncoder().encode(updated) else { return }
        defaults.set(data, forKey: progressKey)
    }

    func requestIfReady(when idle: Bool, _ request: () -> Bool) -> Bool {
        guard idle, isReady, request() else { return false }
        defaults.set(version, forKey: versionKey)
        return true
    }
}
