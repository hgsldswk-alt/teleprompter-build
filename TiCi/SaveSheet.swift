import SwiftUI
import AVFoundation

@MainActor
final class RecordingSaveSession: ObservableObject, Identifiable {
    let id = UUID()
    let video: PendingVideo?
    let trialNumber: Int?
    let interrupted: Bool
    let language: String
    var clipVideo: PendingVideo? { savedShareSource ?? video }
    @Published private(set) var handled = false
    @Published private(set) var busy = false
    @Published private(set) var saved = false
    @Published private(set) var savedWithWatermark = false
    @Published private(set) var shareURL: URL?
    @Published private(set) var preparingShare = false
    private var savedShareSource: PendingVideo?
    func canShare(videos: VideoSaver) -> Bool {
        guard let video, let savedShareSource else { return false }
        return savedShareSource.id == video.id && videos.lastSavedVideo?.id == video.id
    }
    @Published var error: String?

    init(video: PendingVideo?, trialNumber: Int?, interrupted: Bool = false, language: String = "en-US") {
        self.video = video
        self.trialNumber = trialNumber
        self.interrupted = interrupted
        self.language = language
    }

    func save(watermark: Bool, videos: VideoSaver) async {
        guard !handled else { return }
        handled = true
        busy = true
        savedWithWatermark = watermark
        defer { busy = false }
        guard let video else { saved = true; return }
        do {
            let chosen = try videos.chooseWatermark(video, enabled: watermark)
            saved = await videos.save(chosen, interrupted: interrupted)
            if saved {
                if videos.lastSavedVideo?.id == video.id { savedShareSource = videos.lastSavedVideo }
            } else { error = videos.message ?? L("视频已保留在待保存，可重试或分享导出。") }
        } catch {
            self.error = L("视频仍保留在应用内，请腾出空间后重试。")
        }
    }

    func prepareShare(videos: VideoSaver) async -> URL? {
        guard canShare(videos: videos), let video = savedShareSource, !preparingShare else { return nil }
        preparingShare = true
        defer { preparingShare = false }
        shareURL = await videos.exportForSharing(video)
        return shareURL
    }
}

