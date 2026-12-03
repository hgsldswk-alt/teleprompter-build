import Foundation

struct Entitlement: Codable, Equatable {
    var isPro = false
    private(set) var trialTakesUsed = 0
    let trialTakeLimit: Int
    static let newTakeLimit = 1
    static let legacyTakeLimit = 3
    static let freeScriptLimit = 5
    var remainingTrialTakes: Int { trialTakeLimit - trialTakesUsed }
    var hasLegacyAccess: Bool { trialTakeLimit == Self.legacyTakeLimit && remainingTrialTakes > 0 }
    var hasProFeatures: Bool { hasProFeatures(free: Launch.isFree) }

    func hasProFeatures(free: Bool = Launch.isFree) -> Bool { free || isPro }
    func canAddScript(count: Int, free: Bool = Launch.isFree) -> Bool {
        true
    }

    init(isPro: Bool = false, trialTakesUsed: Int = 0, trialTakeLimit: Int = Entitlement.newTakeLimit) {
        self.isPro = isPro
        self.trialTakeLimit = min(Self.legacyTakeLimit, max(0, trialTakeLimit))
        self.trialTakesUsed = min(self.trialTakeLimit, max(0, trialTakesUsed))
    }
    enum CodingKeys: String, CodingKey { case isPro, trialTakesUsed, usedVoiceTrials, trialTakeLimit }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(isPro: try values.decodeIfPresent(Bool.self, forKey: .isPro) ?? false,
                  trialTakesUsed: try values.decodeIfPresent(Int.self, forKey: .trialTakesUsed)
                    ?? values.decodeIfPresent(Int.self, forKey: .usedVoiceTrials) ?? 0,
                  trialTakeLimit: try values.decodeIfPresent(Int.self, forKey: .trialTakeLimit) ?? Self.legacyTakeLimit)
    }
    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(isPro, forKey: .isPro)
        try values.encode(trialTakesUsed, forKey: .trialTakesUsed)
        try values.encode(trialTakeLimit, forKey: .trialTakeLimit)
    }
    mutating func finishTake(free: Bool = Launch.isFree) {
        if !free && !isPro && remainingTrialTakes > 0 { trialTakesUsed += 1 }
    }
    @discardableResult
    mutating func finishPromptSession(continuousSeconds: TimeInterval, free: Bool = Launch.isFree) -> Int? {
        guard !free, continuousSeconds >= 60, !isPro, hasLegacyAccess else { return nil }
        finishTake(free: free)
        return trialTakesUsed
    }
}

enum PremiumFeature: String {
    case voice, floating, remote, quality, color, mirror, statistics, export, shareCode
    case diyTemplate, diyStyle, externalDisplay
}

struct TakeStatistics: Codable, Equatable {
    var voiceTakes = 0
    var cameraSeconds: Double = 0
    var uninterruptedTakes = 0
    var recordedIDs: Set<String> = []

    mutating func record(id: String, seconds: Double, voice: Bool, uninterrupted: Bool, enabled: Bool) {
        guard recordedIDs.insert(id).inserted else { return }
        cameraSeconds += max(0, seconds)
        if voice { voiceTakes += 1 }
        if enabled && voice && uninterrupted { uninterruptedTakes += 1 }
    }
}

struct TakeLedger: Codable, Equatable {
    var entitlement: Entitlement
    var statistics: TakeStatistics
    var trialNumbers: [String: Int] = [:]

    init(entitlement: Entitlement, statistics: TakeStatistics) {
        self.entitlement = entitlement
        self.statistics = statistics
    }
    private enum CodingKeys: String, CodingKey { case entitlement, statistics, trialNumbers }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        entitlement = try values.decode(Entitlement.self, forKey: .entitlement)
        statistics = try values.decode(TakeStatistics.self, forKey: .statistics)
        trialNumbers = try values.decodeIfPresent([String: Int].self, forKey: .trialNumbers) ?? [:]
    }
    @discardableResult
    mutating func settleRecording(id: String, seconds: Double, voice: Bool, uninterrupted: Bool, trialEligible: Bool, valid: Bool, free: Bool = Launch.isFree) -> Int? {
        guard valid else { return nil }
        guard !statistics.recordedIDs.contains(id) else { return free ? nil : trialNumbers[id] }
        let number = !free && trialEligible && !entitlement.isPro && entitlement.remainingTrialTakes > 0 ? entitlement.trialTakesUsed + 1 : nil
        statistics.record(id: id, seconds: seconds, voice: voice, uninterrupted: uninterrupted,
                          enabled: free || entitlement.isPro || number != nil || voice)
        if let number { trialNumbers[id] = number; entitlement.finishTake(free: free) }
        return number
    }
}
