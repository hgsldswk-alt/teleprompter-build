import SwiftUI
import AVFoundation

struct AudioRecordingView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var recorder: AVAudioRecorder?
    @State private var player: AVAudioPlayer?
    @State private var output: URL?
    @State private var starting = false
    @State private var visible = false
    @State private var isActive = false
    @State private var level = 0.0
    @State private var seconds = 0
    @State private var route = ""
    @State private var issue: String?
    @State private var share: ShareItems?

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Image(systemName: "waveform.circle.fill").font(.system(size: 56)).foregroundStyle(Design.amber)
                Text(durationText(seconds)).font(.system(.largeTitle, design: .rounded).monospacedDigit())
                if !route.isEmpty { Label(route, systemImage: "mic") }
                ProgressView(value: level).accessibilityLabel(L("收音电平"))
                if let issue { Label(issue, systemImage: "exclamationmark.triangle").font(.footnote) }
                if isActive {
                    Button { finish() } label: { Label(L("停止录音"), systemImage: "stop.fill") }
                        .buttonStyle(PrimaryButtonStyle()).accessibilityIdentifier("stopAudio")
                } else {
                    Button { Task { await start() } } label: { Label(L("开始录音"), systemImage: "mic.fill") }
                        .buttonStyle(PrimaryButtonStyle()).disabled(starting).accessibilityIdentifier("startAudio")
                }
                if let output, !isActive {
                    Button {
                        do {
                            player = try AVAudioPlayer(contentsOf: output)
                            player?.play()
                        } catch { issue = error.localizedDescription }
                    } label: { Label(L("回听"), systemImage: "play.circle") }
                    Button { share = ShareItems(items: [output]) } label: { Label(L("导出 M4A"), systemImage: "square.and.arrow.up") }
                        .accessibilityIdentifier("shareAudio")
                }
                if issue != nil {
                    Button(L("去设置打开")) {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }.font(.footnote)
                }
            }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity).background(Design.background)
                .accessibilityElement(children: .contain).accessibilityIdentifier("audio-screen")
                .navigationTitle(L("独立录音"))
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("完成")) { dismiss() }.accessibilityIdentifier("closeAudio") } }
                .onReceive(Timer.publish(every: 0.15, on: .main, in: .common).autoconnect()) { _ in update() }
                .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { note in
                    if note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue { finish() }
                }
                .sheet(item: $share) { ActivitySheet(items: $0.items) }
                .onAppear { visible = true }
                .onDisappear {
                    visible = false
                    finish()
                    player?.stop()
                    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
                }
        }
    }

    private func start() async {
        guard !starting, !isActive else { return }
        starting = true
        defer { starting = false }
        issue = nil
        if Demo.has("-audio-fixture") {
            do {
                let url = try AppSharing.exportFile(name: "Sample audio", ext: "m4a", data: Data())
                try FileManager.default.removeItem(at: url)
                let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC,
                                                                     AVSampleRateKey: 22050, AVNumberOfChannelsKey: 1])
                guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 11025),
                      let channel = buffer.floatChannelData?[0] else { throw CaptionError.noAudio }
                buffer.frameLength = buffer.frameCapacity
                for index in 0..<Int(buffer.frameLength) { channel[index] = 0.04 * sin(Float(index) * 0.063) }
                try file.write(from: buffer)
                output = url
                isActive = true
                route = L("示例收音")
            } catch { issue = error.localizedDescription }
            return
        }
        let allowed = await AVAudioApplication.requestRecordPermission()
        guard visible, !Task.isCancelled else { return }
        guard allowed else { issue = L("麦克风未收到音频"); return }
        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
            try audio.setActive(true)
            player?.stop()
            let url = try AppSharing.exportFile(name: L("独立录音"), ext: "m4a", data: Data())
            try FileManager.default.removeItem(at: url)
            let next = try AVAudioRecorder(url: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100,
                                                              AVNumberOfChannelsKey: 1, AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue])
            next.isMeteringEnabled = true
            guard next.record() else { issue = L("无法开始录音，请检查麦克风。"); return }
            recorder = next
            output = nil
            seconds = 0
            isActive = true
        } catch { issue = error.localizedDescription }
    }

    private func update() {
        guard isActive, let recorder else { return }
        if !recorder.isRecording { finish(); return }
        recorder.updateMeters()
        level = Double(max(0, min(1, (recorder.averagePower(forChannel: 0) + 60) / 60)))
        seconds = Int(recorder.currentTime)
        route = AVAudioSession.sharedInstance().currentRoute.inputs.map(\.portName).joined(separator: " · ")
    }

    private func finish() {
        guard isActive else { return }
        isActive = false
        recorder?.stop()
        if let recorder {
            let size = try? recorder.url.resourceValues(forKeys: [.fileSizeKey]).fileSize
            if (size ?? 0) > 0 { output = recorder.url }
            else { issue = L("麦克风未收到音频") }
        }
        recorder = nil
        level = 0
    }
}
