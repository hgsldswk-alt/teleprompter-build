import CoreMedia

struct RecordingTimeline {
    private(set) var paused = false
    private(set) var removed = CMTime.zero
    private var needsVideoAnchor = false

    mutating func toggle() {
        paused.toggle()
        if !paused { needsVideoAnchor = true }
    }

    mutating func timestamp(_ source: CMTime, video: Bool, after lastVideo: CMTime?, frame: CMTime) -> CMTime? {
        guard !paused else { return nil }
        if needsVideoAnchor {
            guard video else { return nil }
            if let lastVideo { removed = max(removed, source - lastVideo - frame) }
            needsVideoAnchor = false
        }
        return source - removed
    }
}
