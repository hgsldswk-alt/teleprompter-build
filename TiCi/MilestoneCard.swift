import SwiftUI

struct MilestoneCard: View {
    var recommendation = false
    var firstPrompt = false
    @EnvironmentObject private var videos: VideoSaver
    @Environment(\.dismiss) private var dismiss
    @State private var share: ShareItems?
    @State private var message: String?

    private var topics: String { recommendation ? L("#提词器 #口播") : L("#提词器 #演讲练习") }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    artwork.frame(maxWidth: 360)
                        .accessibilityElement(children: .contain).accessibilityIdentifier("milestonePreview")
                    Button {
                        guard let image = artwork.render() else { message = L("分享图片生成失败，请重试。"); return }
                        share = ShareItems(items: [image, AppSharing.caption(topics)])
                    } label: { Label(L("分享"), systemImage: "square.and.arrow.up") }
                        .buttonStyle(PrimaryButtonStyle()).accessibilityIdentifier("shareMilestone")
                    if let message { Text(message).font(.footnote) }
                }.padding(24)
            }.background(Design.background)
                .accessibilityElement(children: .contain).accessibilityIdentifier("milestone-screen")
                .navigationTitle(recommendation ? L("推荐给朋友") : L("表达的里程碑")).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("完成")) { dismiss() }.accessibilityIdentifier("closeMilestone") } }
                .sheet(item: $share) { ActivitySheet(items: $0.items) }
        }
    }

    private var artwork: ShareArtwork {
        if recommendation {
            return ShareArtwork(title: L("让表达\n更自然"), detail: L("看着镜头说话，不用背稿。"), symbol: "waveform", topics: topics)
        }
        if firstPrompt {
            return ShareArtwork(title: L("首次完整提词"), detail: L("从第一句读到了最后一句。"), symbol: "checkmark.seal.fill", topics: topics)
        }
        let minutes = Demo.has("-milestone") ? 86 : videos.currentMonthMinutes
        return ShareArtwork(title: L("月度回顾"), detail: L("本月已保存的成片时长"), symbol: "waveform", topics: topics, metric: minutes)
    }
}
