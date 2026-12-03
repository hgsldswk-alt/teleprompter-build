import SwiftUI
import AVKit

struct ClipToolsView: View {
    let video: PendingVideo?
    let language: String
    @EnvironmentObject private var videos: VideoSaver
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var duration = 0.0
    @State private var edit = ClipEdit(start: 0, end: 0, aspect: .portrait)
    @State private var captions: [CaptionCue] = []
    @State private var captionLanguage = ""
    @State private var work: Task<Void, Never>?
    @State private var issue: String?
    @State private var share: ShareItems?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let player { VideoPlayer(player: player).frame(height: 185) }
                    else if Demo.has("-clip-tools") {
                        Image("DemoFrame").resizable().scaledToFill().frame(height: 150).clipped()
                    }
                    Text(L("裁切会另存副本，原片保留。")).font(.footnote).foregroundStyle(.secondary)
                    Picker(L("成片比例"), selection: $edit.aspect) {
                        ForEach(ClipAspect.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented).accessibilityIdentifier("clipAspect")
                    if duration > 0 { trimming }
                    Button { exportClip() } label: { Label(L("导出裁切视频"), systemImage: "crop") }
                        .disabled(work != nil || video == nil || edit.bounded(by: duration) == nil)
                }
                Section(L("字幕")) {
                    Picker(L("识别语言"), selection: $captionLanguage) {
                        Text(L("自动判断")).tag("")
                        Text("简体中文").tag("zh-CN")
                        Text("繁體中文").tag("zh-TW")
                        Text("English").tag("en-US")
                        Text(L("日本語")).tag("ja-JP")
                    }.disabled(work != nil)
                    Button { transcribe() } label: { Label(L("生成本地字幕"), systemImage: "captions.bubble") }
                        .accessibilityIdentifier("generateCaptions")
                        .disabled(work != nil || (video == nil && !Demo.has("-clip-tools")) || edit.bounded(by: duration) == nil)
                    if !captions.isEmpty {
                        Button { shareCaptions() } label: { Label(L("导出 SRT"), systemImage: "square.and.arrow.up") }
                            .accessibilityIdentifier("exportSRT")
                        ForEach(Array(captions.enumerated()), id: \.offset) { _, cue in
                            LabeledContent(cue.text, value: durationText(Int(cue.start)))
                        }
                    }
                }
                if work != nil {
                    Section {
                        ProgressView(L("正在处理"))
                        Button(L("取消处理"), role: .cancel) { work?.cancel() }
                    }
                }
                if let issue { Section { Label(issue, systemImage: "exclamationmark.circle").font(.footnote) } }
            }
            .accessibilityElement(children: .contain).accessibilityIdentifier("clip-tools-screen")
            .navigationTitle(L("裁切与字幕"))
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("完成")) { dismiss() }.accessibilityIdentifier("closeClipTools") } }
            .sheet(item: $share) { ActivitySheet(items: $0.items) }
            .task { await load() }
            .onChange(of: edit.start) { _, _ in captions = [] }
            .onChange(of: edit.end) { _, _ in captions = [] }
            .onChange(of: captionLanguage) { _, _ in captions = [] }
            .onDisappear { player?.pause(); work?.cancel() }
        }
    }

    private var trimming: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(String(format: L("开始 %.1f 秒"), edit.start)).monospacedDigit()
            Slider(value: $edit.start, in: 0...max(0.001, edit.end - 0.2)) { Text(L("剪裁起点")) } onEditingChanged: { _ in seek(edit.start) }
                .accessibilityIdentifier("trimStart")
            Text(String(format: L("结束 %.1f 秒"), edit.end)).monospacedDigit()
            let minimum = min(duration, edit.start + 0.2)
            Slider(value: $edit.end, in: minimum...max(minimum + 0.001, duration)) { Text(L("剪裁终点")) } onEditingChanged: { _ in seek(edit.end) }
                .accessibilityIdentifier("trimEnd")
        }.disabled(work != nil || duration <= 0.2)
    }

    private func load() async {
        if let video {
            do {
                let asset = AVURLAsset(url: video.url)
                let value = try await asset.load(.duration).seconds
                guard value.isFinite, value > 0 else { throw CaptionError.noAudio }
                duration = value
                edit.end = value
                player = AVPlayer(url: video.url)
            } catch { issue = L("视频暂时无法读取，原文件已保留。") }
        } else if Demo.has("-clip-tools") {
            duration = 17
            edit.end = duration
        }
    }

    private func seek(_ seconds: Double) { player?.seek(to: CMTime(seconds: seconds, preferredTimescale: 600)) }

    private func exportClip() {
        guard let video else { return }
        let selection = edit
        process {
            let url = try await videos.exportClip(video, edit: selection)
            share = ShareItems(items: [url, AppSharing.caption(L("#提词器 #口播"))])
        }
    }

    private func transcribe() {
        guard let range = edit.bounded(by: duration) else { return }
        if Demo.has("-clip-tools"), video == nil {
            captions = [CaptionCue(start: 0, end: 2, text: L("演示开场正文"))]
            return
        }
        guard let video else { return }
        let selected = captionLanguage.isEmpty ? language : captionLanguage
        process { captions = try await LocalCaptions().generate(from: video.url, language: selected, range: range) }
    }

    private func shareCaptions() {
        do {
            let url = try AppSharing.exportFile(name: video?.url.deletingPathExtension().lastPathComponent ?? "Captions",
                                                ext: "srt", data: Data(CaptionCue.srt(captions).utf8))
            share = ShareItems(items: [url])
        } catch { issue = error.localizedDescription }
    }

    private func process(_ operation: @escaping () async throws -> Void) {
        guard work == nil else { return }
        issue = nil
        work = Task { @MainActor in
            defer { work = nil }
            do { try await operation() }
            catch is CancellationError {}
            catch { issue = error.localizedDescription }
        }
    }
}
