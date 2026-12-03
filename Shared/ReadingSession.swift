import Foundation

enum ReadingGuide: String, Codable, CaseIterable { case line, arrows, band, none }

enum ScriptSort: String, CaseIterable {
    case modified, title, manual, recent

    func apply(_ scripts: [Script], query: String) -> [Script] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = query.isEmpty ? scripts : scripts.filter {
            $0.title.localizedStandardContains(query) || $0.body.localizedStandardContains(query)
        }
        switch self {
        case .manual: return matching
        case .title: return matching.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .modified: return matching.sorted { $0.modifiedAt > $1.modifiedAt }
        case .recent: return matching.sorted {
            ($0.lastOpenedAt ?? .distantPast, $0.modifiedAt) > ($1.lastOpenedAt ?? .distantPast, $1.modifiedAt)
        }
        }
    }
}

struct ScriptCue: Codable, Equatable, Identifiable {
    enum Kind: String, Codable, CaseIterable {
        case reminder, pause, silent
        var title: String {
            switch self {
            case .reminder: return L("提醒")
            case .pause: return L("停顿 2 秒")
            case .silent: return L("不朗读")
            }
        }
    }
    var id = UUID()
    var paragraph: Int
    var kind: Kind
    var text: String
}

enum CueEditing {
    static func relocate(_ cues: [ScriptCue], in old: String, range: NSRange, replacement: String) -> [ScriptCue] {
        let text = old as NSString
        guard range.location <= text.length, range.length <= text.length - range.location else { return cues }
        let before = ReadingPlan.paragraphs(old)
        let after = ReadingPlan.paragraphs(text.replacingCharacters(in: range, with: replacement))
        let delta = replacement.utf16.count - range.length
        return cues.compactMap { cue in
            guard before.indices.contains(cue.paragraph) else { return nil }
            let anchor = before[cue.paragraph]
            let end = NSMaxRange(text.paragraphRange(for: NSRange(location: anchor, length: 0)))
            if range.length > 0, range.location <= anchor, NSMaxRange(range) >= end, replacement.isEmpty { return nil }
            let next = anchor >= NSMaxRange(range) ? anchor + delta : min(anchor, range.location)
            guard let paragraph = after.lastIndex(where: { $0 <= next }) ?? after.indices.first else { return nil }
            var moved = cue
            moved.paragraph = paragraph
            return moved
        }
    }
}

struct ReadingPlan {
    let starts: [Int]
    let tokens: [VoiceAligner.Token]
    let length: Int
    let pauses: Set<Int>
    private let hanPrefix: [Int]
    private let pageEnds: [Int]
    private let pausePages: [Int]

    init(body: String, cues: [ScriptCue]) {
        let text = body as NSString
        let allStarts = Self.paragraphs(body)
        let silent = Set(cues.filter { $0.kind == .silent }.map(\.paragraph))
        let pauseParagraphs = Set(cues.filter { $0.kind == .pause }.map(\.paragraph))
        var excluded: [NSRange] = []
        var visible: [Int] = []
        var pauseOffsets: Set<Int> = []
        for (index, start) in allStarts.enumerated() {
            let range = text.paragraphRange(for: NSRange(location: start, length: 0))
            if silent.contains(index) { excluded.append(range) }
            else {
                visible.append(start)
                if pauseParagraphs.contains(index) { pauseOffsets.insert(start) }
            }
        }
        var rangeIndex = 0
        let tokens = VoiceAligner.tokenize(body).filter { token in
            while rangeIndex < excluded.count, NSMaxRange(excluded[rangeIndex]) <= token.start { rangeIndex += 1 }
            return rangeIndex == excluded.count || !NSLocationInRange(token.start, excluded[rangeIndex])
        }
        var prefix = [0]
        for token in tokens { prefix.append(prefix[prefix.count - 1] + (token.isHan ? 1 : 0)) }
        var tokenIndex = 0
        var ends: [Int] = []
        for boundary in Array(visible.dropFirst()) + [text.length] {
            while tokenIndex < tokens.count, tokens[tokenIndex].start < boundary { tokenIndex += 1 }
            ends.append(tokenIndex)
        }
        starts = visible
        length = text.length
        pauses = pauseOffsets
        self.tokens = tokens
        hanPrefix = prefix
        pageEnds = ends
        pausePages = visible.indices.filter { pauseOffsets.contains(visible[$0]) }
    }

    static func paragraphs(_ body: String) -> [Int] {
        let text = body as NSString
        var starts: [Int] = []
        var cursor = 0
        while cursor < text.length {
            let range = text.paragraphRange(for: NSRange(location: cursor, length: 0))
            if !text.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                starts.append(cursor)
            }
            cursor = NSMaxRange(range)
        }
        return starts
    }

    func jump(from offset: Int, by direction: Int) -> Int {
        if direction > 0 { return starts.first(where: { $0 > offset }) ?? length }
        if offset == length { return starts.last ?? 0 }
        let current = starts.lastIndex(where: { $0 <= offset }) ?? 0
        return starts.isEmpty ? 0 : starts[max(0, current - 1)]
    }

    private func tokenIndex(at offset: Int) -> Int {
        var low = 0
        var high = tokens.count
        while low < high {
            let middle = (low + high) / 2
            if tokens[middle].end <= offset { low = middle + 1 } else { high = middle }
        }
        return low
    }

    func progress(at offset: Int) -> Double {
        tokens.isEmpty ? 0 : Double(tokenIndex(at: offset)) / Double(tokens.count)
    }

    func seconds(at offset: Int, settings: PromptSettings) -> Double {
        pace(from: 0, to: tokenIndex(at: offset), settings: settings)
    }

    private func pace(from start: Int, to end: Int, settings: PromptSettings) -> Double {
        let han = hanPrefix[end] - hanPrefix[start]
        let other = end - start - han
        let raw = (Double(han) / settings.chineseRate + Double(other) / settings.englishRate) * 60
        if settings.targetSeconds > 0, !tokens.isEmpty {
            let totalHan = hanPrefix[tokens.count]
            let total = (Double(totalHan) / settings.chineseRate + Double(tokens.count - totalHan) / settings.englishRate) * 60
            let pacingTime = max(1, Double(settings.targetSeconds) - 2 * Double(pauses.count))
            return raw / total * pacingTime
        }
        return raw / settings.speed
    }

    func remaining(at offset: Int, settings: PromptSettings) -> Int {
        guard offset < length else { return 0 }
        let pauseTime = pauses.filter { $0 >= offset }.count * 2
        return Int(ceil(pace(from: tokenIndex(at: offset), to: tokens.count, settings: settings))) + pauseTime
    }

    func pageDuration(at offset: Int, settings: PromptSettings) -> Double {
        guard let index = starts.lastIndex(where: { $0 <= offset }) else { return 1 }
        let start = tokenIndex(at: offset)
        let stop = max(start, pageEnds[index])
        return max(0.35, pace(from: start, to: stop, settings: settings) + (pauses.contains(offset) ? 2 : 0))
    }

    func nextPause(from start: Int, through end: Int) -> Int? {
        pausePages.map { starts[$0] }.first { $0 > start && $0 <= end }
    }
}

struct PromptCompletion {
    let id = UUID()
    private(set) var completed = false

    mutating func finish() -> UUID? {
        guard !completed else { return nil }
        completed = true
        return id
    }
}
