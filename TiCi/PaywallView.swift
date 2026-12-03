import SwiftUI

struct PremiumOffer: Identifiable {
    let feature: PremiumFeature
    let use: () -> Void
    var id: PremiumFeature { feature }

    @MainActor
    static func request(_ feature: PremiumFeature, purchases: PurchaseStore, offer: Binding<Self?>,
                        locked: @escaping () -> Void, perform: @escaping (Bool) -> Void) {
        guard offer.wrappedValue == nil else { return }
        if purchases.hasLegacyOrPro {
            perform(false)
        } else if purchases.canPreview(feature) {
            offer.wrappedValue = Self(feature: feature) {
                if purchases.hasLegacyOrPro { perform(false) }
                else if purchases.canPreview(feature) { perform(true) }
                else { locked() }
            }
        } else {
            locked()
        }
    }
}

extension View {
    @MainActor
    func premiumOffer(_ offer: Binding<PremiumOffer?>, source: String) -> some View {
        modifier(PremiumOfferSheet(offer: offer, source: source))
    }
}

private struct PremiumOfferSheet: ViewModifier {
    @Binding var offer: PremiumOffer?
    let source: String
    @State private var confirmedOffer: PremiumOffer?

    func body(content: Content) -> some View {
        content.sheet(item: $offer, onDismiss: completeConfirmation) { action in
            PremiumOfferPanel(feature: action.feature, source: source) {
                confirmedOffer = action
                offer = nil
            } onCancel: {
                offer = nil
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .presentationBackgroundInteraction(.disabled)
        }
    }

    private func completeConfirmation() {
        let action = confirmedOffer
        confirmedOffer = nil
        action?.use()
    }
}

struct PremiumOfferPanel: View {
    let feature: PremiumFeature
    let source: String
    let onConfirm: () -> Void
    let onCancel: () -> Void

