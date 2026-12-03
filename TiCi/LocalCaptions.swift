import AVFoundation
import Speech

enum CaptionError: LocalizedError {
    case unavailable, noAudio, noSpeech, timedOut
    var errorDescription: String? {
        switch self {
        case .unavailable: return L("当前语言的设备端字幕不可用，请检查语音识别权限和语言。")
        case .noAudio: return L("此视频没有可识别的音轨。")
        case .noSpeech: return L("没有识别到可生成字幕的语音。")
        case .timedOut: return L("字幕识别超时，请重试或缩短选段。")
        }
    }
}

@MainActor
final class LocalCaptions {
    private var recognition: SFSpeechRecognitionTask?
    private var result: CheckedContinuation<[CaptionCue], Error>?
    private var timeout: Task<Void, Never>?

    func generate(from url: URL, language: String, range: ClosedRange<Double>) async throws -> [CaptionCue] {
        let permission: SFSpeechRecognizerAuthorizationStatus = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard permission == .authorized,
              let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)),
              recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else { throw CaptionError.unavailable }
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else { throw CaptionError.noAudio }
        var cues: [CaptionCue] = []
        var start = range.lowerBound
        while start < range.upperBound {
            try Task.checkCancellation()
            let end = min(start + 50, range.upperBound)
            let audio = try await Self.audioFile(asset, from: start, to: end)
            do {
                let chunk = try await transcribe(audio, recognizer: recognizer, offset: start - range.lowerBound,
                                                 duration: end - start, usesSpaces: !["zh", "ja"].contains(String(language.prefix(2))))
                cues.append(contentsOf: chunk)
                try? FileManager.default.removeItem(at: audio.deletingLastPathComponent())
            } catch {
                try? FileManager.default.removeItem(at: audio.deletingLastPathComponent())
                throw error
            }
            start = end
        }
        guard !cues.isEmpty else { throw CaptionError.noSpeech }
        return cues
    }

    private static func audioFile(_ asset: AVAsset, from start: Double, to end: Double) async throws -> URL {
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else { throw CaptionError.noAudio }
        let url = try AppSharing.exportFile(name: "speech", ext: "m4a", data: Data())
        try FileManager.default.removeItem(at: url)
        exporter.outputURL = url
        exporter.outputFileType = .m4a
        exporter.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                                         end: CMTime(seconds: end, preferredTimescale: 600))
        try Task.checkCancellation()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in exporter.exportAsynchronously { continuation.resume() } }
        } onCancel: { exporter.cancelExport() }
        guard exporter.status == .completed else {
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
            try Task.checkCancellation()
            throw exporter.error ?? CaptionError.noAudio
        }
        return url
    }

    private func transcribe(_ url: URL, recognizer: SFSpeechRecognizer, offset: Double,
                            duration: Double, usesSpaces: Bool) async throws -> [CaptionCue] {
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        try Task.checkCancellation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                result = continuation
                timeout = Task {
                    do { try await Task.sleep(for: .seconds(120)) } catch { return }
                    finish(.failure(CaptionError.timedOut))
                }
                recognition = recognizer.recognitionTask(with: request) { [weak self] output, failure in
                    Task { @MainActor in
                        guard let self else { return }
                        if let output, output.isFinal {
                            let cues = Self.group(output.bestTranscription.segments, offset: offset, duration: duration, usesSpaces: usesSpaces)
                            self.finish(.success(cues))
                        } else if let failure {
                            let ns = failure as NSError
                            if ns.domain == "kAFAssistantErrorDomain", ns.code == 1110 { self.finish(.success([])) }
                            else { self.finish(.failure(failure)) }
                        }
                    }
                }
            }
        } onCancel: {
            Task { @MainActor in self.finish(.failure(CancellationError())) }
        }
    }

    private func finish(_ outcome: Result<[CaptionCue], Error>) {
        guard let result else { return }
        self.result = nil
        timeout?.cancel()
        timeout = nil
        recognition?.cancel()
        recognition = nil
        result.resume(with: outcome)
    }

    private static func group(_ segments: [SFTranscriptionSegment], offset: Double, duration: Double, usesSpaces: Bool) -> [CaptionCue] {
        var cues: [CaptionCue] = []
        var start: Double?
        var end = 0.0
        var words: [String] = []
        var size = 0
        func flush() {
            guard let start, end > start, !words.isEmpty else { return }
            cues.append(CaptionCue(start: start + offset, end: end + offset, text: words.joined(separator: usesSpaces ? " " : "")))
        }
        for word in segments where word.timestamp.isFinite && word.duration.isFinite && word.timestamp < duration {
            if let current = start, word.timestamp - end > 0.65 || word.timestamp - current >= 3.5 || size + word.substring.count > 42 {
                flush()
                start = nil
                words = []
                size = 0
            }
            if start == nil { start = max(0, word.timestamp) }
            size += word.substring.count + 1
            words.append(word.substring)
            end = min(duration, word.timestamp + max(0.15, word.duration))
        }
        flush()
        return cues
    }
}