struct SaveSheet: View {
    @ObservedObject var session: RecordingSaveSession
    @EnvironmentObject private var videos: VideoSaver
    @EnvironmentObject private var purchases: PurchaseStore
    @Environment(\.dismiss) private var dismiss
    @State private var frame: UIImage?
    @State private var loadingFrame = true
    @State private var share: ShareItems?
    @State private var showPaywall = false
    @State private var showTools = false
    private var watermarked: Bool { session.saved ? session.savedWithWatermark : session.trialNumber == nil && !purchases.entitlement.hasProFeatures }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let frame {
                        Image(uiImage: frame).resizable().aspectRatio(contentMode: .fit)
                            .overlay {
                                if watermarked {
                                    GeometryReader { geometry in
                                        let size = geometry.size
                                        let rect = WatermarkLayout.frame(size)
                                        Text(L("提词器 App"))
                                            .font(.system(size: WatermarkLayout.fontSize(size)))
                                            .foregroundStyle(.white.opacity(0.58))
                                            .frame(width: rect.width, height: rect.height, alignment: .topTrailing)
                                            .position(x: rect.midX, y: size.height - rect.midY)
                                    }.allowsHitTesting(false)
                                }
                            }
                            .frame(maxHeight: 260).clipShape(RoundedRectangle(cornerRadius: 14))
                            .accessibilityIdentifier("savePreview")
                    } else if loadingFrame { ProgressView().frame(height: 240) }
                    else { Label(L("视频暂时无法读取，原文件已保留。"), systemImage: "video").font(.footnote) }
                    if !Launch.isFree {
                        if session.trialNumber != nil {
                            Text(L("这条视频无水印")).font(.headline)
                        } else if !purchases.entitlement.isPro {
                            Text(L("保存你的这一条")).font(.headline)
                        }
                    }
                    if session.video?.audioFailed == true {
                        Text(L("麦克风录音异常，原片已保留。")).font(.footnote)
                    }
                    if session.saved {
                        Label(L("已存到相册"), systemImage: "checkmark.circle.fill").foregroundStyle(Color(hex: 0x286443))
                            .padding(8).background(Color(hex: 0xDCECDF), in: Capsule()).accessibilityIdentifier("savedToPhotos")
                    } else if !session.handled {
                        if session.trialNumber != nil || purchases.entitlement.hasProFeatures {
                            Button(L("保存到相册")) { Task { await session.save(watermark: false, videos: videos) } }
                                .buttonStyle(PrimaryButtonStyle()).accessibilityIdentifier("saveClean")
                        } else {
                            Button { showPaywall = true } label: {
                                Text(L("去水印保存"))
                                    .frame(maxWidth: .infinity)
                            }.buttonStyle(PrimaryButtonStyle())
                                .accessibilityIdentifier("buyAndSave")
                            Button(L("带水印保存")) { Task { await session.save(watermark: true, videos: videos) } }
                                .buttonStyle(SecondaryButtonStyle()).accessibilityIdentifier("saveWatermarked")
                        }
                    }
                    if session.busy { ProgressView() }
                    if let error = session.error {
                        Label(error, systemImage: "arrow.counterclockwise.circle").font(.footnote)
                            .foregroundStyle(Color(hex: 0x624112)).padding(8).background(Design.amber.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
                        if session.clipVideo != nil {
                            Button(L("去设置打开")) {
                                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                            }.font(.footnote)
                        }
                    }
                    if session.clipVideo != nil {
                        Button { showTools = true } label: { Label(L("裁切与字幕"), systemImage: "crop.rotate") }
                            .buttonStyle(.bordered).disabled(session.busy).accessibilityIdentifier("openClipTools")
                    }
                    if !Launch.isFree, let message = purchases.message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                    if session.canShare(videos: videos) {
                        Button {
                            Task {
                                if let url = await session.prepareShare(videos: videos) {
                                    share = ShareItems(items: [url, AppSharing.caption(L("#提词器 #口播"))])
                                }
                            }
                        } label: {
                            if session.preparingShare { ProgressView() }
                            else { Label(L("分享成片"), systemImage: "square.and.arrow.up") }
                        }.disabled(session.preparingShare).frame(minHeight: 44).accessibilityIdentifier("shareSavedVideo")
                    }
                }.frame(maxWidth: .infinity).padding(20)
            }
            .accessibilityElement(children: .contain).accessibilityIdentifier("save-screen")
            .navigationTitle(L("保存视频")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("完成")) { dismiss() }.accessibilityIdentifier("closeSaveSheet") } }
            .sheet(item: $share) { ActivitySheet(items: $0.items) }
            .sheet(isPresented: $showPaywall) { PaywallView().environmentObject(purchases) }
            .sheet(isPresented: $showTools) {
                ClipToolsView(video: session.clipVideo.map { original in
                    var value = original
                    value.needsWatermark = watermarked
                    return value
                }, language: session.language).environmentObject(videos)
            }
            .task {
                if let video = session.video {
                    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: video.url))
                    generator.appliesPreferredTrackTransform = true
                    generator.maximumSize = CGSize(width: 1280, height: 1280)
                    generator.requestedTimeToleranceBefore = .zero
                    generator.requestedTimeToleranceAfter = .zero
                    do {
                        let result = try await generator.image(at: CMTime(seconds: 0.5, preferredTimescale: 600))
                        frame = UIImage(cgImage: result.image)
                    } catch {
                        if let result = try? await generator.image(at: .zero) { frame = UIImage(cgImage: result.image) }
                    }
                } else { frame = UIImage(named: "DemoFrame") }
                loadingFrame = false
            }
        }
        .presentationDetents([.fraction(0.82), .large])
        .presentationBackground(Design.background)
        .presentationDragIndicator(.visible)
    }
}

struct ValueCounter: View {
    @EnvironmentObject private var purchases: PurchaseStore
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(String(format: L("语音跟随帮你一遍过 %d 条"), purchases.statistics.uninterruptedTakes))
                .font(.subheadline).monospacedDigit().accessibilityIdentifier("valueCounter")
            Text(String(format: L("累计对着镜头说了 %.1f 分钟"), purchases.statistics.cameraSeconds / 60))
                .font(.footnote).foregroundStyle(.secondary).monospacedDigit()
        }
    }
}