    var body: some View {
        let identifier = "\(source)-premium-preview-\(feature.rawValue)"
        ScrollView {
            VStack(spacing: 16) {
                Text(L("高级功能可免费体验 1 次"))
                    .font(.title3.bold())
                    .accessibilityAddTraits(.isHeader)
                Button(action: onConfirm) {
                    Text(L("使用这一次")).frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryButtonStyle())
                .accessibilityIdentifier(identifier + "-confirm")
                Button(role: .cancel, action: onCancel) {
                    Text(L("取消")).frame(maxWidth: .infinity)
                }
                .buttonStyle(SecondaryButtonStyle())
                .accessibilityIdentifier(identifier + "-cancel")
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: 420)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(Design.text)
        .background(Design.background.ignoresSafeArea())
    }
}

struct PremiumCard: View {
    let title: String
    let subtitle: String
    var compact = false

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 7) {
                Text(title).font(compact ? .headline : .largeTitle.bold())
                Text(subtitle).font(compact ? .subheadline : .callout).foregroundStyle(Design.ink.opacity(0.8))
            }.frame(maxWidth: .infinity, alignment: .leading)
            if compact {
                Image(systemName: "chevron.forward").font(.subheadline.weight(.semibold)).accessibilityHidden(true)
            } else {
                Image(systemName: "waveform.and.mic")
                    .font(.system(size: 33, weight: .medium))
                    .frame(width: 66, height: 66)
                    .background(.white.opacity(0.25), in: RoundedRectangle(cornerRadius: 20))
                    .accessibilityHidden(true)
            }
        }
        .padding(compact ? 16 : 22)
        .foregroundStyle(Design.ink)
        .background {
            RoundedRectangle(cornerRadius: 20)
                .fill(LinearGradient(colors: [Color(hex: 0xFFD990), Design.amber],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
    }
}

struct PaywallView: View {
    @EnvironmentObject private var purchases: PurchaseStore
    @Environment(\.dismiss) private var dismiss
    var firstOpen = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    PremiumCard(title: L("解锁高级版"), subtitle: L("看着镜头，自然说完每一条"))
                    comparison
                    VStack(alignment: .leading, spacing: 16) {
                        benefit("waveform", 0xC38321, L("语音跟随不限次数"), L("卡壳也会等你，读到哪里跟到哪里。"))
                        benefit("video", 0x278476, L("成片去水印"), L("保留干净画面，支持设备可录 4K 或 60fps。"))
                        benefit("pip", 0x3F708F, L("悬浮提词"), L("在其他 App 拍摄时，也能看到稿件。"))
                        benefit("keyboard", 0x99624F, L("翻页笔与键盘控制"), L("翻段、开始与暂停，手不用碰屏幕。"))
                        benefit("rectangle.stack", 0x3F708F, L("制作自己的模板与样式"), L("保存自己的稿件结构与提词外观，随时套用。"))
                        benefit("slider.horizontal.3", 0x278476, L("配色、镜像与统计"), L("调整阅读画面，回看语音跟随的一遍过记录。"))
                    }.padding(18).background(Design.card, in: RoundedRectangle(cornerRadius: 20))
                }
                .frame(maxWidth: 520)
                .padding(20)
                .frame(maxWidth: .infinity)
            }
            .background(Design.background)
            .safeAreaInset(edge: .bottom, spacing: 0) { purchaseActions }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    if !firstOpen {
                        Button(L("完成")) { dismiss() }.foregroundStyle(Design.text).accessibilityIdentifier("closePaywall")
                    }
                }
            }
            .onChange(of: purchases.entitlement.isPro) { _, pro in if pro { dismiss() } }
        }
    }

    private var comparison: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
            GridRow {
                Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
                Text(L("免费版")).foregroundStyle(.secondary)
                Text(L("高级版")).foregroundStyle(Design.text)
            }.fontWeight(.semibold)
            Divider().gridCellUnsizedAxes(.horizontal)
            GridRow { Text(L("稿件")); Text(L("不限数量")); Text(L("不限数量")) }
            GridRow { Text(L("视频")); Text(L("基础画质 · 带水印")); Text(L("高画质 · 无水印")) }
            GridRow { Text(L("提词")); Text(L("匀速和手动")); Text(L("另含语音跟随和悬浮")) }
            Text(L("新用户可尝鲜一次完整无水印录制。"))
                .font(.footnote).foregroundStyle(.secondary).gridCellColumns(3)
                .accessibilityIdentifier("oneCleanRecording")
        }
        .font(.subheadline)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Design.card, in: RoundedRectangle(cornerRadius: 20))
    }

    private var purchaseActions: some View {
        VStack(spacing: 6) {
            if firstOpen {
                Button(L("继续用免费版")) { dismiss() }
                    .buttonStyle(SecondaryButtonStyle()).accessibilityIdentifier("continueFree")
            }
            if purchases.entitlement.isPro {
                Label(L("已买断"), systemImage: "checkmark.circle").font(.headline).accessibilityIdentifier("proUnlocked")
            } else {
                Button { Task { await purchases.purchase() } } label: {
                    VStack(spacing: 3) {
                        Label(purchases.priceText.map { String(format: L("一次买断 · %@"), $0) } ?? L("正在获取价格"),
                              systemImage: "lock.open")
                            .font(.headline)
                        Text(L("一次买断 · 永久使用")).font(.caption.weight(.medium))
                    }.frame(maxWidth: .infinity, minHeight: 52)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .background(Color(hex: 0x855218), in: RoundedRectangle(cornerRadius: 14))
                .disabled(purchases.busy || purchases.priceText == nil)
                .accessibilityIdentifier("buyPro")
                if purchases.priceText == nil {
                    Button(L("重新获取价格")) { Task { await purchases.load() } }.accessibilityIdentifier("reloadPrice")
                }
            }
            Text(L("无订阅、无广告")).font(.footnote).foregroundStyle(.secondary)
            Button(L("恢复购买")) { Task { await purchases.restore() } }
                .font(.subheadline.weight(.medium)).foregroundStyle(Design.text)
                .frame(minHeight: 44).disabled(purchases.busy).accessibilityIdentifier("restorePurchase")
            if let message = purchases.message { Text(message).font(.footnote).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: 520)
        .padding(.horizontal, 20).padding(.top, 12)
        .frame(maxWidth: .infinity)
        .background(.regularMaterial)
    }

    private func benefit(_ icon: String, _ tint: UInt32, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.system(size: 17, weight: .semibold)).foregroundStyle(Color(hex: tint))
                .frame(width: 38, height: 38)
                .background(Color(hex: tint).opacity(0.16), in: RoundedRectangle(cornerRadius: 11))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}
